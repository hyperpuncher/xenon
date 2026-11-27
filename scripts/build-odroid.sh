#!/usr/bin/env bash
set -euo pipefail

: "${ARM64_SYSROOT:?set ARM64_SYSROOT to the synced ODROID sysroot}"
sysroot=$(realpath "$ARM64_SYSROOT")
mpv=$(realpath -m "${FFMPEG_AMLOGIC_PREFIX:-$sysroot/opt/ffmpeg-amlogic}")
[[ -f "$sysroot/usr/lib/libSDL3_ttf.so" ]] || {
	echo 'install sdl3_ttf with pacman on ODROID, then sync the sysroot' >&2
	exit 1
}
[[ -f "$mpv/lib/libmpv.so" ]] || {
	echo "missing $mpv/lib/libmpv.so" >&2
	exit 1
}

work=build/odroid-obj
out=build/odroid
clay=vendor/clay/linux-arm64/clay.a
target=(--target=aarch64-unknown-linux-gnu --sysroot="$sysroot")
bash scripts/build-clay.sh "$work" "$clay" clang llvm-ar "${target[@]}"
odin build src -vet -target:linux_arm64 -use-single-module -build-mode:obj -o:speed -out:"$work/xenon.o"

clang "${target[@]}" -fuse-ld=lld "$work/xenon.o" "$clay" \
	-L"$mpv/lib" -L"$sysroot/usr/lib" '-Wl,-rpath,$ORIGIN/../lib/xenon:/opt/ffmpeg-amlogic/lib' \
	-Wl,--allow-shlib-undefined -lSDL3 -lSDL3_image -lSDL3_ttf -lturbojpeg -lnfs -lass -lmpv -lm \
	-o "$work/xenon"
# Replace the previous payload only after the build succeeds.
if [[ -d $out ]]; then trash -- "$out"; fi
install -Dm755 "$work/xenon" "$out/bin/xenon"
install -Dm755 "$mpv/lib/libmpv.so" "$out/lib/xenon/libmpv.so.2"
install -Dm644 app/linux/xenon.desktop "$out/share/applications/xenon.desktop"
install -Dm644 app/icon.svg "$out/share/icons/hicolor/scalable/apps/xenon.svg"
install -Dm644 app/fonts/Rubik-OFL.txt "$out/share/licenses/xenon/Rubik.txt"
install -Dm644 app/fonts/OFL.txt "$out/share/licenses/xenon/Geist.txt"
install -Dm644 app/icons/LICENSE "$out/share/licenses/xenon/Lucide.txt"
install -Dm644 vendor/clay/LICENSE.md "$out/share/licenses/xenon/Clay.txt"
