#!/usr/bin/env bash
set -euo pipefail
umask 022
bash scripts/setup-subtitles.sh
source scripts/tv-env.sh
subtitle_libs="$WEBOS_TOOLCHAIN/subtitles/install"
# Start with an empty package so removed dependencies cannot remain in it.
if [[ -d build/tv-app ]]; then trash -- build/tv-app; fi
mkdir -p build/tv build/tv-app/lib build/tv-app/licenses build/tv-app/app
"$cc" -c src/native/clay.c -std=c11 -O2 "${cpu[@]}" -o build/tv/clay.o
"$compiler" build src/tv -target:linux_arm32 -microarch:cortex-a9 -build-mode:obj \
	-use-single-module -out:build/tv/xenon.o -o:speed -debug -vet
"$cxx" -shared -fPIC -std=c++11 -O2 "${cpu[@]}" \
	-I"$sysroot/usr/include/starfish-media-pipeline" vendor/starfish/StarfishMediaAPIs_C.cpp \
	-lplayerAPIs -Wl,-soname,libplayerAPIs_C.so -o build/tv-app/lib/libplayerAPIs_C.so
read -r -a libs <<<"$("$sdk/bin/pkg-config" --libs luna-service2 glib-2.0 wayland-client)"
"$cxx" build/tv/xenon.o build/tv/clay.o "${cpu[@]}" -L"$ffmpeg/lib" -L"$PWD/.cache/nfs/lib" \
	-Lbuild/tv-app/lib -L"$platform/runtime" -L"$subtitle_libs/lib" -lass -lfribidi -lharfbuzz -lfreetype -lavformat -lavcodec -lavutil -lnfs \
	-lplayerAPIs_C -lturbojpeg -l:libSDL3.so.0 -l:libSDL3_image.so.0 -l:libSDL3_ttf.so.0 -lAcbAPI "${libs[@]}" -lm -lpthread -ldl -lrt -latomic \
	-Wl,--exclude-libs,ALL -Wl,-rpath-link,"$sysroot/usr/lib" -Wl,--allow-shlib-undefined \
	-Wl,--disable-new-dtags,-rpath,'$ORIGIN/lib' -o build/tv-app/xenon
cp app/tv/appinfo.json app/tv/icon.png app/tv/library.json build/tv-app/
cp -a app/fonts app/icons build/tv-app/app/
cp app/fonts/OFL.txt build/tv-app/licenses/Geist.txt
cp app/fonts/Rubik-OFL.txt build/tv-app/licenses/Rubik.txt
cp -a "$subtitle_libs/share/licenses/." build/tv-app/licenses/
cp -L "$subtitle_libs"/lib/libfribidi.so.0 build/tv-app/lib/
cp vendor/clay/LICENSE.md build/tv-app/licenses/Clay.txt
cp -a "$platform/runtime/." build/tv-app/lib/
cp -L "$sysroot/usr/lib/libturbojpeg.so.0" build/tv-app/lib/
cp "$sysroot/usr/share/doc/libjpeg-turbo/LICENSE.md" build/tv-app/licenses/libjpeg-turbo.txt
cp "$sysroot/usr/share/doc/libjpeg-turbo/README.ijg" build/tv-app/licenses/Independent-JPEG-Group.txt
printf '%s\n' 'This software is based in part on the work of the Independent JPEG Group.' >build/tv-app/licenses/JPEG-notice.txt
cp -L "$ffmpeg"/lib/libavformat.so.63 "$ffmpeg"/lib/libavcodec.so.63 "$ffmpeg"/lib/libavutil.so.61 build/tv-app/lib/
cp -L .cache/nfs/lib/libnfs.so.* build/tv-app/lib/
cp -a "$platform/licenses/." build/tv-app/licenses/
cp vendor/starfish/LICENSE.txt build/tv-app/licenses/Starfish.txt
cp vendor/starfish/GPL-3.0.txt build/tv-app/licenses/
cp app/icons/LICENSE build/tv-app/licenses/Lucide.txt
cp vendor/leantube/LICENSE build/tv-app/licenses/leantube.txt
cp .cache/libnfs/LICENCE-LGPL-2.1.txt build/tv-app/licenses/libnfs.txt
ares-package build/tv-app -o build
