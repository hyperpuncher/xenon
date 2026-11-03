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

// Never rank codecs here: an unsupported original must not become a dubbed track.
audio_score :: proc(disposition: i32, title, language, original_language: string) -> int {
	lower := strings.to_lower(title, context.temp_allocator)
	if disposition & (DISPOSITION_COMMENT | 1 << 8 | 1 << 9) != 0 ||
	   strings.contains(lower, "commentary") ||
	   strings.contains(lower, "комментар") ||
	   strings.contains(lower, "audio description") ||
	   strings.contains(lower, "тифло") {return -10000}
	dubbed :=
		disposition & DISPOSITION_DUB != 0 ||
		strings.contains(lower, "dub") ||
		strings.contains(lower, "дубляж") ||
		strings.contains(lower, "mvo") ||
		strings.contains(lower, "dvo")
	if dubbed {return -100}
	if disposition & DISPOSITION_ORIGINAL != 0 ||
	   strings.contains(lower, "original") ||
	   strings.contains(lower, "оригинал") {return 1000}
	if original_language != "" && strings.equal_fold(language, original_language) {return 900}
	return disposition & DISPOSITION_DEFAULT != 0 ? 10 : 0
}

original_audio :: proc(
	format: ^AVFormatContext,
	order: pref.Priority = pref.DEFAULT.audio,
) -> i32 {
	best: i32 = -1
	score, rank := min(int), 0
	is_original, supported: bool
	original_language := metadata(cast(^AVDictionary)format.metadata, "original_language")
	for stream in format.streams[:format.nb_streams] {
		if stream.codecpar.codec_type != 1 {continue}
		title, language :=
			metadata(stream.metadata, "title"), metadata(stream.metadata, "language")
		value := audio_score(stream.disposition, title, language, original_language)
		if value < 0 {continue}
		marked := value >= 900
		priority := pref.rank(order, language)
		compatible := supported_audio_codec(stream.codecpar) != 0
		better := best < 0
		if !better {
			// Explicit original markers win first. Language order only breaks ties
			// between equally marked or equally unmarked tracks.
			if marked !=
			   is_original {better = marked} else if priority != rank {better = priority > rank} else if value != score {better = value > score} else {better = compatible && !supported}
		}
		if better {
			score, rank = value, priority
			is_original, supported, best = marked, compatible, stream.index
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
				original = audio_score(stream.disposition, title, language, original_language) >=
				900,
				default = stream.disposition & DISPOSITION_DEFAULT != 0,
			},
		)
	}
}
