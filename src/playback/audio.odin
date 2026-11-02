package playback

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
	if disposition & DISPOSITION_ORIGINAL != 0 {return 1000}
	if disposition & DISPOSITION_DUB != 0 {return -100}
	if strings.contains(lower, "original") ||
	   strings.contains(lower, "оригинал") {return 1000}
	if original_language != "" && strings.equal_fold(language, original_language) {return 900}
	if strings.contains(lower, "dub") ||
	   strings.contains(lower, "дубляж") ||
	   strings.contains(lower, "mvo") ||
	   strings.contains(lower, "dvo") {return -100}
	// Many remuxes name each translation but leave their source-language track
	// unnamed. Prefer that track over a named/default translation. No language
	// is assumed to be original merely because it is English.
	return (title == "" ? 100 : 0) + (disposition & DISPOSITION_DEFAULT != 0 ? 10 : 0)
}

original_audio :: proc(format: ^AVFormatContext) -> i32 {
	best: i32 = -1
	score := min(int)
	original_language := metadata(cast(^AVDictionary)format.metadata, "original_language")
	for stream in format.streams[:format.nb_streams] {
		if stream.codecpar.codec_type != 1 {continue}
		value := audio_score(
			stream.disposition,
			metadata(stream.metadata, "title"),
			metadata(stream.metadata, "language"),
			original_language,
		)
		if value >= 0 && value > score {score, best = value, stream.index}
	}
	return best
}
