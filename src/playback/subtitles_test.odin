#+test
package playback

import pref "../preferences"
import queue "core:container/queue"
import "core:strings"
import "core:sync"
import "core:testing"

next_caption :: proc(r: ^Reader) -> ^Packet {
	for {
		result: i32
		packet := reader_next(r, &result)
		if packet == nil {return nil}
		if packet.info.track == 2 {return packet}
		packet_free(packet)
	}
}

@(test)
subtitle_priorities_and_explicit_off_survive_reader_reopen :: proc(t: ^testing.T) {
	path := fixture("subtitles.mkv")
	defer delete(path)
	config := pref.DEFAULT
	config.subtitles = {}
	config.subtitles[0], config.subtitles[1] = .rus, .eng
	r := reader_create(path)
	defer reader_close(r)
	if testing.expect_value(t, reader_open(r, -1, 1, config), 0) {
		testing.expect_value(t, r.info.subtitle_stream, 4)
	}
	reopened := reader_create(path)
	defer reader_close(reopened)
	if testing.expect_value(t, reader_open(reopened, 1, 1, config, -1), 0) {
		testing.expect_value(t, reopened.info.subtitle_stream, -1)
	}
	config.subtitles = {}
	off := reader_create(path)
	defer reader_close(off)
	if testing.expect_value(t, reader_open(off, -1, 0, config), 0) {
		testing.expect_value(t, off.info.subtitle_stream, -1)
	}
}

@(test)
embedded_text_tracks_keep_metadata_and_decode_markup :: proc(t: ^testing.T) {
	path := fixture("subtitles.mkv")
	defer delete(path)
	r := reader_create(path)
	defer reader_close(r)
	if !testing.expect_value(t, reader_open(r, -1, 0), 0) {return}
	testing.expect_value(t, len(r.info.subtitles), 3)
	testing.expect_value(t, r.info.subtitle_stream, 2)
	testing.expect_value(t, r.info.subtitles[0].language, "eng")
	testing.expect_value(t, r.info.subtitles[0].title, "English SDH")
	testing.expect_value(t, r.info.subtitles[0].kind, Subtitle_Kind.SubRip)
	packet := next_caption(r)
	if !testing.expect(t, packet != nil) {return}
	defer packet_free(packet)
	testing.expect_value(t, packet.info.pts, 0.5)
	testing.expect_value(t, packet.info.duration, 2)
	if testing.expect(t, packet.subtitle.num_rects > 0) {
		text := string(packet.subtitle.rects[0].ass)
		testing.expect(t, strings.contains(text, "{\\i1}Hello{\\i0}"))
		testing.expect(t, strings.contains(text, "[door closes]"))
		testing.expect(t, strings.contains(text, "\\Nsecond line"))
	}
	testing.expect(t, packet.bytes > i64(packet.info.size))
}

@(test)
sidecars_preserve_cue_timing_and_markup :: proc(t: ^testing.T) {
	for name in ([]string{"captions.srt", "styled.ass"}) {
		path := fixture(name)
		defer delete(path)
		reader, track := open_sidecar(string(path))
		if !testing.expect(t, reader != nil) {continue}
		defer reader_close(reader)
		cue := next_caption(reader)
		if !testing.expect(t, cue != nil) {continue}
		defer packet_free(cue)
		if name == "captions.srt" {
			testing.expect_value(t, track.kind, Subtitle_Kind.SubRip)
			testing.expect_value(t, cue.info.pts, 0.5)
			testing.expect_value(t, cue.info.duration, 2)
			if testing.expect(t, cue.subtitle.num_rects > 0) {
				testing.expect(t, strings.contains(string(cue.subtitle.rects[0].ass), "Hello"))
			}
		} else {
			testing.expect_value(t, track.kind, Subtitle_Kind.ASS)
			testing.expect_value(t, cue.info.pts, 0.75)
			testing.expect_value(t, cue.info.duration, 3.25)
			testing.expect(t, strings.contains(string(track.header), "Arial"))
			testing.expect(t, strings.contains(string(cue.info.data[:cue.info.size]), "A sign"))
		}
	}
}

@(test)
subtitle_selection_seek_and_off_use_the_existing_reader :: proc(t: ^testing.T) {
	path := fixture("subtitles.mkv")
	defer delete(path)
	r := reader_create(path)
	defer reader_close(r)
	if !testing.expect_value(t, reader_open(r, -1, 0), 0) {return}
	format := r.format
	testing.expect(t, reader_select_subtitle(r, 4))
	testing.expect_value(t, reader_seek(r, 0), 0)
	testing.expect(t, r.format == format)
	caption := next_caption(r)
	if testing.expect(t, caption != nil) {
		testing.expect_value(t, caption.subtitle.num_rects, u32(0))
		testing.expect(
			t,
			strings.contains(string(caption.info.data[:caption.info.size]), "A sign"),
		)
		packet_free(caption)
	}
	testing.expect(t, reader_select_subtitle(r, 2))
	testing.expect_value(t, reader_seek(r, 10), 0)
	active := false
	for {
		result: i32
		packet := reader_next(r, &result)
		if packet == nil {break}
		if packet.info.track == 2 &&
		   packet.info.pts <= 10 &&
		   packet.info.pts + packet.info.duration > 10 {active = true}
		past := packet.info.track == 0 && packet.info.pts > 11
		packet_free(packet)
		if past {break}
	}
	testing.expect(t, active, "seeking must recover a caption that started before the target")
	for _ in 0 ..< 20 {testing.expect_value(t, reader_seek(r, 10), 0)}
	resumed := reader_create(path)
	defer reader_close(resumed)
	if testing.expect_value(t, reader_open(resumed, -1, 10), 0) {
		cue := next_caption(resumed)
		if testing.expect(t, cue != nil) {
			testing.expect(t, cue.info.pts <= 10 && cue.info.pts + cue.info.duration > 10)
			packet_free(cue)
		}
	}
	testing.expect(t, reader_select_subtitle(r, -1))
	testing.expect_value(t, reader_seek(r, 0), 0)
	testing.expect(t, next_caption(r) == nil)
}

@(test)
optional_subtitle_queue_does_not_block_seek_or_eof :: proc(t: ^testing.T) {
	path := fixture("subtitles.mkv")
	defer delete(path)
	s := open(string(path))
	if !testing.expect(t, s != nil) {return}
	defer close(s)
	if !testing.expect(t, wait_until_buffered(s, 19)) {return}
	testing.expect(t, select_subtitle(s, 4))
	testing.expect(t, seek(s, 5))
	if !testing.expect(t, wait_until_buffered(s, 24)) {return}
	sync.mutex_lock(&s.mutex)
	testing.expect_value(t, s.info.subtitle_stream, 4)
	testing.expect_value(t, s.error, 0)
	testing.expect(t, s.bytes <= MAX_BYTES)
	testing.expect(t, queue.len(s.packets[0]) > 0 && queue.len(s.packets[1]) > 0)
	sync.mutex_unlock(&s.mutex)
	testing.expect(t, select_subtitle(s, -1))
	testing.expect(t, seek(s, 27))
	if !testing.expect(t, wait_until_buffered(s, 29, true)) {return}
	sync.mutex_lock(&s.mutex)
	testing.expect_value(t, queue.len(s.packets[2]), 0)
	sync.mutex_unlock(&s.mutex)
}
