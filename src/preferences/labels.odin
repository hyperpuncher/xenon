package preferences

import "core:fmt"
import "core:strings"

Audio_Label_Info :: struct {
	language:  string,
	codec:     string,
	title:     string,
	channels:  int,
	track_num: int,
	original:  bool,
	supported: bool,
}

Subtitle_Label_Info :: struct {
	language:  string,
	codec:     string,
	title:     string,
	track_num: int,
	external:  bool,
	forced:    bool,
	sdh:       bool,
	supported: bool,
}

@(private = "file")
language_name :: proc(tag: string) -> string {
	clean := strings.trim_space(tag)
	if clean == "" || strings.equal_fold(clean, "und") {return ""}
	if lang := language(clean); lang != .None {return LANGUAGES[lang].name}
	if dash := strings.index_byte(clean, '-'); dash > 0 {clean = clean[:dash]}
	return strings.to_upper(clean, context.temp_allocator)
}

@(private = "file")
short_audio_codec :: proc(raw, title: string) -> string {
	clean := strings.trim_space(raw)
	if clean == "" {return ""}
	lower := strings.to_lower(clean, context.temp_allocator)
	switch lower {
	case "aac", "audio/mp4a-latm":
		return "AAC"
	case "ac3", "audio/ac3":
		return "AC3"
	case "eac3", "audio/eac3":
		return contains_fold(title, "atmos") ? "EAC3 Atmos" : "EAC3"
	case "audio/eac3-joc":
		return "EAC3 Atmos"
	case "truehd", "mlp", "audio/true-hd":
		return contains_fold(title, "atmos") ? "TrueHD Atmos" : "TrueHD"
	case "dts", "audio/vnd.dts":
		if contains_fold(title, "dts:x") || contains_fold(title, "dts-x") {return "DTS:X"}
		if contains_fold(title, "dts-hd ma") || contains_fold(title, "dts-hd master") {
			return "DTS-HD MA"
		}
		if contains_fold(title, "dts-hd") {return "DTS-HD"}
		return "DTS"
	case "audio/vnd.dts.hd":
		return(
			contains_fold(title, "master") || contains_fold(title, " ma") ? "DTS-HD MA" : "DTS-HD" \
		)
	case "audio/vnd.dts.uhd":
		return "DTS:X"
	case "flac", "audio/flac":
		return "FLAC"
	case "opus", "audio/opus":
		return "Opus"
	case "vorbis", "audio/vorbis":
		return "Vorbis"
	case "mp3", "audio/mpeg":
		return "MP3"
	case "audio/raw":
		return "PCM"
	}
	if strings.has_prefix(lower, "pcm_") {return "PCM"}
	if slash := strings.last_index_byte(clean, '/'); slash >= 0 {clean = clean[slash + 1:]}
	return strings.to_upper(clean, context.temp_allocator)
}

@(private = "file")
short_subtitle_codec :: proc(raw: string) -> string {
	clean := strings.trim_space(raw)
	if query := strings.index_byte(clean, '?'); query >= 0 {clean = clean[:query]}
	if clean == "" {return ""}
	switch subtitle_format(clean) {
	case .SRT:
		return "SRT"
	case .VTT:
		return "VTT"
	case .ASS:
		return "ASS"
	case .Bitmap:
		lower := strings.to_lower(clean, context.temp_allocator)
		if contains_fold(clean, "pgs") || strings.has_suffix(lower, ".sup") {return "PGS"}
		if contains_fold(clean, "vobsub") ||
		   contains_fold(clean, "dvd") ||
		   strings.has_suffix(lower, ".sub") {return "VobSub"}
		if contains_fold(clean, "dvb") {return "DVB"}
		return "Bitmap"
	case .Unknown:
	}
	if slash := strings.last_index_byte(clean, '/'); slash >= 0 {clean = clean[slash + 1:]}
	return strings.to_upper(clean, context.temp_allocator)
}

@(private = "file")
channel_label :: proc(channels: int) -> string {
	if channels <= 0 {return ""}
	switch channels {
	case 1:
		return "1.0"
	case 2:
		return "2.0"
	case 6:
		return "5.1"
	case 8:
		return "7.1"
	case:
		return fmt.tprintf("%dch", channels)
	}
}

@(private = "file")
unwrap_pair :: proc(s: string, open, close: u8) -> (string, bool) {
	t := strings.trim_space(s)
	if len(t) < 2 || t[0] != open || t[len(t) - 1] != close {return t, false}
	depth := 0
	for i in 0 ..< len(t) {
		if t[i] == open {
			depth += 1
		} else if t[i] == close {
			depth -= 1
			if depth == 0 && i < len(t) - 1 {return t, false}
		}
	}
	return depth == 0 ? strings.trim_space(t[1:len(t) - 1]) : t, depth == 0
}

@(private = "file")
unwrap_brackets :: proc(s: string) -> string {
	t := strings.trim_space(s)
	if inner, ok := unwrap_pair(t, '(', ')'); ok {return inner}
	if inner, ok := unwrap_pair(t, '[', ']'); ok {return inner}
	return t
}

@(private = "file")
is_digits :: proc(s: string) -> bool {
	if s == "" {return false}
	for i in 0 ..< len(s) {
		if s[i] < '0' || s[i] > '9' {return false}
	}
	return true
}

@(private = "file")
is_channel_layout_token :: proc(tok: string) -> bool {
	dot := strings.index_byte(tok, '.')
	return dot > 0 && dot < len(tok) - 1 && is_digits(tok[:dot]) && is_digits(tok[dot + 1:])
}

@(private = "file")
in_words :: proc(tok: string, words: []string) -> bool {
	for word in words {
		if strings.equal_fold(tok, word) {return true}
	}
	return false
}

@(private = "file")
is_unit_token :: proc(tok: string) -> bool {
	return in_words(tok, {"ch", "channel", "channels", "kbps", "mbps", "khz", "hz", "bit"})
}

@(private = "file")
is_num_with_unit :: proc(tok: string) -> bool {
	i := 0
	for i < len(tok) && tok[i] >= '0' && tok[i] <= '9' {i += 1}
	if i == 0 || i == len(tok) {return false}
	rest := tok[i:]
	if len(rest) > 0 && rest[0] == '-' {rest = rest[1:]}
	return is_unit_token(rest)
}

@(private = "file")
is_strict_audio_tech :: proc(tok: string) -> bool {
	return(
		is_channel_layout_token(tok) ||
		is_num_with_unit(tok) ||
		in_words(
			tok,
			{
				"ac3",
				"ac-3",
				"eac3",
				"e-ac-3",
				"dd",
				"dd+",
				"ddp",
				"dts",
				"dts-hd",
				"dts:x",
				"dts-x",
				"ma",
				"hra",
				"truehd",
				"atmos",
				"flac",
				"aac",
				"opus",
				"vorbis",
				"mp3",
				"lpcm",
				"pcm",
			},
		) \
	)
}

@(private = "file")
is_audio_tech_segment :: proc(seg: string, track_lang: Language) -> bool {
	tokens := strings.fields(seg, context.temp_allocator)
	if len(tokens) == 0 {return true}
	for i := 0; i < len(tokens); i += 1 {
		tok := strings.trim(tokens[i], ",;()[]")
		if tok == "" || is_strict_audio_tech(tok) {continue}
		if track_lang != .None && language(tok) == track_lang {continue}
		if is_digits(tok) &&
		   i + 1 < len(tokens) &&
		   is_unit_token(strings.trim(tokens[i + 1], ",;()[]")) {
			i += 1
			continue
		}
		if !in_words(
			tok,
			{"dolby", "digital", "plus", "master", "audio", "surround", "stereo", "mono"},
		) {return false}
	}
	return true
}

@(private = "file")
is_title_sep :: proc(ch: u8) -> bool {
	return(
		ch == ' ' ||
		ch == '.' ||
		ch == '-' ||
		ch == '_' ||
		ch == ':' ||
		ch == '/' ||
		ch == '(' ||
		ch == '[' \
	)
}

@(private = "file")
strip_leading_lang :: proc(t, lang: string) -> string {
	if t == "" {return ""}
	track_lang := language(lang)
	if track_lang != .None {
		if language(unwrap_brackets(t)) == track_lang {return ""}
		end := 0
		for end < len(t) && !is_title_sep(t[end]) {end += 1}
		if end > 0 && language(t[:end]) == track_lang {
			return unwrap_brackets(strings.trim_left(t[end:], " .-_:/"))
		}
	} else if lang != "" && !strings.equal_fold(lang, "und") && strings.equal_fold(t, lang) {
		return ""
	}
	return t
}

@(private = "file")
clean_audio_title :: proc(title, lang: string) -> string {
	t := strings.trim_space(title)
	if t == "" {return ""}
	track_lang := language(lang)

	// Handle slash-separated MediaInfo dumps like "DTS-HD Master Audio / English / 4306 kbps / 5.1".
	if strings.contains(t, " / ") {
		parts := strings.split(t, " / ", context.temp_allocator)
		has_tech := false
		for p in parts {
			if is_audio_tech_segment(p, track_lang) {has_tech = true; break}
		}
		if has_tech {
			kept := make([dynamic]string, 0, len(parts), context.temp_allocator)
			for p in parts {
				if !is_audio_tech_segment(p, track_lang) {append(&kept, strings.trim_space(p))}
			}
			t = strings.join(kept[:], " / ", context.temp_allocator)
		}
	}
	if t == "" {return ""}

	// Handle leading tech prefixes like "AC3 5.1 384 Kbps - [Tycoon]".
	if dash := strings.index(t, " - "); dash > 0 && is_audio_tech_segment(t[:dash], track_lang) {
		t = unwrap_brackets(t[dash + 3:])
	}
	t = strip_leading_lang(t, lang)
	if t == "" || is_audio_tech_segment(t, track_lang) {return ""}

	// Strip remaining leading/trailing strict tech tokens like "2.0 FLAC" in "Commentary 2.0 FLAC".
	tokens := strings.fields(t, context.temp_allocator)
	lo, hi := 0, len(tokens)
	for lo < hi {
		tok := strings.trim(tokens[lo], ",;:")
		if is_strict_audio_tech(tok) || (track_lang != .None && language(tok) == track_lang) {
			lo += 1
		} else if is_digits(tok) &&
		   lo + 1 < hi &&
		   is_unit_token(strings.trim(tokens[lo + 1], ",;:")) {
			lo += 2
		} else {
			break
		}
	}
	for hi > lo {
		tok := strings.trim(tokens[hi - 1], ",;:")
		if is_strict_audio_tech(tok) {
			hi -= 1
		} else if is_unit_token(tok) &&
		   hi - 2 >= lo &&
		   is_digits(strings.trim(tokens[hi - 2], ",;:")) {
			hi -= 2
		} else {
			break
		}
	}
	if lo >= hi {return ""}
	if lo == 0 && hi == len(tokens) {return t}
	return unwrap_brackets(strings.join(tokens[lo:hi], " ", context.temp_allocator))
}

@(private = "file")
clean_subtitle_title :: proc(title, lang: string, external_sub := false) -> string {
	t := strings.trim_space(title)
	if t == "" {return ""}
	if external_sub && strings.has_suffix(t, ")") {
		if open := strings.last_index_byte(t, '('); open >= 0 {
			inside := strings.trim_space(t[open + 1:len(t) - 1])
			if subtitle_format(inside) != .Unknown {
				t = strings.trim_space(t[:open])
			}
		}
	}
	t = strip_leading_lang(t, lang)
	if t == "" {return ""}
	// Drop generic "subtitle eng" / "subtitles" titles when nothing else remains.
	track_lang := language(lang)
	tokens := strings.fields(t, context.temp_allocator)
	if len(tokens) > 0 {
		all_generic := true
		for tok in tokens {
			clean := strings.trim(tok, ",;()[]")
			if strings.equal_fold(clean, "subtitle") || strings.equal_fold(clean, "subtitles") {
				continue
			}
			if track_lang != .None && language(clean) == track_lang {continue}
			all_generic = false
			break
		}
		if all_generic {return ""}
	}
	return t
}

@(private = "file")
append_part :: proc(b: ^strings.Builder, part: string) {
	if part == "" {return}
	if strings.builder_len(b^) > 0 {strings.write_string(b, " • ")}
	strings.write_string(b, part)
}

@(private = "file")
append_primary :: proc(b: ^strings.Builder, lang, title: string, track_num: int) {
	if lang != "" {
		append_part(b, lang)
	} else if title == "" {
		append_part(b, track_num > 0 ? fmt.tprintf("Track %d", track_num) : "Unknown")
	}
}

audio_label :: proc(
	info: Audio_Label_Info,
	allocator := context.allocator,
) -> (
	label, badge: string,
) {
	b := strings.builder_make(0, 48, allocator)
	title := clean_audio_title(info.title, info.language)
	append_primary(&b, language_name(info.language), title, info.track_num)
	if info.original &&
	   !contains_fold(title, "original") &&
	   !contains_fold(title, "оригинал") {
		append_part(&b, "Original")
	}
	append_part(&b, title)
	if !info.supported {append_part(&b, "Not supported")}
	label = strings.to_string(b)

	codec := short_audio_codec(info.codec, info.title)
	ch := channel_label(info.channels)
	if codec != "" && ch != "" {
		badge = fmt.aprintf("%s %s", codec, ch, allocator = allocator)
	} else if codec != "" {
		badge = strings.clone(codec, allocator)
	} else if ch != "" {
		badge = strings.clone(ch, allocator)
	}
	return
}

subtitle_label :: proc(
	info: Subtitle_Label_Info,
	allocator := context.allocator,
) -> (
	label, badge: string,
) {
	b := strings.builder_make(0, 48, allocator)
	title := clean_subtitle_title(info.title, info.language, info.external)
	append_primary(&b, language_name(info.language), title, info.track_num)
	append_part(&b, title)
	forced_in_title, sdh_in_title, _ := subtitle_flags(title)
	if info.forced && !forced_in_title {append_part(&b, "Forced")}
	if info.sdh && !sdh_in_title {append_part(&b, "SDH")}
	if info.external {append_part(&b, "External")}
	if !info.supported {append_part(&b, "Not supported")}
	label = strings.to_string(b)

	if codec := short_subtitle_codec(info.codec); codec != "" {
		badge = strings.clone(codec, allocator)
	}
	return
}
