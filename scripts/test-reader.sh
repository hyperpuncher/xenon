#!/usr/bin/env bash
set -euo pipefail

mkdir -p build
fixtures=build/test-fixtures
key=$(sha256sum "$0")
if [[ ! -f "$fixtures/.key" || $(<"$fixtures/.key") != "$key" ]]; then
	tmp=$(mktemp -d build/test-fixtures.XXXXXX)
	trap 'rm -rf "$tmp"' EXIT
	ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
		-t 3 -c:v libx264 -threads 1 -preset ultrafast -c:a aac "$tmp/avc-aac.mp4"
	ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
		-t 3 -c:v libx265 -threads 1 -x265-params log-level=error:pools=none:frame-threads=1 -c:a ac3 "$tmp/hevc-ac3.mkv"
	ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
		-t 1 -c:v libx264 -threads 1 -pix_fmt yuv420p10le -profile:v high10 -c:a aac "$tmp/high10.mkv"
	ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
		-t 1 -c:v libx264 -threads 1 -c:a flac "$tmp/flac.mkv"
	ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24:duration=3 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=1 \
		-c:v libx264 -threads 1 -preset ultrafast -g 24 -c:a aac "$tmp/short-audio.mp4"
	ffmpeg -v error -stream_loop -1 -i "$tmp/avc-aac.mp4" -t 30 -c copy "$tmp/long.mp4"
	ffmpeg -v error -i "$tmp/avc-aac.mp4" -map 0:v -map 0:a -map 0:a -c copy \
		-metadata:s:a:0 language=rus -metadata:s:a:0 title=Dub -disposition:a:0 default \
		-metadata:s:a:1 language=eng -metadata:s:a:1 title=Original -disposition:a:1 original "$tmp/original.mkv"
	ffmpeg -v error -i "$tmp/original.mkv" -map 0 -c copy \
		-metadata:s:a:1 title= -disposition:a:1 0 "$tmp/unnamed-original.mkv"
	ffmpeg -v error -i "$tmp/original.mkv" -map 0 -c copy \
		-metadata:s:a:0 language=eng -metadata:s:a:1 language=jpn "$tmp/japanese-original.mkv"
	ffmpeg -v error -i "$tmp/original.mkv" -map 0 -c:v copy -c:a:0 copy -c:a:1 flac \
		-metadata:s:a:0 title=Dub -metadata:s:a:1 title=Original -disposition:a:1 original "$tmp/unsupported-original.mkv"
	ffmpeg -v error -i "$tmp/avc-aac.mp4" -map 0:v -map 0:a -map 0:a -map 0:a -map 0:a -c copy \
		-metadata:s:a:0 language=eng -metadata:s:a:0 title="English main" -disposition:a:0 0 \
		-metadata:s:a:1 language=jpn -disposition:a:1 0 \
		-metadata:s:a:2 language=kor -disposition:a:2 0 \
		-metadata:s:a:3 language=eng -metadata:s:a:3 title="Original Commentary" -disposition:a:3 original "$tmp/language-order.mkv"
	ffmpeg -v error -i "$tmp/language-order.mkv" -map 0 -c copy \
		-disposition:a:1 original "$tmp/language-original.mkv"
	printf '1\n00:00:00,500 --> 00:00:02,500\n<i>Hello</i> [door closes]\nsecond line\n\n2\n00:00:01,000 --> 00:00:25,000\nA long caption\n' >"$tmp/captions.srt"
	printf '[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,30,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,20,20,20,1\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.75,0:00:04.00,Default,,0,0,0,,{\\an8}A sign\n' >"$tmp/styled.ass"
	ffmpeg -v error -i "$tmp/long.mp4" -i "$tmp/captions.srt" -i "$tmp/styled.ass" \
		-map 0:v -map 0:a -map 1 -map 1 -map 2 -c copy \
		-metadata:s:s:0 language=eng -metadata:s:s:0 title="English SDH" -disposition:s:0 default \
		-metadata:s:s:1 language=eng -metadata:s:s:1 title="Forced" -disposition:s:1 forced \
		-metadata:s:s:2 language=rus -metadata:s:s:2 title="Signs" -disposition:s:2 0 "$tmp/subtitles.mkv"
	printf '%s\n' "$key" >"$tmp/.key"
	rm -rf "$fixtures"
	mv "$tmp" "$fixtures"
fi
odin test src/playback -all-packages -vet -out:build/reader-test -define:MEDIA_FIXTURES="$fixtures" -define:ODIN_TEST_THREADS=1
