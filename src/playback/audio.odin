package playback

import pref "../preferences"
import "core:strings"

DISPOSITION_DEFAULT :: 1 << 0
DISPOSITION_DUB :: 1 << 1
DISPOSITION_ORIGINAL :: 1 << 2
DISPOSITION_COMMENT :: 1 << 3

metadata :: proc(dictionary: ^AVDictionary, key: cstring) -> string {
	entry := av_dict_get(dictionary, key, nil, 0)
	return entry == nil ? "" : string(entry.value)
}

audio_candidate :: proc(
	disposition: i32,
	title, language, original_language: string,
	supported := false,
) -> pref.Audio_Candidate {
	return {
		language = language,
		title = title,
		original_language = original_language,
		default = disposition & DISPOSITION_DEFAULT != 0,
		original = disposition & DISPOSITION_ORIGINAL != 0,
		dub = disposition & DISPOSITION_DUB != 0,
		commentary = disposition & (DISPOSITION_COMMENT | 1 << 8) != 0,
		visual_impaired = disposition & (1 << 9) != 0,
		supported = supported,
	}
}

original_audio :: proc(
	format: ^AVFormatContext,
	order: pref.Priority = pref.DEFAULT.audio,
) -> i32 {
	best: i32 = -1
	best_score := min(int)
	original_language := metadata(cast(^AVDictionary)format.metadata, "original_language")
	for stream in format.streams[:format.nb_streams] {
		if stream.codecpar.codec_type != 1 {continue}
		title, language :=
			metadata(stream.metadata, "title"), metadata(stream.metadata, "language")
		candidate := audio_candidate(
			stream.disposition,
			title,
			language,
			original_language,
			supported_audio_codec(stream.codecpar) != 0,
		)
		score := pref.audio_score(order, candidate)
		if score < 0 {continue}
		if best < 0 || score > best_score {
			best_score = score
			best = stream.index
		}
	}
	return best
}

Audio_Track :: struct {
	index:                        i32,
	language, title, codec:       string,
	channels:                     i32,
	supported, original, default: bool,
}

supported_audio_codec :: proc(cp: ^Codec_Parameters) -> i32 {
	switch string(avcodec_get_name(cp.codec_id)) {
	case "aac":
		if cp.extradata_size < 2 {return 0}
		asc := cast([^]u8)cp.extradata
		if _, valid := aac_config({asc[0], asc[1]}); valid {return 1}
	case "ac3":
		return 2
	case "eac3":
		return 3
	case "dts":
		return 4
	}
	return 0
}

find_audio :: proc(r: ^Reader) {
	r.track_allocator = context.allocator
	original_language := metadata(cast(^AVDictionary)r.format.metadata, "original_language")
	for stream in r.format.streams[:r.format.nb_streams] {
		if stream.codecpar.codec_type != 1 {continue}
		title, language :=
			metadata(stream.metadata, "title"), metadata(stream.metadata, "language")
		append(
			&r.info.audio_tracks,
			Audio_Track {
				index = stream.index,
				language = strings.clone(language),
				title = strings.clone(title),
				codec = strings.clone(string(avcodec_get_name(stream.codecpar.codec_id))),
				channels = stream.codecpar.channel_layout.channels,
				supported = supported_audio_codec(stream.codecpar) != 0,
				original = pref.audio_base_score(
					audio_candidate(stream.disposition, title, language, original_language),
				) >=
				900,
				default = stream.disposition & DISPOSITION_DEFAULT != 0,
			},
		)
	}
}
