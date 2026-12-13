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
	export_url, media_root: string,
	audio, subtitles:       Priority,
}

View_State :: struct {
	library_tab: Library_Tab,
	sort:        Sort,
}

DEFAULT_STATE :: View_State {
	library_tab = .Movies,
	sort        = .Alphabetic,
}

destroy :: proc(config: ^Config) {
	delete(config.export_url)
	delete(config.media_root)
	config.export_url = ""
	config.media_root = ""
}

set_nfs :: proc(config: ^Config, export_url, media_root: string) {
	url := strings.clone(export_url)
	root := strings.clone(media_root)
	delete(config.export_url)
	delete(config.media_root)
	config.export_url = url
	config.media_root = root
}

has_nfs :: proc(config: Config) -> bool {
	return(
		strings.has_prefix(config.export_url, "nfs://") &&
		len(config.export_url) > len("nfs://") &&
		strings.has_prefix(config.media_root, "/") \
	)
}

// Accept "host/export" or "nfs://host/export", defaulting empty media_root to "/".
normalize_nfs :: proc(
	raw_url, raw_root: string,
	allocator := context.allocator,
) -> (
	export_url, media_root: string,
	ok: bool,
) {
	u := strings.trim_space(raw_url)
	if len(u) >= len("nfs://") && strings.equal_fold(u[:len("nfs://")], "nfs://") {
		u = strings.trim_space(u[len("nfs://"):])
	}
	u = strings.trim_left(u, "/")
	slash := strings.index_byte(u, '/')
	if slash <= 0 ||
	   slash >= len(u) - 1 ||
	   strings.index_any(u, " \t\r\n") >= 0 {return "", "", false}
	r := strings.trim_space(raw_root)
	if r == "" {
		r = "/"
	} else if r[0] != '/' {
		media_root = strings.concatenate({"/", r}, allocator)
	}
	if media_root == "" {media_root = strings.clone(r, allocator)}
	export_url = strings.concatenate({"nfs://", u}, allocator)
	return export_url, media_root, true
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

// Zero-allocation UTF-8 case-insensitive match for lowercase needles.
contains_fold :: proc(haystack, needle: string, whole_word := false) -> bool {
	if needle == "" {return true}
	if len(haystack) < len(needle) {return false}
	is_word :: proc(r: rune) -> bool {return unicode.is_letter(r) || unicode.is_digit(r)}
	prev_word := false
	for start := 0; start < len(haystack); {
		if !whole_word || !prev_word {
			hi, ni := start, 0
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
			if matched {
				if !whole_word || hi >= len(haystack) {return true}
				next_r, _ := utf8.decode_rune_in_string(haystack[hi:])
				if !is_word(next_r) {return true}
			}
		}
		r, step := utf8.decode_rune_in_string(haystack[start:])
		if whole_word {prev_word = is_word(r)}
		start += max(step, 1)
	}
	return false
}

title_is_original :: proc(title: string) -> bool {
	return(
		contains_fold(title, "original") ||
		contains_fold(title, "orig", whole_word = true) ||
		contains_fold(title, "оригинал") ||
		contains_fold(title, "ориг", whole_word = true) \
	)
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
	   contains_fold(candidate.title, "дубл") ||
	   contains_fold(candidate.title, "дуб", whole_word = true) ||
	   contains_fold(candidate.title, "mvo") ||
	   contains_fold(candidate.title, "dvo") {return -100}
	if candidate.original || title_is_original(candidate.title) {return 1_000}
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

valid_state :: proc(state: View_State) -> bool {
	return(
		(state.library_tab == .Movies || state.library_tab == .Series) &&
		state.sort >= .Alphabetic &&
		state.sort <= .Last_Played \
	)
}

@(private = "file")
load_json :: proc($T: typeid, path: string, fallback: T) -> (value: T, ok, existed: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	if err != nil {return fallback, err == .Not_Exist, false}
	value = fallback
	if uerr := json.unmarshal(data, &value, .JSON); uerr != nil {
		if e, is_unsupported := uerr.(json.Unsupported_Type_Error); is_unsupported {
			delete(e.field)
		}
		return value, false, true
	}
	return value, true, true
}

@(private = "file")
save_json :: proc(path: string, value: $T) -> bool {
	data, err := json.marshal(value, {use_enum_names = true})
	defer delete(data)
	return err == nil && storage.write_atomic(path, data)
}

load_state :: proc(path: string) -> (View_State, bool) {
	state, ok, existed := load_json(View_State, path, DEFAULT_STATE)
	if !ok || (existed && !valid_state(state)) {return DEFAULT_STATE, false}
	return state, true
}

save_state :: proc(path: string, state: View_State) -> bool {
	return valid_state(state) && save_json(path, state)
}

valid :: proc(config: Config) -> bool {
	if config.export_url != "" &&
	   (!strings.has_prefix(config.export_url, "nfs://") ||
			   len(config.export_url) <= len("nfs://")) {return false}
	if config.media_root != "" && !strings.has_prefix(config.media_root, "/") {return false}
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
	config, ok, existed := load_json(Config, path, DEFAULT)
	if !ok {
		destroy(&config)
		return DEFAULT, false
	}
	if existed && config.export_url != "" && config.media_root == "" {
		config.media_root = strings.clone("/")
	}
	if existed && !valid(config) {
		destroy(&config)
		return DEFAULT, false
	}
	return config, true
}

save :: proc(path: string, config: Config) -> bool {
	return valid(config) && save_json(path, config)
}
