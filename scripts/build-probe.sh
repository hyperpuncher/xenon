#!/usr/bin/env bash
set -euo pipefail
bash scripts/setup-subtitles.sh
source scripts/tv-env.sh
mkdir -p build/tv
"$compiler" build src/probe -target:linux_arm32 -microarch:cortex-a9 -build-mode:obj \
	-use-single-module -out:build/tv/probe.o -o:speed
"$cc" build/tv/probe.o "${cpu[@]}" -L"$ffmpeg/lib" -L"$PWD/.cache/nfs/lib" \
	-lavformat -lavcodec -lavutil -lnfs -lm -lpthread -ldl -lrt -latomic \
	-Wl,-rpath-link,"$platform/runtime" -Wl,-rpath-link,"$sysroot/usr/lib" \
	-Wl,--disable-new-dtags,-rpath,'$ORIGIN/lib' -o build/tv/probe
