#!/usr/bin/env bash
set -euo pipefail
fixtures=$(mktemp -d /tmp/xenon-media.XXXXXX)
trap 'trash "$fixtures"' EXIT
mkdir -p build
ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
	-t 3 -c:v libx264 -threads 1 -preset ultrafast -c:a aac "$fixtures/avc-aac.mp4"
ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
	-t 3 -c:v libx265 -threads 1 -x265-params log-level=error:pools=none:frame-threads=1 -c:a ac3 "$fixtures/hevc-ac3.mkv"
ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
	-t 1 -c:v libx264 -threads 1 -pix_fmt yuv420p10le -profile:v high10 -c:a aac "$fixtures/high10.mkv"
ffmpeg -v error -f lavfi -i testsrc2=size=192x108:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 \
	-t 1 -c:v libx264 -threads 1 -c:a flac "$fixtures/flac.mkv"
ffmpeg -v error -stream_loop -1 -i "$fixtures/avc-aac.mp4" -t 30 -c copy "$fixtures/long.mp4"
ffmpeg -v error -i "$fixtures/avc-aac.mp4" -map 0:v -map 0:a -map 0:a -c copy \
	-metadata:s:a:0 language=rus -metadata:s:a:0 title=Dub -disposition:a:0 default \
	-metadata:s:a:1 language=eng -metadata:s:a:1 title=Original -disposition:a:1 original "$fixtures/original.mkv"
ffmpeg -v error -i "$fixtures/original.mkv" -map 0 -c copy \
	-metadata:s:a:1 title= -disposition:a:1 0 "$fixtures/unnamed-original.mkv"
ffmpeg -v error -i "$fixtures/original.mkv" -map 0 -c copy \
	-metadata:s:a:0 language=eng -metadata:s:a:1 language=jpn "$fixtures/japanese-original.mkv"
ffmpeg -v error -i "$fixtures/original.mkv" -map 0 -c:v copy -c:a:0 copy -c:a:1 flac \
	-metadata:s:a:0 title=Dub -metadata:s:a:1 title=Original -disposition:a:1 original "$fixtures/unsupported-original.mkv"
odin test src/playback -all-packages -vet -out:build/reader-test -define:MEDIA_FIXTURES="$fixtures" -define:ODIN_TEST_THREADS=1
