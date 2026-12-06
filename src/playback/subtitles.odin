package playback

import pref "../preferences"
import "core:strings"
import "core:sync"

Subtitle_Kind :: enum {
	Unsupported,
	SubRip,
	ASS,
}
Subtitle_Track :: struct {
	index:                  i32,
	kind:                   Subtitle_Kind,
	score:                  int,
	language, title, codec: string,
	header:                 []u8,
}

find_subtitles :: proc(r: ^Reader, order: pref.Priority = pref.DEFAULT.subtitles) {
	r.track_allocator = context.allocator
	r.info.subtitle_stream = -1
	best := -1
	for i in 0 ..< r.format.nb_streams {
		stream := r.format.streams[i]
		cp := stream.codecpar
		if cp.codec_type != 3 {continue}
		track := Subtitle_Track {
			index    = i32(i),
			language = strings.clone(metadata(stream.metadata, "language")),
			title    = strings.clone(metadata(stream.metadata, "title")),
			codec    = strings.clone(string(avcodec_get_name(cp.codec_id))),
		}
		switch track.codec {
		case "subrip":
			if avcodec_find_decoder_by_name("subrip") != nil {track.kind = .SubRip}
		case "ass", "ssa":
			if cp.extradata_size > 0 && cp.extradata_size <= 1024 * 1024 {
				track.kind = .ASS
				track.header = make([]u8, cp.extradata_size)
				copy(track.header, (cast([^]u8)cp.extradata)[:cp.extradata_size])
			}
		}
		forced_title, sdh_title, commentary_title := pref.subtitle_flags(track.title)
		score :=
			track.kind == .Unsupported ? 0 : pref.subtitle_score(order, {language = track.language, format = pref.subtitle_format(track.codec), default = (stream.disposition & 1) != 0, forced = (stream.disposition & 64) != 0 || forced_title, sdh = (stream.disposition & 128) != 0 || sdh_title, commentary = (stream.disposition & DISPOSITION_COMMENT) != 0 || commentary_title})
		track.score = score
		append(&r.info.subtitles, track)
		if score > 0 && (r.info.subtitle_stream < 0 || score > best) {
			best = score
			r.info.subtitle_stream = i32(i)
		}
	}
	_ = reader_select_subtitle(r, r.info.subtitle_stream)
}

reader_select_subtitle :: proc(r: ^Reader, index: i32) -> bool {
	if r.subtitle_decoder != nil {avcodec_free_context(&r.subtitle_decoder)}
	r.info.subtitle_stream = -1
	if index == -1 {return true}
	for track in r.info.subtitles {
		if track.index != index || track.kind == .Unsupported {continue}
		if track.kind == .SubRip {
			options: ^AVDictionary
			_ = av_dict_set(&options, "flags2", "+ass_ro_flush_noop", 0)
			defer av_dict_free(&options)
			codec := avcodec_find_decoder_by_name("subrip")
			r.subtitle_decoder = avcodec_alloc_context3(codec)
			if r.subtitle_decoder == nil {return false}
			if avcodec_parameters_to_context(
				   r.subtitle_decoder,
				   r.format.streams[index].codecpar,
			   ) <
				   0 ||
			   av_opt_set_q(r.subtitle_decoder, "time_base", {1, 1000}, 0) < 0 ||
			   av_opt_set_q(r.subtitle_decoder, "pkt_timebase", {1, 1000}, 0) < 0 ||
			   avcodec_open2(r.subtitle_decoder, codec, &options) < 0 {
				avcodec_free_context(&r.subtitle_decoder)
				return false
			}
		}
		r.info.subtitle_stream = index
		return true
	}
	return false
}

// The worker applies this selection with the next seek, without reopening NFS.
select_subtitle :: proc(s: ^Session, index: i32) -> bool {
	if s == nil {return false}
	sync.mutex_lock(&s.mutex)
	defer sync.mutex_unlock(&s.mutex)
	if s.info.width <= 0 || s.stopped || s.error != 0 {return false}
	if index != -1 {
		valid := false
		for track in s.info.subtitles {if track.index == index && track.kind != .Unsupported {valid = true; break}}
		if !valid {return false}
	}
	s.subtitle_stream = index
	return true
}

// Restore active cues before the video seek cluster, without queueing old video.
// Read at most one GOP or 16 MiB. The normal video seek is restored by the caller.
recover_subtitle_preroll :: proc(r: ^Reader, target: f64) -> bool {
	index := r.info.subtitle_stream
	if index < 0 {return false}
	video := r.format.streams[r.indices[0]]
	subtitle := r.format.streams[index]
	stamp := target + r.origin
	v := avformat_index_get_entry_from_timestamp(
		video,
		i64(stamp * f64(video.time_base.den) / f64(video.time_base.num)),
		1,
	)
	s := avformat_index_get_entry_from_timestamp(
		subtitle,
		i64(stamp * f64(subtitle.time_base.den) / f64(subtitle.time_base.num)),
		1,
	)
	if v == nil || s == nil || s.pos >= v.pos {return false}
	video_pos := v.pos
	start :=
		f64(s.timestamp) * f64(subtitle.time_base.num) / f64(subtitle.time_base.den) - r.origin
	if av_seek_frame(
		   r.format,
		   index,
		   i64(stamp * f64(subtitle.time_base.den) / f64(subtitle.time_base.num)),
		   1,
	   ) <
	   0 {return true}
	pending: [dynamic]^Packet
	bytes: i64
	for bytes < 16 * 1024 * 1024 && !sync.atomic_load(&r.cancelled) {
		result: i32
		packet := reader_next(r, &result)
		if packet == nil {break}
		bytes += packet.bytes
		info := packet.info
		done :=
			packet.packet.pos >= video_pos ||
			(info.track == 0 && packet.packet.flags & 1 != 0 && info.pts > start)
		if info.track == 2 &&
		   packet.packet.pos < video_pos &&
		   info.pts <= target &&
		   info.pts + info.duration > target {
			append(&pending, packet)
		} else {packet_free(packet)}
		if done {break}
	}
	r.preroll = pending
	return true
}
