#+test
package playback

import pref "../preferences"
import "core:strings"
import "core:testing"

@(test)
language_priorities_and_explicit_original_markers_choose_real_streams :: proc(t: ^testing.T) {
	for name in ([]string{"language-order.mkv", "language-original.mkv"}) {
		path := fixture(name)
		defer delete(path)
		for wanted, index in ([]pref.Language{.eng, .jpn, .kor}) {
			config := pref.DEFAULT
			config.audio = {}
			config.audio[0] = wanted
			r := reader_create(path)
			defer reader_close(r)
			if !testing.expect_value(t, reader_open(r, -1, 0, config), 0) {continue}
			expected := i32(index + 1)
			if name == "language-original.mkv" {expected = 2}
			testing.expect_value(t, r.info.audio_stream, expected)
			testing.expect_value(t, len(r.info.audio_tracks), 4)
			testing.expect(
				t,
				!r.info.audio_tracks[3].original,
				"commentary must not be marked original",
			)
		}
	}
	path := fixture("language-original.mkv")
	defer delete(path)
	r := reader_create(path)
	defer reader_close(r)
	if testing.expect_value(t, reader_open(r, 1, 1), 0) {
		testing.expect_value(t, r.info.audio_stream, 1)
	}
}

@(test)
unnamed_audio_is_not_evidence_of_original_language :: proc(t: ^testing.T) {
	testing.expect_value(
		t,
		audio_score(0, "", "jpn", ""),
		audio_score(0, "English main", "eng", ""),
	)
	testing.expect(t, audio_score(DISPOSITION_ORIGINAL, "Original Commentary", "eng", "") < 0)
}

@(test)
original_audio_overrides_a_default_dub_without_english_bias :: proc(t: ^testing.T) {
	for name, i in ([3]string{"original.mkv", "unnamed-original.mkv", "japanese-original.mkv"}) {
		path := fixture(name)
		reader := reader_create(path)
		delete(path)
		if testing.expect_value(t, reader_open(reader, -1, 0), 0) {
			testing.expect_value(t, reader.info.audio_stream, i32(2))
			language := strings.trim_right(string(reader.info.audio_language[:]), "\x00")
			testing.expect_value(t, language, i == 2 ? "jpn" : "eng")
		}
		reader_close(reader)
	}
}

@(test)
unsupported_original_is_not_replaced_with_a_supported_dub :: proc(t: ^testing.T) {
	path := fixture("unsupported-original.mkv")
	defer delete(path)
	reader := reader_create(path)
	defer reader_close(reader)
	testing.expect_value(t, reader_open(reader, -1, 0), UNSUPPORTED_AUDIO)
	testing.expect_value(t, reader.info.audio_stream, i32(2))
}

@(test)
commentary_and_dubs_are_not_original_audio :: proc(t: ^testing.T) {
	testing.expect(
		t,
		audio_score(DISPOSITION_COMMENT | DISPOSITION_DEFAULT, "Commentary", "eng", "") < 0,
	)
	testing.expect(t, audio_score(DISPOSITION_DUB | DISPOSITION_DEFAULT, "", "eng", "") < 0)
	testing.expect(t, audio_score(DISPOSITION_DUB, "Original", "eng", "") < 0)
	testing.expect(
		t,
		audio_score(0, "", "jpn", "") > audio_score(DISPOSITION_DEFAULT, "Dub", "eng", ""),
	)
	testing.expect(
		t,
		audio_score(0, "", "fra", "fra") > audio_score(DISPOSITION_DEFAULT, "", "eng", "fra"),
	)
}
