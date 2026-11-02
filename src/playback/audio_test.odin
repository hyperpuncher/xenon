#+test
package playback

import "core:strings"
import "core:testing"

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
