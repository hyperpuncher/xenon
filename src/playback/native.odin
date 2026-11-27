package playback

import nf "../nfs"
import pref "../preferences"
import "base:runtime"
import "core:c"
import "core:math"
import "core:mem"
import "core:strings"
import "core:sync"

Reader :: struct {
	source:           string,
	cancelled:        bool,
	stage:            i32,
	nfs:              ^nf.NFS_Context,
	file:             ^nf.NFS_File,
	size:             i64,
	io:               ^AVIOContext,
	format:           ^AVFormatContext,
	mux:              [2]^AVFormatContext,
	indices:          [2]i32,
	origin:           f64,
	info:             Info,
	subtitle_decoder: ^AVCodecContext,
	track_allocator:  mem.Allocator,
	preroll:          [dynamic]^Packet,
}
Packet :: struct {
	packet:    ^AVPacket,
	info:      Packet_Info,
	allocator: mem.Allocator,
	subtitle:  AVSubtitle,
	bytes:     i64,
}
Info :: struct {
	duration:                                                       f64,
	width, height, fps_num, fps_den, transfer:                      i32,
	video_codec, audio_codec, sample_rate, channels, audio_profile: i32,
	audio_stream:                                                   i32,
	audio_language:                                                 [16]u8,
	audio_tracks:                                                   [dynamic]Audio_Track, // Borrowed until reader_close.
	subtitle_stream:                                                i32,
	subtitles:                                                      [dynamic]Subtitle_Track, // Borrowed until reader_close.
}
Packet_Info :: struct {
	data:          [^]u8,
	size, track:   i32,
	pts, duration: f64,
}
EOF :: ERROR_EOF
UNSUPPORTED_VIDEO :: -20001
HIGH10 :: -20002
UNSUPPORTED_AUDIO :: -20003
WRONG_FFMPEG :: -20004
NO_ORIGINAL_AUDIO :: -20005

reader_error :: proc(error: i32) -> cstring {
	switch error {
	case UNSUPPORTED_VIDEO:
		return "unsupported video codec"
	case HIGH10:
		return "H.264 High 10 is not supported"
	case UNSUPPORTED_AUDIO:
		return "unsupported audio track; select AAC-LC, AC-3, E-AC-3, or DTS"
	case NO_ORIGINAL_AUDIO:
		return "no original audio track found"
	case WRONG_FFMPEG:
		return "FFmpeg 9 library ABI required"
	case:
		return "media read failed"
	}
}

reader_create :: proc(source: cstring) -> ^Reader {
	r := new(Reader)
	r.source = strings.clone(string(source))
	return r
}

reader_interrupt :: proc "c" (opaque: rawptr) -> c.int {
	context = runtime.default_context()
	r := cast(^Reader)opaque
	return c.int(sync.atomic_load(&r.cancelled))
}

open_input :: proc(r: ^Reader, format: rawptr = nil, limit: i64 = 0) -> i32 {
	r.format = avformat_alloc_context()
	if r.format == nil {return ERROR_MEMORY}
	r.format.interrupt_callback = {reader_interrupt, r}
	source := strings.clone_to_cstring(r.source)
	defer delete(source)
	is_nfs := strings.has_prefix(r.source, "nfs://")
	if is_nfs {
		if result := open_nfs(r, source); result < 0 {return result}
		if limit > 0 && r.size > limit {return ERROR_INVALID_DATA}
	} else if strings.contains(r.source, "://") {return ERROR_ARGUMENT}
	return avformat_open_input(&r.format, is_nfs ? nil : source, format, nil)
}

reader_open :: proc(
	r: ^Reader,
	audio_stream: i32,
	position: f64,
	preferences: pref.Config = pref.DEFAULT,
	subtitle: i32 = -2,
) -> i32 {
	if avformat_version() >> 16 != 63 ||
	   avcodec_version() >> 16 != 63 ||
	   avutil_version() >> 16 != 61 {return WRONG_FFMPEG}
	if math.is_nan(position) || math.is_inf(position) || position < 0 {return ERROR_ARGUMENT}
	av_log_set_level(-8)
	result := open_input(r)
	if result < 0 {return result}
	result = avformat_find_stream_info(r.format, nil)
	if result < 0 {return result}
	r.indices[0] = av_find_best_stream(r.format, 0, -1, -1, nil, 0)
	if r.indices[0] < 0 {return UNSUPPORTED_VIDEO}
	r.info.audio_stream = -1
	find_audio(r)
	r.indices[1] = audio_stream < 0 ? original_audio(r.format, preferences.audio) : audio_stream
	if audio_stream < 0 && r.indices[1] < 0 {return NO_ORIGINAL_AUDIO}
	if r.indices[1] < 0 || u32(r.indices[1]) >= r.format.nb_streams {return UNSUPPORTED_AUDIO}
	video, audio := r.format.streams[r.indices[0]], r.format.streams[r.indices[1]]
	vp, ap := video.codecpar, audio.codecpar
	if ap.codec_type != 1 {return UNSUPPORTED_AUDIO}
	r.info.audio_stream = r.indices[1]
	copy(r.info.audio_language[:15], metadata(audio.metadata, "language"))
	video_codec := string(avcodec_get_name(vp.codec_id))
	switch video_codec {
	case "h264":
		if vp.profile == 110 {return HIGH10}
		r.info.video_codec = 1
	case "hevc":
		r.info.video_codec = 2
	case "vp9":
		r.info.video_codec = 3
	case "av1":
		r.info.video_codec = 4
	case:
		return UNSUPPORTED_VIDEO
	}
	r.info.audio_codec = supported_audio_codec(ap)
	if r.info.audio_codec == 0 {return UNSUPPORTED_AUDIO}
	if !reset_framing(r) {return ERROR_INVALID_DATA}
	rate := av_guess_frame_rate(r.format, video, nil)
	r.info.width, r.info.height = vp.width, vp.height
	r.info.fps_num, r.info.fps_den = rate.num, rate.den
	r.info.transfer = vp.color_trc
	r.info.sample_rate, r.info.channels, r.info.audio_profile =
		ap.sample_rate, ap.channel_layout.channels, ap.profile
	r.info.duration = r.format.duration == NO_PTS ? 0 : f64(r.format.duration) / 1e6
	r.origin = r.format.start_time == NO_PTS ? 0 : f64(r.format.start_time) / 1e6
	find_subtitles(r, preferences.subtitles)
	if subtitle != -2 && !reader_select_subtitle(r, subtitle) {return ERROR_INVALID_DATA}
	if position > 0 {return reader_seek(r, position)}
	return 0
}

reader_seek :: proc(r: ^Reader, position: f64) -> i32 {
	if position < 0 || math.is_nan(position) || math.is_inf(position) {return ERROR_ARGUMENT}
	for packet in r.preroll {packet_free(packet)}
	delete(r.preroll); r.preroll = nil
	result := av_seek_frame(r.format, -1, i64((position + r.origin) * 1e6), 1)
	if result < 0 {return result}
	if r.subtitle_decoder != nil {avcodec_flush_buffers(r.subtitle_decoder)}
	if position > 0 && recover_subtitle_preroll(r, position) {
		result = av_seek_frame(r.format, -1, i64((position + r.origin) * 1e6), 1)
		if result < 0 {return result}
	}
	return reset_framing(r) ? 0 : ERROR_INVALID_DATA
}

reader_info :: proc(r: ^Reader, info: ^Info) {info^ = r.info}

reader_next :: proc(r: ^Reader, result: ^i32) -> ^Packet {
	result^ = 0
	if len(r.preroll) > 0 {
		packet := r.preroll[0]
		ordered_remove(&r.preroll, 0)
		return packet
	}
	for !sync.atomic_load(&r.cancelled) {
		p := av_packet_alloc()
		if p == nil {result^ = ERROR_MEMORY; return nil}
		result^ = av_read_frame(r.format, p)
		if result^ < 0 {av_packet_free(&p); return nil}
		track: i32 = -1
		if p.stream_index == r.indices[0] {track = 0}
		if p.stream_index == r.indices[1] {track = 1}
		if p.stream_index == r.info.subtitle_stream {track = 2}
		if track == 2 && p.size > 1024 * 1024 {av_packet_free(&p); continue}
		if track < 0 || (p.pts == NO_PTS && p.dts == NO_PTS) {av_packet_free(&p); continue}
		base := r.format.streams[p.stream_index].time_base
		seconds := f64(base.num) / f64(base.den)
		if track < 2 && r.mux[track] != nil {
			// Each framing muxer has one stream, regardless of the input index.
			index := p.stream_index
			p.stream_index = 0
			if !framing_frame(
				r.mux[track],
				&p,
			) {av_packet_free(&p); result^ = ERROR_INVALID_DATA; return nil}
			p.stream_index = index
		}
		out := new(Packet)
		out.allocator = context.allocator
		out.packet = p
		out.info = {
			p.data,
			p.size,
			track,
			f64(p.pts == NO_PTS ? p.dts : p.pts) * seconds - r.origin,
			f64(p.duration) * seconds,
		}
		out.bytes = i64(p.size)
		if track == 2 && r.subtitle_decoder != nil {
			av_packet_rescale_ts(p, base, {1, 1000})
			got: c.int
			if avcodec_decode_subtitle2(r.subtitle_decoder, &out.subtitle, &got, p) < 0 ||
			   got == 0 ||
			   out.subtitle.num_rects == 0 {packet_free(out); continue}
			for i in 0 ..< out.subtitle.num_rects {out.bytes += i64(len(string(out.subtitle.rects[i].ass)))}
		}
		return out
	}
	result^ = ERROR_EXIT
	return nil
}

packet_info :: proc(packet: ^Packet, info: ^Packet_Info) {info^ = packet.info}
packet_free :: proc(packet: ^Packet) {
	if packet == nil {return}
	avsubtitle_free(&packet.subtitle)
	av_packet_free(&packet.packet)
	free(packet, packet.allocator)
}
reader_cancel :: proc(r: ^Reader) {if r != nil {sync.atomic_store(&r.cancelled, true)}}
reader_close :: proc(r: ^Reader) {
	if r == nil {return}
	if r.subtitle_decoder != nil {avcodec_free_context(&r.subtitle_decoder)}
	for packet in r.preroll {packet_free(packet)}
	delete(r.preroll)
	for track in r.info.subtitles {
		delete(track.language, r.track_allocator); delete(track.title, r.track_allocator)
		delete(track.codec, r.track_allocator); delete(track.header, r.track_allocator)
	}
	for track in r.info.audio_tracks {
		delete(
			track.language,
			r.track_allocator,
		); delete(track.title, r.track_allocator); delete(track.codec, r.track_allocator)
	}
	delete(r.info.audio_tracks)
	delete(r.info.subtitles)
	for mux in r.mux {if mux != nil {avformat_free_context(mux)}}
	if r.format != nil {avformat_close_input(&r.format)}
	if r.io != nil {av_freep(&r.io.buffer); avio_context_free(&r.io)}
	if r.file != nil {_ = nf.nfs_close(r.nfs, r.file)}
	if r.nfs != nil {nf.nfs_destroy_context(r.nfs)}
	delete(r.source)
	free(r)
}
