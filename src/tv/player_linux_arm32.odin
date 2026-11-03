package main

import ui "../browser"
import "../nfs"
import p "../playback"
import subs "../subtitles"
import "base:runtime"
import "core:c"
import queue "core:container/queue"
import "core:fmt"
import "core:strings"
import "core:sync"
import sdl "vendor:sdl3"

Starfish :: struct {}
Starfish_Callback :: #type proc "c" (kind: c.int, value: i64, text: cstring, user: rawptr)
foreign import starfish "system:playerAPIs_C"
@(link_prefix = "StarfishMediaAPIs_")
foreign starfish {
	create :: proc(_: cstring) -> ^Starfish ---
	destroy :: proc(_: ^Starfish) ---
	getMediaID :: proc(_: ^Starfish) -> cstring ---
	load :: proc(_: ^Starfish, _: cstring, _: Starfish_Callback, _: rawptr) -> bool ---
	feed :: proc(_: ^Starfish, _: cstring, _: [^]u8, _: c.size_t) -> bool ---
	notifyForeground :: proc(_: ^Starfish) -> bool ---
	play :: proc(_: ^Starfish) -> bool ---
	pause :: proc(_: ^Starfish) -> bool ---
	@(link_name = "StarfishMediaAPIs_seek")
	native_seek :: proc(_: ^Starfish, _: cstring) -> bool ---
	pushEOS :: proc(_: ^Starfish) -> bool ---
	videoLimits :: proc(_: cstring, _: ^c.int, _: ^c.int, _: ^c.int) -> bool ---
	unload :: proc(_: ^Starfish) -> bool ---
}
Decoder_Status :: struct {
	loaded, unloaded, error, playing, ended, resetting: i32,
	updates, dropped, frame_ns:                         i64,
}
status: Decoder_Status
session: ^p.Session
api: ^Starfish
position, requested_start, duration: f64
controls_until: u64
controls_dirty, controls_visible: bool
paused, bound, sent_eos, seek_pending: bool
temporarily_playing: bool
seek_started_at, seek_due_at: u64
last_play, progress_at: u64
play_error: string

native_event :: proc "c" (kind: c.int, value: i64, _: cstring, _: rawptr) {
	context = runtime.default_context()
	// Seek can emit callbacks for the segment being discarded.
	if (kind == 0 || kind == 0x1c) && sync.atomic_load(&status.resetting) != 0 {return}
	switch kind {
	case 0:
		sync.atomic_store(&status.frame_ns, value); sync.atomic_add(&status.updates, 1)
	case 0x12, 0x13:
		sync.atomic_store(&status.error, i32(value == 0 ? -1 : value))
	case 0x16:
		sync.atomic_store(&status.loaded, 1)
	case 0x17:
		sync.atomic_store(&status.loaded, 0)
		sync.atomic_store(&status.playing, 0)
		sync.atomic_store(&status.unloaded, 1)
	case 0x1a:
		sync.atomic_store(&status.playing, 1)
	case 0x1b:
		sync.atomic_store(&status.playing, 0)
	case 0x1c:
		sync.atomic_store(&status.ended, 1)
	case 0x30:
		sync.atomic_add(&status.dropped, 1)
	}
}

close_decoder :: proc() -> bool {
	if api == nil {return true}
	accepted := unload(api)
	start := sdl.GetTicks()
	for sync.atomic_load(&status.unloaded) == 0 &&
	    sdl.GetTicks() - start < 3000 {poll_services(); sdl.Delay(5)}
	complete := sync.atomic_load(&status.unloaded) != 0
	fmt.printf("decoder unload accepted=%v completed=%v\n", accepted, complete)
	release_display()
	if !complete {running = false; return false}
	destroy(api); api = nil
	return true
}

stop_player :: proc() -> bool {
	ui.clear_subtitles()
	ui.clear_track_menu(&ui.audio_menu)
	configured_subtitle = -2
	save_playback_progress()
	delete(watch_source); watch_source = ""; watch_position = -1
	if session != nil {p.reader_cancel(session.reader)}
	ok := close_decoder()
	p.close(session); session = nil
	controls_visible, controls_dirty = false, false
	seek_pending, temporarily_playing = false, false
	seek_due_at, seek_started_at = 0, 0
	duration = 0
	return ok
}

show_controls :: proc() {
	controls_until = sdl.GetTicks() + 4000
	controls_dirty = true
}

start_player :: proc(start: f64, subtitle: i32 = -2) {
	ui.cancel_resume()
	if !stop_player() {return}
	show_controls()
	temporarily_playing = paused
	play_error = ""
	position, requested_start, duration = start, start, 0
	status = {
		frame_ns = -1,
	}
	bound, sent_eos, seek_pending = false, false, false
	seek_started_at = 0
	last_play = 0
	progress_at = sdl.GetTicks()
	session = p.open(source, start, audio_stream, ui.preferences, subtitle)
	if session != nil {watch_source = strings.clone(source)}
	if session == nil {
		play_error = "reader could not start"
		if library_mode {ui.notice = play_error; library_dirty = true} else {running = false}
	}
}

seek_player :: proc(target: f64) {
	target := target
	if session == nil {return}
	if duration > 0 {target = ui.seek_position(target, 0, duration)}
	if api != nil && !seek_pending {_ = pause(api)}
	position, requested_start = target, target
	seek_pending = true
	subs.flush(&ui.subtitle_overlay)
	sent_eos = false
	seek_started_at = sdl.GetTicks()
	// Combine held-key repeats before touching the reader or decoder.
	seek_due_at = seek_started_at + 150
	progress_at = seek_started_at
	show_controls()
}

open_decoder :: proc(info: p.Info) -> bool {
	language := info.audio_language
	vcodec := strings.clone_to_cstring(p.video_name(info.video_codec))
	defer delete(vcodec)
	width, height, fps: c.int
	if !videoLimits(vcodec, &width, &height, &fps) ||
	   info.width > width ||
	   info.height > height ||
	   info.fps_den <= 0 ||
	   f64(info.fps_num) / f64(info.fps_den) > f64(fps) + 0.1 {
		play_error = "video exceeds the installed hardware decoder limits"; return false
	}
	data, ok := native_load_request(APP_ID, info, requested_start)
	defer delete(data)
	if !ok {return false}
	body := strings.clone_to_cstring(string(data))
	defer delete(body)
	api = create(nil)
	if api == nil {return false}
	id := string(getMediaID(api))
	hdr := ""
	if info.transfer == 16 {hdr = ",\"hdrType\":\"HDR10\""}
	if info.transfer == 18 {hdr = ",\"hdrType\":\"HLG\""}
	metadata := fmt.aprintf(
		`{{"context":"%s","content":"movie","video":{{"width":%d,"height":%d,"frameRate":%.6f,"scanType":"VIDEO_PROGRESSIVE","path":"network"%s}}}}`,
		id,
		info.width,
		info.height,
		f64(info.fps_num) / f64(info.fps_den),
		hdr,
	)
	defer delete(metadata)
	if !attach_display(APP_ID, id, metadata, 10, true) {return false}
	notifyForeground(api)
	fmt.printf(
		"decoder video=%s audio=%s size=%dx%d transfer=%d channels=%d audio_stream=%d language=%s\n",
		p.video_name(info.video_codec),
		p.audio_name(info.audio_codec),
		info.width,
		info.height,
		info.transfer,
		info.channels,
		info.audio_stream,
		strings.trim_right(string(language[:]), "\x00"),
	)
	return load(api, body, native_event, nil)
}

feed_track :: proc(track: int) -> bool {
	packets := &session.packets[track]
	for queue.len(packets^) > 0 {
		packet := queue.front(packets)
		info := packet.info
		if track == 1 && info.pts + info.duration <= requested_start {
			_ = queue.pop_front(
				packets,
			); session.bytes -= i64(info.size); p.packet_free(packet); continue
		}
		if info.pts > position + 1 {break}
		body := fmt.caprintf(
			`{{"bufferAddr":"0x%x","bufferSize":%d,"pts":%d,"esData":%d}}`,
			uintptr(info.data),
			info.size,
			i64(max(0, info.pts) * 1e9),
			track == 0 ? 1 : 2,
		)
		reply: [256]u8
		ok := feed(api, body, raw_data(reply[:]), len(reply))
		delete(body)
		if !ok {return false}
		text := string(cstring(raw_data(reply[:])))
		if strings.contains(text, "BufferFull") || strings.contains(text, "Pending") {break}
		if !strings.contains(text, "Ok") {return false}
		_ = queue.pop_front(packets)
		session.bytes -= i64(info.size)
		p.packet_free(packet)
	}
	return true
}

poll_player :: proc() {
	if session == nil {return}
	if seek_due_at != 0 {
		if sdl.GetTicks() < seek_due_at {return}
		seek_due_at = 0
		if !p.seek(
			session,
			requested_start,
		) {play_error = "reader seek failed"; running = false; return}
	}
	if sync.atomic_load(&status.error) !=
	   0 {play_error = "native decoder rejected the stream"; running = false; return}
	sync.mutex_lock(&session.mutex)
	defer sync.mutex_unlock(&session.mutex)
	if session.error != 0 {
		if session.error == p.UNSUPPORTED_AUDIO || session.error == p.NO_ORIGINAL_AUDIO {
			fresh := len(ui.audio_menu.options) == 0
			poll_audio()
			for option in ui.audio_menu.options {
				if !option.supported {continue}
				if fresh {ui.open_track_menu(&ui.audio_menu); show_controls()}
				return // Wait for an explicit audio choice; never replace an original with a dub.
			}
		}
		play_error = string(p.reader_error(session.error))
		fmt.eprintln("reader error:", session.error, "stage:", session.reader.stage)
		if session.reader.nfs !=
		   nil {fmt.eprintln("NFS:", string(nfs.nfs_get_error(session.reader.nfs)))}
		running = false
		return
	}
	now := sdl.GetTicks()
	if paused && bound && !seek_pending {progress_at = now}
	if now - progress_at > 45000 {play_error = "playback timed out"; running = false; return}
	if !session.ready {return}
	duration = session.info.duration
	if api == nil || seek_pending {
		ready, exhausted := p.prefill(session, requested_start)
		if exhausted {
			// An exhausted seek is not proof of completed playback. Keep saved progress.
			if api == nil &&
			   requested_start == 0 {play_error = "media ended before audio and video were ready"}
			running = false
			return
		}
		if !ready {return}
		if api == nil {
			if !open_decoder(
				session.info,
			) {if play_error == "" {play_error = "decoder load failed"}; running = false; return}
		} else {
			// Native Seek uses milliseconds and retains the last picture itself.
			sync.atomic_store(&status.resetting, 1)
			body := fmt.caprintf(
				`{{"position":%d,"retainLastRenderedFrame":true}}`,
				i64(requested_start * 1000),
			)
			ok := native_seek(api, body)
			delete(body)
			sync.atomic_store(&status.frame_ns, -1)
			sync.atomic_store(&status.playing, 0)
			sync.atomic_store(&status.ended, 0)
			sync.atomic_store(&status.resetting, 0)
			if !ok {play_error = "native seek failed"; running = false; return}
		}
		if seek_pending {
			last_play = 0
			seek_pending = false
			fmt.printf(
				"player seek prepared_ms=%d target=%.3f\n",
				sdl.GetTicks() - seek_started_at,
				requested_start,
			)
		}
	}
	if sync.atomic_load(&status.loaded) != 0 && !bound {
		task: c.long
		_ = AcbAPI_setSinkType(acb_id, 0)
		if AcbAPI_setState(acb_id, .Foreground, .Loaded, &task) <
		   0 {play_error = "display bind failed"; running = false; return}
		bound = true
	}
	poll_audio()
	poll_subtitles()
	if !feed_track(1) ||
	   !feed_track(0) {play_error = "decoder packet feed failed"; running = false; return}
	frame := sync.atomic_load(&status.frame_ns)
	if frame >= 0 {
		if seek_started_at != 0 {
			fmt.printf(
				"player seek first_frame_ms=%d target=%.3f\n",
				sdl.GetTicks() - seek_started_at,
				requested_start,
			)
			seek_started_at = 0
		}
		if temporarily_playing {
			// A fresh decoder needs one presented frame before restoring pause.
			if paused {_ = pause(api)}
			temporarily_playing = false
		}
		watch_position = f64(frame) / 1e9
		next := max(position, watch_position)
		if next > position {progress_at = sdl.GetTicks()}
		position = next
		session.position = position
	}
	sync.cond_signal(&session.changed)
	if (!paused || temporarily_playing) &&
	   bound &&
	   sync.atomic_load(&status.playing) == 0 &&
	   sdl.GetTicks() - last_play > 250 {
		_ = play(api); last_play = sdl.GetTicks()
	}
	if session.eof &&
	   queue.len(session.packets[0]) == 0 &&
	   queue.len(session.packets[1]) == 0 &&
	   !sent_eos {
		// Discard end events from an earlier segment before sending real EOF.
		sync.atomic_store(&status.ended, 0)
		sent_eos = pushEOS(api)
	}
	if sent_eos && sync.atomic_load(&status.ended) != 0 {running = false}
}

set_paused :: proc(value: bool) {
	show_controls()
	if api != nil && value {_ = pause(api)}
	paused = value
	if value {save_playback_progress()}
}
