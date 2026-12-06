package preferences

import "core:fmt"
import "core:strings"

Audio_Label_Info :: struct {
	language:  string,
	codec:     string,
	title:     string,
	channels:  int,
	original:  bool,
	supported: bool,
}

Subtitle_Label_Info :: struct {
	language:  string,
	codec:     string,
	title:     string,
	external:  bool,
	forced:    bool,
	sdh:       bool,
	supported: bool,
}

@(private = "file")
write_upper_ascii :: proc(b: ^strings.Builder, s: string) {
	for i in 0 ..< len(s) {
		ch := s[i]
		if ch >= 'a' && ch <= 'z' {ch -= 'a' - 'A'}
		strings.write_byte(b, ch)
	}
}

@(private = "file")
write_language_code :: proc(b: ^strings.Builder, tag: string) {
	clean := strings.trim_space(tag)
	if clean == "" || strings.equal_fold(clean, "und") {
		strings.write_string(b, "UND")
		return
	}
	if lang := language(clean); lang != .None {
		write_upper_ascii(b, LANGUAGES[lang].code)
		return
	}
	if dash := strings.index_byte(clean, '-'); dash > 0 {clean = clean[:dash]}
	write_upper_ascii(b, clean)
}

@(private = "file")
short_audio_codec :: proc(raw: string) -> string {
	clean := strings.trim_space(raw)
	if clean == "" {return ""}
	lower := strings.to_lower(clean, context.temp_allocator)
	switch lower {
	case "aac", "audio/mp4a-latm":
		return "AAC"
	case "ac3", "audio/ac3":
		return "AC3"
	case "eac3", "audio/eac3":
		return "EAC3"
	case "audio/eac3-joc":
		return "EAC3 Atmos"
	case "truehd", "mlp", "audio/true-hd":
		return "TrueHD"
	case "dts", "audio/vnd.dts":
		return "DTS"
	case "audio/vnd.dts.hd":
		return "DTS-HD"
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
unwrap_parens :: proc(s: string) -> string {
	t := strings.trim_space(s)
	if len(t) < 2 || t[0] != '(' || t[len(t) - 1] != ')' {return t}
	depth := 0
	for i in 0 ..< len(t) {
		if t[i] == '(' {
			depth += 1
		} else if t[i] == ')' {
			depth -= 1
			if depth == 0 && i < len(t) - 1 {return t}
		}
	}
	return depth == 0 ? strings.trim_space(t[1:len(t) - 1]) : t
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
clean_track_title :: proc(title, lang: string, external_sub := false) -> string {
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
	if t == "" {return ""}
	track_lang := language(lang)
	if track_lang != .None {
		if language(unwrap_parens(t)) == track_lang {return ""}
		end := 0
		for end < len(t) && !is_title_sep(t[end]) {end += 1}
		if end > 0 && language(t[:end]) == track_lang {
			return unwrap_parens(strings.trim_left(t[end:], " .-_:/"))
		}
	} else if lang != "" && !strings.equal_fold(lang, "und") && strings.equal_fold(t, lang) {
		return ""
	}
	return t
}

audio_label :: proc(info: Audio_Label_Info, allocator := context.allocator) -> string {
	b := strings.builder_make(0, 64, allocator)
	write_language_code(&b, info.language)
	codec := short_audio_codec(info.codec)
	ch := channel_label(info.channels)
	if codec != "" || ch != "" {
		strings.write_string(&b, " • ")
		if codec != "" {strings.write_string(&b, codec)}
		if codec != "" && ch != "" {strings.write_byte(&b, ' ')}
		if ch != "" {strings.write_string(&b, ch)}
	}
	title := clean_track_title(info.title, info.language)
	if info.original &&
	   !contains_fold(title, "original") &&
	   !contains_fold(title, "оригинал") {
		strings.write_string(&b, " • Original")
	}
	if title != "" {
		strings.write_string(&b, " • ")
		strings.write_string(&b, title)
	}
	if !info.supported {
		strings.write_string(&b, " • Not supported")
	}
	return strings.to_string(b)
}

subtitle_label :: proc(info: Subtitle_Label_Info, allocator := context.allocator) -> string {
	b := strings.builder_make(0, 64, allocator)
	write_language_code(&b, info.language)
	if codec := short_subtitle_codec(info.codec); codec != "" {
		strings.write_string(&b, " • ")
		strings.write_string(&b, codec)
	}
	title := clean_track_title(info.title, info.language, info.external)
	if title != "" {
		strings.write_string(&b, " • ")
		strings.write_string(&b, title)
	}
	forced_in_title, sdh_in_title, _ := subtitle_flags(title)
	if info.forced && !forced_in_title {strings.write_string(&b, " • Forced")}
	if info.sdh && !sdh_in_title {strings.write_string(&b, " • SDH")}
	if info.external {strings.write_string(&b, " • External")}
	if !info.supported {strings.write_string(&b, " • Not supported")}
	return strings.to_string(b)
}
