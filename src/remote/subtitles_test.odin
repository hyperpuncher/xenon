package remote

import "core:testing"

@(test)
subtitle_stem_matching_handles_movies_and_episodes :: proc(t: ^testing.T) {
	testing.expect(t, stem_matches("Mr.Robot.S01E01.en.srt", "Mr.Robot.S01E01"))
	testing.expect(t, stem_matches("Mr.Robot.S01E01.srt", "Mr.Robot.S01E01"))
	testing.expect(t, stem_matches("mr.robot.s01e01.rus.sdh.srt", "Mr.Robot.S01E01"))
	testing.expect(t, !stem_matches("Mr.Robot.S01E02.en.srt", "Mr.Robot.S01E01"))
	testing.expect(t, !stem_matches("Mr.Robot.S01E010.en.srt", "Mr.Robot.S01E01"))
}

@(test)
subtitle_lang_and_title_parsing :: proc(t: ^testing.T) {
	lang, title := guess_sub_lang_and_title("Rocky.1976.en.srt", "Rocky.1976")
	defer {delete(lang); delete(title)}
	testing.expect_value(t, lang, "eng")
	testing.expect_value(t, title, "en (SRT)")

	lang2, title2 := guess_sub_lang_and_title("2_English.srt", "Rocky.1976.2160p")
	defer {delete(lang2); delete(title2)}
	testing.expect_value(t, lang2, "eng")
	testing.expect_value(t, title2, "2_English (SRT)")

	lang3, title3 := guess_sub_lang_and_title("Mr.Robot.S01E01.ru.forced.srt", "Mr.Robot.S01E01")
	defer {delete(lang3); delete(title3)}
	testing.expect_value(t, lang3, "rus")
	testing.expect_value(t, title3, "ru.forced (SRT)")

	lang4, title4 := guess_sub_lang_and_title("Movie.hi.eng.srt", "Movie")
	defer {delete(lang4); delete(title4)}
	testing.expect_value(t, lang4, "eng")

	lang5, title5 := guess_sub_lang_and_title("Movie.Korean.srt", "Movie")
	defer {delete(lang5); delete(title5)}
	testing.expect_value(t, lang5, "kor")
}
