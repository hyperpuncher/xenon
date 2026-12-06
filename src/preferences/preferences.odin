package preferences

import "../storage"
import "core:encoding/json"
import "core:os"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

Language :: enum {
	None,
	eng,
	jpn,
	kor,
	rus,
	fra,
	deu,
	spa,
	ita,
	por,
	zho,
	ukr,
	swe,
	fin,
	nor,
	dan,
	nld,
	pol,
	ces,
	ron,
	hun,
	bul,
	ell,
	hrv,
	srp,
	slv,
	slk,
	lit,
	lav,
	est,
	tur,
	ara,
	heb,
	hin,
	tam,
	tel,
	kan,
	mal,
	isl,
	vie,
	tha,
	ind,
	msa,
	fil,
	aze,
	kaz,
	uzb,
	cat,
	eus,
	glg,
	mkd,
}
Language_Info :: struct {
	code, name, short, legacy: string,
}
LANGUAGES := [Language]Language_Info {
	.None = {"", "None", "", ""},
	.eng  = {"eng", "English", "en", ""},
	.jpn  = {"jpn", "Japanese", "ja", ""},
	.kor  = {"kor", "Korean", "ko", ""},
	.rus  = {"rus", "Russian", "ru", ""},
	.fra  = {"fra", "French", "fr", "fre"},
	.deu  = {"deu", "German", "de", "ger"},
	.spa  = {"spa", "Spanish", "es", ""},
	.ita  = {"ita", "Italian", "it", ""},
	.por  = {"por", "Portuguese", "pt", ""},
	.zho  = {"zho", "Chinese", "zh", "chi"},
	.ukr  = {"ukr", "Ukrainian", "uk", ""},
	.swe  = {"swe", "Swedish", "sv", ""},
	.fin  = {"fin", "Finnish", "fi", ""},
	.nor  = {"nor", "Norwegian", "no", "nob"},
	.dan  = {"dan", "Danish", "da", ""},
	.nld  = {"nld", "Dutch", "nl", "dut"},
	.pol  = {"pol", "Polish", "pl", ""},
	.ces  = {"ces", "Czech", "cs", "cze"},
	.ron  = {"ron", "Romanian", "ro", "rum"},
	.hun  = {"hun", "Hungarian", "hu", ""},
	.bul  = {"bul", "Bulgarian", "bg", ""},
	.ell  = {"ell", "Greek", "el", "gre"},
	.hrv  = {"hrv", "Croatian", "hr", ""},
	.srp  = {"srp", "Serbian", "sr", ""},
	.slv  = {"slv", "Slovenian", "sl", ""},
	.slk  = {"slk", "Slovak", "sk", "slo"},
	.lit  = {"lit", "Lithuanian", "lt", ""},
	.lav  = {"lav", "Latvian", "lv", ""},
	.est  = {"est", "Estonian", "et", ""},
	.tur  = {"tur", "Turkish", "tr", ""},
	.ara  = {"ara", "Arabic", "ar", ""},
	.heb  = {"heb", "Hebrew", "he", ""},
	.hin  = {"hin", "Hindi", "hi", ""},
	.tam  = {"tam", "Tamil", "ta", ""},
	.tel  = {"tel", "Telugu", "te", ""},
	.kan  = {"kan", "Kannada", "kn", ""},
	.mal  = {"mal", "Malayalam", "ml", ""},
	.isl  = {"isl", "Icelandic", "is", "ice"},
	.vie  = {"vie", "Vietnamese", "vi", ""},
	.tha  = {"tha", "Thai", "th", ""},
	.ind  = {"ind", "Indonesian", "id", ""},
	.msa  = {"msa", "Malay", "ms", "may"},
	.fil  = {"fil", "Filipino", "tl", ""},
	.aze  = {"aze", "Azerbaijani", "az", ""},
	.kaz  = {"kaz", "Kazakh", "kk", ""},
	.uzb  = {"uzb", "Uzbek", "uz", ""},
	.cat  = {"cat", "Catalan", "ca", ""},
	.eus  = {"eus", "Basque", "eu", "baq"},
	.glg  = {"glg", "Galician", "gl", ""},
	.mkd  = {"mkd", "Macedonian", "mk", "mac"},
}
Priority :: [6]Language
Library_Tab :: enum {
	Movies,
	Series,
}
Sort :: enum {
	Alphabetic,
	Newest,
	Last_Played,
}
Config :: struct {
	audio, subtitles: Priority,
	library_tab:      Library_Tab,
	sort:             Sort,
}

DEFAULT :: Config {
	audio     = {.eng, .jpn, .kor, .None, .None, .None},
	subtitles = {.eng, .rus, .None, .None, .None, .None},
}
language :: proc(tag: string) -> Language {
	if i := strings.index_byte(tag, '-'); i >= 0 {return language(tag[:i])}
	if tag == "" || tag == "und" {return .None}
	for info, lang in LANGUAGES {
		if lang == .None {continue}
		if strings.equal_fold(tag, info.code) ||
		   strings.equal_fold(tag, info.short) ||
		   strings.equal_fold(tag, info.name) ||
		   (info.legacy != "" && strings.equal_fold(tag, info.legacy)) {return lang}
	}
	return .None
}

// Expand a priority list into all matching ISO codes in preference order.
codes :: proc(order: Priority, allocator := context.allocator) -> []string {
	out := make([dynamic]string, 0, len(order) * 2, allocator)
	for lang in order {
		if lang == .None {continue}
		info := LANGUAGES[lang]
		if info.code != "" {append(&out, info.code)}
		if info.short != "" {append(&out, info.short)}
		if info.legacy != "" {append(&out, info.legacy)}
	}
	return out[:]
}

// A higher rank means an earlier explicit preference. Unknown languages do not match.
rank :: proc(order: Priority, tag: string) -> int {
	lang := language(tag)
	if lang == .None {return 0}
	for want, i in order {if want == lang {return len(order) - i}}
	return 0
}

// Zero-allocation UTF-8 case-insensitive substring match for lowercase needles.
contains_fold :: proc(haystack, needle: string) -> bool {
	if needle == "" {return true}
	if len(haystack) < len(needle) {return false}
	for start := 0; start < len(haystack); {
		hi := start
		ni := 0
		matched := true
		for ni < len(needle) {
			if hi >= len(haystack) {
				matched = false
				break
			}
			hr, hw := utf8.decode_rune_in_string(haystack[hi:])
			nr, nw := utf8.decode_rune_in_string(needle[ni:])
			if unicode.to_lower(hr) != unicode.to_lower(nr) {
				matched = false
				break
			}
			hi += hw
			ni += nw
		}
		if matched {return true}
		_, step := utf8.decode_rune_in_string(haystack[start:])
		start += max(step, 1)
	}
	return false
}

Audio_Candidate :: struct {
	language:          string,
	title:             string,
	original_language: string,
	default:           bool,
	original:          bool,
	dub:               bool,
	commentary:        bool,
	visual_impaired:   bool,
	supported:         bool,
}

// Never rank codecs here: an unsupported original must not become a dubbed track.
audio_base_score :: proc(candidate: Audio_Candidate) -> int {
	if candidate.commentary ||
	   candidate.visual_impaired ||
	   contains_fold(candidate.title, "commentary") ||
	   contains_fold(candidate.title, "комментар") ||
	   contains_fold(candidate.title, "audio description") ||
	   contains_fold(candidate.title, "тифло") {return -10_000}
	if candidate.dub ||
	   contains_fold(candidate.title, "dub") ||
	   contains_fold(candidate.title, "дубляж") ||
	   contains_fold(candidate.title, "mvo") ||
	   contains_fold(candidate.title, "dvo") {return -100}
	if candidate.original ||
	   contains_fold(candidate.title, "original") ||
	   contains_fold(candidate.title, "оригинал") {return 1_000}
	if candidate.original_language != "" {
		track_lang := language(candidate.language)
		orig_lang := language(candidate.original_language)
		if (track_lang != .None && track_lang == orig_lang) ||
		   strings.equal_fold(candidate.language, candidate.original_language) {return 900}
	}
	return candidate.default ? 10 : 0
}

// Shared audio ranking across Linux, webOS, and Android:
// explicit original > language preference > default > supported; dubs and commentary stay negative.
audio_score :: proc(order: Priority, candidate: Audio_Candidate) -> int {
	base := audio_base_score(candidate)
	if base < 0 {
		return base * 100 + rank(order, candidate.language) * 10 + int(candidate.supported)
	}
	marked := base >= 900 ? 1 : 0
	return(
		marked * 1_000_000 +
		rank(order, candidate.language) * 10_000 +
		base * 2 +
		int(candidate.supported) \
	)
}

Subtitle_Format :: enum {
	Unknown,
	Bitmap,
	ASS,
	VTT,
	SRT,
}

Subtitle_Candidate :: struct {
	language:   string,
	format:     Subtitle_Format,
	external:   bool,
	default:    bool,
	forced:     bool,
	sdh:        bool,
	commentary: bool,
}

subtitle_format :: proc(tag: string) -> Subtitle_Format {
	clean := tag
	if query := strings.index_byte(clean, '?'); query >= 0 {clean = clean[:query]}
	ext := clean
	if dot := strings.last_index_byte(clean, '.'); dot >= 0 {ext = clean[dot + 1:]}
	for candidate in ([?]string{"subrip", "srt", "application/x-subrip"}) {
		if strings.equal_fold(clean, candidate) || strings.equal_fold(ext, candidate) {return .SRT}
	}
	for candidate in ([?]string{"webvtt", "vtt", "text/vtt"}) {
		if strings.equal_fold(clean, candidate) || strings.equal_fold(ext, candidate) {return .VTT}
	}
	for candidate in ([?]string{"ass", "ssa", "text/x-ssa"}) {
		if strings.equal_fold(clean, candidate) || strings.equal_fold(ext, candidate) {return .ASS}
	}
	for candidate in ([?]string{"hdmv_pgs_subtitle", "pgs", "dvd_subtitle", "vobsub", "dvb_subtitle", "xsub", "sup", "sub", "application/pgs", "application/vobsub", "application/dvbsubs"}) {
		if strings.equal_fold(clean, candidate) ||
		   strings.equal_fold(ext, candidate) {return .Bitmap}
	}
	return .Unknown
}

subtitle_flags :: proc(name: string) -> (forced, sdh, commentary: bool) {
	scan := name
	if query := strings.index_byte(scan, '?'); query >= 0 {scan = scan[:query]}
	if contains_fold(scan, "комментар") {commentary = true}
	is_sep :: proc(ch: u8) -> bool {
		return(
			ch == '.' ||
			ch == '-' ||
			ch == '_' ||
			ch == ' ' ||
			ch == '(' ||
			ch == ')' ||
			ch == '[' ||
			ch == ']' ||
			ch == '/' \
		)
	}
	for len(scan) > 0 {
		for len(scan) > 0 && is_sep(scan[0]) {scan = scan[1:]}
		end := 0
		for end < len(scan) && !is_sep(scan[end]) {end += 1}
		tok := scan[:end]
		scan = scan[end:]
		if strings.equal_fold(tok, "forced") {forced = true}
		if strings.equal_fold(tok, "sdh") || strings.equal_fold(tok, "cc") {sdh = true}
		if strings.equal_fold(tok, "commentary") {commentary = true}
	}
	return
}

// Shared subtitle ranking across Linux, webOS, and Android:
// language > full over forced > text over bitmap > external > SRT > VTT > ASS > non-SDH > default.
subtitle_score :: proc(order: Priority, candidate: Subtitle_Candidate) -> int {
	if candidate.commentary {return 0}
	lang_rank := rank(order, candidate.language)
	if lang_rank == 0 {return 0}
	score := lang_rank * 10_000
	if candidate.forced {score -= 2_000}
	if candidate.external {score += 500}
	switch candidate.format {
	case .SRT:
		score += 300
	case .VTT:
		score += 250
	case .ASS:
		score += 200
	case .Unknown:
	case .Bitmap:
		score -= 1_000
	}
	if candidate.default {score += 5}
	if candidate.sdh {score -= 10}
	return score
}

set_language :: proc(order: ^Priority, row: int, lang: Language) {
	if lang != .None {
		for value, i in order^ {if i != row && value == lang {order[i] = order[row]; break}}
	}
	order[row] = lang
}

valid :: proc(config: Config) -> bool {
	if config.library_tab != .Movies && config.library_tab != .Series {return false}
	if config.sort < .Alphabetic || config.sort > .Last_Played {return false}
	for order in ([]Priority{config.audio, config.subtitles}) {
		seen: [Language]bool
		for lang in order {
			if int(lang) < 0 || int(lang) >= len(LANGUAGES) {return false}
			if lang == .None {continue}
			if seen[lang] {return false}
			seen[lang] = true
		}
	}
	return true
}

load :: proc(path: string) -> (Config, bool) {
	data, err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	if err != nil {return DEFAULT, err == .Not_Exist}
	config := DEFAULT
	if json.unmarshal(data, &config, .JSON) != nil || !valid(config) {return DEFAULT, false}
	return config, true
}

save :: proc(path: string, config: Config) -> bool {
	if !valid(config) {return false}
	data, err := json.marshal(config, {use_enum_names = true})
	defer delete(data)
	return err == nil && storage.write_atomic(path, data)
}
