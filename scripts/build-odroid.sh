#!/usr/bin/env bash
set -euo pipefail

sysroot="${ARM64_SYSROOT:-$HOME/projects/slate/.cache/sysroot-arm64}"
ff_prefix="${FFMPEG_AMLOGIC_PREFIX:-$HOME/projects/slate/.cache/ffmpeg/stage/opt/ffmpeg-amlogic}"

if [ ! -f "$sysroot/usr/lib/libSDL3_ttf.so" ]; then
	echo "error: sysroot missing libSDL3_ttf.so; install sdl3_ttf on odroid and run 'just sysroot-arm64' in slate" >&2
	exit 1
fi
if [ ! -f "$ff_prefix/lib/libmpv.so" ]; then
	echo "error: staged libmpv.so not found at $ff_prefix/lib; run 'just build-mpv' in slate" >&2
	exit 1
fi

mkdir -p build vendor/clay/linux-arm64

# 1. Cross-compile Clay for aarch64
clang --target=aarch64-unknown-linux-gnu --sysroot="$sysroot" 	-c src/native/clay.c -std=c11 -O2 -o build/clay-arm64.o
llvm-ar rcs vendor/clay/linux-arm64/clay.a build/clay-arm64.o

# 2. Cross-compile Odin object for linux_arm64
odin build src -vet -target:linux_arm64 -use-single-module -build-mode:obj -o:speed -out:build/xenon-arm64.o

# 3. Link with aarch64 sysroot + /opt/ffmpeg-amlogic (RPATH baked in)
clang --target=aarch64-unknown-linux-gnu -fuse-ld=lld --sysroot="$sysroot" 	build/xenon-arm64.o 	vendor/clay/linux-arm64/clay.a 	-L"$ff_prefix/lib" 	-L"$sysroot/usr/lib" 	-Wl,-rpath,/opt/ffmpeg-amlogic/lib 	-Wl,--allow-shlib-undefined 	-lSDL3 -lSDL3_image -lSDL3_ttf -lturbojpeg -lnfs -lass -lmpv -lm 	-o build/xenon-arm64

echo "built build/xenon-arm64"
ls -lh build/xenon-arm64
