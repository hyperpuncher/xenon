#!/usr/bin/env bash
set -euo pipefail
umask 022
profile=${1:-dev}
case "$profile" in
dev) odin_flags=(-debug) ;;
release) odin_flags=(-o:speed) ;;
*)
	echo 'expected dev or release' >&2
	exit 2
	;;
esac
bash scripts/setup-webos.sh
source scripts/webos-env.sh
out=build/webos/$profile
stage=$out/app
work=build/webos-obj/$profile
# Start with an empty package so removed dependencies cannot remain in it.
if [[ -d $stage ]]; then trash -- "$stage"; fi
mkdir -p "$work" "$stage/lib" "$stage/licenses"
bash scripts/build-clay.sh "$work" "$work/clay.a" "$cc" "$sdk/bin/arm-webos-linux-gnueabi-ar" "${cpu[@]}"
"$compiler" build src/webos -target:linux_arm32 -microarch:cortex-a9 -build-mode:obj \
	-use-single-module -out:"$work/xenon.o" "${odin_flags[@]}" -source-code-locations:filename -vet
"$cxx" -shared -fPIC -std=c++11 -O2 "${cpu[@]}" \
	-I"$sysroot/usr/include/starfish-media-pipeline" vendor/starfish/StarfishMediaAPIs_C.cpp \
	-lplayerAPIs -Wl,-soname,libplayerAPIs_C.so -o "$stage/lib/libplayerAPIs_C.so"
read -r -a libs <<<"$("$sdk/bin/pkg-config" --libs luna-service2 glib-2.0 wayland-client)"
"$cxx" "$work/xenon.o" "$work/clay.a" "${cpu[@]}" -L"$ffmpeg/lib" -L"$nfs/lib" \
	-L"$stage/lib" -L"$platform/runtime" -L"$subtitle_libs/lib" -lass -lfribidi -lharfbuzz -lfreetype -lavformat -lavcodec -lavutil -lnfs \
	-lplayerAPIs_C -lturbojpeg -l:libSDL3.so.0 -l:libSDL3_image.so.0 -l:libSDL3_ttf.so.0 -lAcbAPI "${libs[@]}" -lm -lpthread -ldl -lrt -latomic \
	-Wl,--exclude-libs,ALL -Wl,-rpath-link,"$sysroot/usr/lib" -Wl,--allow-shlib-undefined \
	-Wl,--disable-new-dtags,-rpath,'$ORIGIN/lib' -o "$stage/xenon"
cp app/webos/appinfo.json "$stage/"
rsvg-convert -w 80 -h 80 app/icon.svg -o "$stage/icon.png"
cp app/fonts/OFL.txt "$stage/licenses/Geist.txt"
cp app/fonts/Rubik-OFL.txt "$stage/licenses/Rubik.txt"
cp -a "$subtitle_libs/share/licenses/." "$stage/licenses/"
cp -L "$subtitle_libs"/lib/libfribidi.so.0 "$stage/lib/"
cp vendor/clay/LICENSE.md "$stage/licenses/Clay.txt"
cp -a "$platform/runtime/." "$stage/lib/"
cp -L "$sysroot/usr/lib/libturbojpeg.so.0" "$stage/lib/"
cp "$sysroot/usr/share/doc/libjpeg-turbo/LICENSE.md" "$stage/licenses/libjpeg-turbo.txt"
cp "$sysroot/usr/share/doc/libjpeg-turbo/README.ijg" "$stage/licenses/Independent-JPEG-Group.txt"
printf '%s\n' 'This software is based in part on the work of the Independent JPEG Group.' >"$stage/licenses/JPEG-notice.txt"
cp -L "$ffmpeg"/lib/libavformat.so.63 "$ffmpeg"/lib/libavcodec.so.63 "$ffmpeg"/lib/libavutil.so.61 "$stage/lib/"
cp -L "$nfs/lib/libnfs.so.18" "$stage/lib/"
cp -a "$platform/licenses/." "$stage/licenses/"
cp vendor/starfish/LICENSE.txt "$stage/licenses/Starfish.txt"
cp vendor/starfish/GPL-3.0.txt "$stage/licenses/"
cp app/icons/LICENSE "$stage/licenses/Lucide.txt"
cp "$WEBOS_TOOLCHAIN/src/libnfs/LICENCE-LGPL-2.1.txt" "$stage/licenses/libnfs.txt"
package_id=$(jq -r .id "$stage/appinfo.json")
version=$(jq -r .version "$stage/appinfo.json")
ares-package "$stage" -o "$out"
mv -f "$out/${package_id}_${version}_arm.ipk" "$out/xenon.ipk"
