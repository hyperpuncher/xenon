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
	path := fmt.aprintf("%s/settings.json", root)
	defer delete(path)
	config, ok := load(path)
	testing.expect(t, ok && config == DEFAULT)
	// Existing language-only files must keep their choices and use view defaults.
	assert(os.write_entire_file(path, `{"audio":["kor","jpn","eng","None","None","None"]}`) == nil)
	config, ok = load(path)
	testing.expect(t, ok && config.audio[0] == .kor)
	testing.expect(t, config.library_tab == .Movies && config.sort == .Alphabetic)
	config.library_tab, config.sort = .Series, .Last_Played
	set_language(&config.audio, 0, .kor)
	set_language(&config.subtitles, 0, .rus)
	assert(save(path, config))
	loaded, loaded_ok := load(path)
	testing.expect(t, loaded_ok && loaded == config)
	bytes, read_error := os.read_entire_file(path, context.allocator)
	assert(read_error == nil)
	defer delete(bytes)
	testing.expect(
		t,
		strings.contains(string(bytes), "\"kor\""),
		"settings must store stable language codes",
	)
	staging := fmt.aprintf("%s.new", path)
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	blocker := fmt.aprintf("%s/blocker", staging)
	defer delete(blocker)
	assert(os.write_entire_file(blocker, "keep") == nil)
	testing.expect(t, !save(path, DEFAULT))
	preserved, preserved_ok := load(path)
	testing.expect(t, preserved_ok && preserved == config)
}

@(test)
invalid_settings_do_not_create_invalid_language_indices :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-settings-bad-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	path := fmt.aprintf("%s/settings.json", root)
	defer delete(path)
	for data in ([]string{"{", `{"audio":[999,0,0,0,0,0]}`, `{"audio":["eng","eng","None","None","None","None"]}`, `{"library_tab":99}`, `{"sort":99}`}) {
		assert(os.write_entire_file(path, data) == nil)
		config, ok := load(path)
		testing.expect(t, !ok && config == DEFAULT, data)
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

	forced, sdh := subtitle_flags("Movie.2024.eng.SDH.forced.srt")
	testing.expect(t, forced && sdh)
}
