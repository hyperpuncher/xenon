#+test
package preferences

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
priorities_normalize_tags_and_swap_without_duplicates :: proc(t: ^testing.T) {
	order := DEFAULT.audio
	testing.expect(t, rank(order, "en-US") > rank(order, "jpn"))
	testing.expect_value(t, language("ja"), Language.jpn)
	testing.expect_value(t, language("GER"), Language.deu)
	testing.expect_value(t, language("fre"), Language.fra)
	testing.expect_value(t, language("English"), Language.eng)
	testing.expect_value(t, language("korean"), Language.kor)
	testing.expect_value(t, language("None"), Language.None)
	testing.expect_value(t, rank(order, "und"), 0)
	expanded := codes({.fra, .eng, .None, .None, .None, .None})
	defer delete(expanded)
	testing.expect_value(
		t,
		strings.join(expanded, ",", context.temp_allocator),
		"fra,fr,fre,eng,en",
	)
	set_language(&order, 0, .jpn)
	testing.expect_value(t, order[0], Language.jpn)
	testing.expect_value(t, order[1], Language.eng)
	set_language(&order, 0, .None)
	testing.expect_value(t, rank(order, "jpn"), 0)
	testing.expect(t, valid({audio = order, subtitles = DEFAULT.subtitles}))
}

@(test)
settings_round_trip_and_failed_replacement_preserve_the_previous_file :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-settings-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/config.json", root)
	defer delete(path)
	config, ok := load(path)
	defer destroy(&config)
	testing.expect(t, ok && config == DEFAULT)
	// Existing language-only files must keep their choices and use view defaults.
	assert(os.write_entire_file(path, `{"audio":["kor","jpn","eng","None","None","None"]}`) == nil)
	destroy(&config)
	config, ok = load(path)
	testing.expect(t, ok && config.audio[0] == .kor)
	set_language(&config.audio, 0, .kor)
	set_language(&config.subtitles, 0, .rus)
	set_nfs(&config, "nfs://192.0.2.1/data", "/media")
	assert(save(path, config))
	loaded, loaded_ok := load(path)
	defer destroy(&loaded)
	testing.expect(t, loaded_ok && loaded == config && has_nfs(loaded))
	bytes, read_error := os.read_entire_file(path, context.allocator)
	assert(read_error == nil)
	defer delete(bytes)
	testing.expect(
		t,
		strings.contains(string(bytes), "\"kor\"") &&
		strings.contains(string(bytes), "nfs://192.0.2.1/data"),
		"config must store stable language codes and NFS settings",
	)
	staging := fmt.aprintf("%s.new", path)
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	blocker := fmt.aprintf("%s/blocker", staging)
	defer delete(blocker)
	assert(os.write_entire_file(blocker, "keep") == nil)
	testing.expect(t, !save(path, DEFAULT))
	preserved, preserved_ok := load(path)
	defer destroy(&preserved)
	testing.expect(t, preserved_ok && preserved == config)

	norm_url, norm_root, norm_ok := normalize_nfs("  nfs://192.0.2.1/data ", "")
	defer {delete(norm_url); delete(norm_root)}
	testing.expect(t, norm_ok && norm_url == "nfs://192.0.2.1/data" && norm_root == "/")
	norm_url2, norm_root2, norm_ok2 := normalize_nfs("192.0.2.1/data", "movies")
	defer {delete(norm_url2); delete(norm_root2)}
	testing.expect(t, norm_ok2 && norm_url2 == "nfs://192.0.2.1/data" && norm_root2 == "/movies")
	_, _, bad_ok := normalize_nfs("192.0.2.1", "/")
	testing.expect(t, !bad_ok)

	state_path := fmt.aprintf("%s/state.json", root)
	defer delete(state_path)
	st, st_ok := load_state(state_path)
	testing.expect(t, st_ok && st == DEFAULT_STATE)
	st.library_tab, st.sort = .Series, .Last_Played
	assert(save_state(state_path, st))
	st_loaded, st_loaded_ok := load_state(state_path)
	testing.expect(t, st_loaded_ok && st_loaded == st)
}

@(test)
invalid_settings_do_not_create_invalid_language_indices :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-settings-bad-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/config.json", root)
	defer delete(path)
	for data in ([]string{"{", `{"audio":[999,0,0,0,0,0]}`, `{"audio":["eng","eng","None","None","None","None"]}`, `{"export_url":"http://bad"}`, `{"media_root":"relative"}`}) {
		assert(os.write_entire_file(path, data) == nil)
		config, ok := load(path)
		defer destroy(&config)
		testing.expect(t, !ok && config == DEFAULT, data)
	}
	for data in ([]string{"{", `{"library_tab":99}`, `{"sort":99}`}) {
		assert(os.write_entire_file(path, data) == nil)
		st, ok := load_state(path)
		testing.expect(t, !ok && st == DEFAULT_STATE, data)
	}
}

@(test)
subtitle_ranking_prioritizes_external_srt_and_demotes_bitmap_and_forced :: proc(t: ^testing.T) {
	order := DEFAULT.subtitles // .eng, .rus
	ext_srt := subtitle_score(order, {language = "eng", format = .SRT, external = true})
	ext_ass := subtitle_score(order, {language = "eng", format = .ASS, external = true})
	emb_srt := subtitle_score(order, {language = "eng", format = .SRT})
	emb_ass := subtitle_score(order, {language = "eng", format = .ASS})
	emb_vtt := subtitle_score(order, {language = "eng", format = .VTT})
	ext_pgs := subtitle_score(order, {language = "eng", format = .Bitmap, external = true})
	emb_pgs := subtitle_score(order, {language = "eng", format = .Bitmap})
	forced_srt := subtitle_score(
		order,
		{language = "eng", format = .SRT, external = true, forced = true},
	)
	sdh_srt := subtitle_score(order, {language = "eng", format = .SRT, sdh = true})
	second_lang := subtitle_score(order, {language = "rus", format = .SRT, external = true})
	unwanted := subtitle_score(order, {language = "fra", format = .SRT, external = true})

	testing.expect(t, ext_srt > ext_ass)
	testing.expect(t, ext_ass > emb_srt)
	testing.expect(t, emb_srt > sdh_srt)
	testing.expect(t, sdh_srt > emb_vtt)
	testing.expect(t, emb_vtt > emb_ass)
	testing.expect(t, emb_ass > ext_pgs)
	testing.expect(t, ext_pgs > emb_pgs)
	testing.expect(t, emb_pgs > forced_srt)
	testing.expect(t, forced_srt > second_lang)
	testing.expect_value(t, unwanted, 0)

	testing.expect_value(t, subtitle_format("subrip"), Subtitle_Format.SRT)
	testing.expect_value(t, subtitle_format("hdmv_pgs_subtitle"), Subtitle_Format.Bitmap)
	testing.expect_value(t, subtitle_format("dvd_subtitle"), Subtitle_Format.Bitmap)
	testing.expect_value(t, subtitle_format("nfs://host/a.ass?version=4.2"), Subtitle_Format.ASS)
	testing.expect_value(
		t,
		subtitle_format("nfs://host/a.sup?version=4.2"),
		Subtitle_Format.Bitmap,
	)

	forced, sdh, commentary := subtitle_flags("Movie.2024.eng.SDH.forced.srt")
	testing.expect(t, forced && sdh && !commentary)
	_, _, eng_comm := subtitle_flags("Commentary by Director Sam Mendes")
	_, _, rus_comm := subtitle_flags("Комментарии режиссёра")
	testing.expect(t, eng_comm && rus_comm)
	testing.expect_value(
		t,
		subtitle_score(order, {language = "eng", format = .SRT, commentary = true}),
		0,
	)
}

@(test)
audio_ranking_prioritizes_original_and_demotes_dubs_and_commentary :: proc(t: ^testing.T) {
	order := DEFAULT.audio // .eng, .jpn, .kor
	orig_jpn := audio_score(order, {language = "jpn", original = true, supported = true})
	orig_title_ru := audio_score(
		order,
		{language = "ita", title = "Оригинал", supported = true},
	)
	orig_meta := audio_score(order, {language = "fra", original_language = "fr", supported = true})
	eng_default := audio_score(order, {language = "eng", default = true, supported = true})
	eng_plain := audio_score(order, {language = "eng", supported = true})
	eng_unsup := audio_score(order, {language = "eng", supported = false})
	rus_dub := audio_score(
		order,
		{language = "rus", title = "RUS (Дубляж)", default = true, supported = true},
	)
	eng_dub := audio_score(
		order,
		{language = "eng", title = "Dub, Blu-Ray", default = true, supported = true},
	)
	eng_comm := audio_score(
		order,
		{language = "eng", title = "Commentary by Director", original = true, supported = true},
	)

	testing.expect(t, orig_jpn > orig_title_ru)
	testing.expect(t, orig_title_ru > orig_meta)
	testing.expect(t, orig_meta > eng_default)
	testing.expect(t, eng_default > eng_plain)
	testing.expect(t, eng_plain > eng_unsup)
	testing.expect(t, eng_unsup >= 0)
	testing.expect(t, eng_dub < 0 && rus_dub < 0 && eng_comm < 0)
	testing.expect(t, eng_dub > rus_dub)
	testing.expect(t, rus_dub > eng_comm)
	testing.expect_value(
		t,
		audio_base_score({language = "jpn"}),
		audio_base_score({language = "eng", title = "English main"}),
	)
	testing.expect(t, audio_base_score({language = "eng", dub = true, original = true}) < 0)
	// Abbreviated markers match at word boundaries without catching unrelated names.
	testing.expect_value(
		t,
		audio_score(order, {language = "ita", title = "ориг", supported = true}),
		orig_title_ru,
	)
	testing.expect_value(
		t,
		audio_score(order, {language = "ita", title = "orig.", supported = true}),
		orig_title_ru,
	)
	testing.expect(
		t,
		audio_score(
			order,
			{language = "rus", title = "дуб", default = true, supported = true},
		) <
		0,
	)
	testing.expect(
		t,
		audio_score(
			order,
			{language = "rus", title = "AC3 5.1 - Дублированный", supported = true},
		) <
		0,
	)
	testing.expect_value(t, audio_base_score({language = "rus", title = "Дубов"}), 0)
	testing.expect_value(t, audio_base_score({language = "eng", title = "Origin"}), 0)
}

@(test)
track_labels_format_codecs_channels_and_strip_redundant_language :: proc(t: ^testing.T) {
	check :: proc(t: ^testing.T, label, badge, want_label, want_badge: string) {
		defer {delete(label); delete(badge)}
		testing.expect_value(t, label, want_label)
		testing.expect_value(t, badge, want_badge)
	}
	l, b := audio_label(
		{
			language = "rus",
			codec = "ac3",
			channels = 6,
			title = "RUS (Дубляж)",
			supported = true,
		},
	)
	check(t, l, b, "Russian • Дубляж", "AC3 5.1")

	l, b = audio_label(
		{
			language = "",
			codec = "ac3",
			channels = 2,
			title = "RUS (Мудров)",
			supported = true,
		},
	)
	check(t, l, b, "RUS (Мудров)", "AC3 2.0")

	l, b = audio_label(
		{language = "", codec = "ac3", channels = 6, track_num = 1, supported = true},
	)
	check(t, l, b, "Track 1", "AC3 5.1")

	l, b = audio_label(
		{language = "en", codec = "audio/eac3", channels = 6, original = true, supported = true},
	)
	check(t, l, b, "English • Original", "EAC3 5.1")

	l, b = audio_label(
		{
			language = "ita",
			codec = "dts",
			channels = 6,
			title = "ориг",
			original = true,
			supported = true,
		},
	)
	check(t, l, b, "Italian • ориг", "DTS 5.1")

	l, b = audio_label({language = "eng", codec = "truehd", channels = 8, supported = false})
	check(t, l, b, "English • Not supported", "TrueHD 7.1")

	l, b = audio_label(
		{
			language = "rus",
			codec = "ac3",
			channels = 2,
			title = "AC3 192 Kbps 2 ch - [Антон Карповский]",
			supported = true,
		},
	)
	check(t, l, b, "Russian • Антон Карповский", "AC3 2.0")

	l, b = audio_label(
		{
			language = "eng",
			codec = "dts",
			channels = 6,
			title = "DTS-HD Master Audio / English / 4306 kbps / 5.1 / 48 kHz / 24-bit",
			supported = true,
		},
	)
	check(t, l, b, "English", "DTS-HD MA 5.1")

	l, b = audio_label(
		{
			language = "eng",
			codec = "truehd",
			channels = 8,
			title = "TrueHD Atmos 7.1",
			supported = true,
		},
	)
	check(t, l, b, "English", "TrueHD Atmos 7.1")

	l, b = audio_label(
		{
			language = "eng",
			codec = "flac",
			channels = 2,
			title = "English Commentary 2.0 FLAC",
			supported = true,
		},
	)
	check(t, l, b, "English • Commentary", "FLAC 2.0")

	l, b = subtitle_label(
		{language = "eng", codec = "hdmv_pgs_subtitle", title = "English (SDH)", supported = true},
	)
	check(t, l, b, "English • SDH", "PGS")

	l, b = subtitle_label(
		{language = "fre", codec = "hdmv_pgs_subtitle", title = "French", supported = true},
	)
	check(t, l, b, "French", "PGS")

	l, b = subtitle_label(
		{language = "eng", codec = "subrip", title = "subtitle eng", supported = true},
	)
	check(t, l, b, "English", "SRT")

	l, b = subtitle_label(
		{
			language = "en",
			codec = "application/x-subrip",
			title = "en (SRT)",
			external = true,
			supported = true,
		},
	)
	check(t, l, b, "English • External", "SRT")

	l, b = subtitle_label(
		{
			language = "rus",
			codec = "nfs://host/a.srt?version=4.2",
			title = "ru.forced (SRT)",
			external = true,
			supported = true,
		},
	)
	check(t, l, b, "Russian • forced • External", "SRT")

	l, b = subtitle_label(
		{
			language = "",
			codec = "nfs://host/a.srt",
			title = "(SRT)",
			track_num = 1,
			external = true,
			supported = true,
		},
	)
	check(t, l, b, "Track 1 • External", "SRT")

	l, b = subtitle_label(
		{language = "es-419", codec = "subrip", title = "Latin American", supported = true},
	)
	check(t, l, b, "Spanish • Latin American", "SRT")
}
