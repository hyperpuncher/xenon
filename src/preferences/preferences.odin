package preferences

import "../storage"
import "core:encoding/json"
import "core:os"
import "core:strings"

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
