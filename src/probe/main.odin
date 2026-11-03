package main

import p "../playback"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

main :: proc() {
	if len(os.args) <
	   2 {fmt.eprintln("usage: probe <file-or-nfs-url> [position] [audio-stream]"); os.exit(2)}
	position: f64
	audio: i32 = -1
	if len(os.args) > 2 {position, _ = strconv.parse_f64(os.args[2])}
	if len(os.args) > 3 {n, _ := strconv.parse_int(os.args[3]); audio = i32(n)}
	source := strings.clone_to_cstring(os.args[1])
	defer delete(source)
	r := p.reader_create(source)
	if r == nil {os.exit(1)}
	defer p.reader_close(r)
	result := p.reader_open(r, audio, position)
	if result < 0 {fmt.eprintln(p.reader_error(result), result); p.reader_close(r); os.exit(1)}
	info: p.Info
	p.reader_info(r, &info)
	counts: [3]int
	first: [3]f64 = {-1, -1, -1}
	framed := true
	for _ in 0 ..< 1000 {
		packet := p.reader_next(r, &result)
		if packet == nil {break}
		data: p.Packet_Info
		p.packet_info(packet, &data)
		if first[data.track] < 0 {first[data.track] = data.pts}
		if counts[data.track] == 0 {
			if data.track == 0 && (info.video_codec == 1 || info.video_codec == 2) {
				framed =
					framed &&
					data.size >= 4 &&
					data.data[0] == 0 &&
					data.data[1] == 0 &&
					(data.data[2] == 1 || (data.data[2] == 0 && data.data[3] == 1))
			}
			if data.track == 1 &&
			   info.audio_codec ==
				   1 {framed = framed && data.size >= 7 && data.data[0] == 255 && data.data[1] & 0xf0 == 0xf0}
		}
		counts[data.track] += 1
		p.packet_free(packet)
	}
	fmt.printf(
		`{{"video":"%s","audio":"%s","audio_stream":%d,"audio_language":"%s","width":%d,"height":%d,"transfer":%d,"duration":%.3f,"video_packets":%d,"audio_packets":%d,"video_first":%.3f,"audio_first":%.3f,"framed":%v,"result":%d}}` +
		"\n",
		p.video_name(info.video_codec),
		p.audio_name(info.audio_codec),
		info.audio_stream,
		strings.trim_right(string(info.audio_language[:]), "\x00"),
		info.width,
		info.height,
		info.transfer,
		info.duration,
		counts[0],
		counts[1],
		first[0],
		first[1],
		framed,
		result,
	)
}
