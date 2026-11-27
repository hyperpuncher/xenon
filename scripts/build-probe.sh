#!/usr/bin/env bash
set -euo pipefail
bash scripts/setup-webos.sh
source scripts/webos-env.sh
mkdir -p build/webos
"$compiler" build src/probe -target:linux_arm32 -microarch:cortex-a9 -build-mode:obj \
	-use-single-module -out:build/webos/probe.o -o:speed
"$cc" build/webos/probe.o "${cpu[@]}" -L"$ffmpeg/lib" -L"$nfs/lib" \
	-lavformat -lavcodec -lavutil -lnfs -lm -lpthread -ldl -lrt -latomic \
	-Wl,-rpath-link,"$platform/runtime" -Wl,-rpath-link,"$sysroot/usr/lib" \
	-Wl,--disable-new-dtags,-rpath,'$ORIGIN/lib' -o build/webos/probe
