#+test
package playback

import "core:fmt"
import "core:math"
import "core:strings"
import "core:testing"

FIXTURES :: #config(MEDIA_FIXTURES, "")

fixture :: proc(name: string) -> cstring {return strings.clone_to_cstring(
		fmt.tprintf("%s/%s", FIXTURES, name),
	)}

check_reader :: proc(t: ^testing.T, name: string, video, audio: i32) {
	path := fixture(name)
	defer delete(path)
	reader := reader_create(path)
	defer reader_close(reader)
	if !testing.expect_value(t, reader_open(reader, -1, 0), 0) {return}
	info: Info
	reader_info(reader, &info)
	testing.expect_value(t, info.video_codec, video)
	testing.expect_value(t, info.audio_codec, audio)
	testing.expect_value(t, info.width, 192)
	testing.expect_value(t, info.height, 108)
	testing.expect_value(t, info.sample_rate, 48000)
	testing.expect_value(t, info.channels, 1)
	testing.expect_value(t, f64(info.fps_num) / f64(info.fps_den), f64(24))
	testing.expect(t, info.duration >= 2.9)
	counts: [2]int
	for {
		result: i32
		packet := reader_next(reader, &result)
		if result == EOF {break}
		if !testing.expect_value(t, result, 0) {return}
		if !testing.expect(t, packet != nil) {return}
		track := packet.info.track
		counts[track] += 1
		data := packet.info.data
		size := packet.info.size
		testing.expect(t, size > 4 && !math.is_nan(packet.info.pts))
		if track == 0 && counts[0] == 1 {
			testing.expect(
				t,
				data[0] == 0 && data[1] == 0 && (data[2] == 1 || (data[2] == 0 && data[3] == 1)),
				"video must use Annex B framing",
			)
		}
		if track == 1 && audio == 1 {
			testing.expect(
				t,
				data[0] == 0xff && data[1] & 0xf6 == 0xf0,
				"AAC must use ADTS framing",
			)
			testing.expect_value(
				t,
				((int(data[3]) & 3) << 11) | (int(data[4]) << 3) | (int(data[5]) >> 5),
				int(size),
			)
		}
		packet_free(packet)
	}
	testing.expect(t, counts[0] >= 70 && counts[1] > 0, "both streams must drain")
	seek_reader := reader_create(path)
	defer reader_close(seek_reader)
	if !testing.expect_value(t, reader_open(seek_reader, -1, 2), 0) {return}
	after: [2]bool
	for !(after[0] && after[1]) {
		result: i32
		packet := reader_next(seek_reader, &result)
		if !testing.expect_value(t, result, 0) {return}
		if packet.info.pts >= 2 {after[packet.info.track] = true}
		packet_free(packet)
	}
	reader_cancel(seek_reader)
	result: i32
	testing.expect(t, reader_next(seek_reader, &result) == nil)
	testing.expect_value(t, result, ERROR_EXIT)
}

@(test)
avc_aac_packets_and_seek :: proc(t: ^testing.T) {check_reader(t, "avc-aac.mp4", 1, 1)}

@(test)
hevc_ac3_packets_and_seek :: proc(t: ^testing.T) {check_reader(t, "hevc-ac3.mkv", 2, 2)}

@(test)
unsupported_sources_are_not_silently_changed :: proc(t: ^testing.T) {
	expected := [2]i32{HIGH10, UNSUPPORTED_AUDIO}
	for name, index in ([2]string{"high10.mkv", "flac.mkv"}) {
		path := fixture(name)
		defer delete(path)
		reader := reader_create(path)
		testing.expect_value(t, reader_open(reader, -1, 0), expected[index])
		reader_close(reader)
	}
	reader := reader_create("https://invalid.example/media.mkv")
	defer reader_close(reader)
	testing.expect_value(t, reader_open(reader, -1, 0), ERROR_ARGUMENT)
}
