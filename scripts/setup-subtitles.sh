#!/usr/bin/env bash
set -euo pipefail
source scripts/webos-env.sh
root="$WEBOS_TOOLCHAIN/subtitles"
prefix="$root/install"
stamp=$(sha256sum "$0" scripts/toolchain.sources scripts/setup-platform.sh scripts/platform/CMakeLists.txt | sha256sum | cut -d' ' -f1)
if [[ -f "$root/ready-$stamp" ]]; then exit 0; fi
mkdir -p "$prefix/lib/pkgconfig" "$prefix/share/licenses"
printf "[binaries]\nc = '%s'\ncpp = '%s'\nar = '%s/bin/arm-webos-linux-gnueabi-ar'\nstrip = '%s/bin/arm-webos-linux-gnueabi-strip'\npkg-config = 'pkg-config'\n[host_machine]\nsystem = 'linux'\ncpu_family = 'arm'\ncpu = 'cortex-a9'\nendian = 'little'\n[properties]\nneeds_exe_wrapper = true\n[built-in options]\nc_args = ['-march=armv7-a', '-mfpu=neon', '-mfloat-abi=softfp']\ncpp_args = ['-march=armv7-a', '-mfpu=neon', '-mfloat-abi=softfp']\npkg_config_path = ['%s/lib/pkgconfig']\n" "$cc" "$cxx" "$sdk" "$sdk" "$prefix" >"$root/cross.ini"
meson setup "$root/build-fribidi" "$WEBOS_TOOLCHAIN/src/fribidi" --reconfigure --cross-file "$root/cross.ini" --prefix "$prefix" --libdir lib --buildtype release -Ddocs=false -Dbin=false -Dtests=false
meson compile -C "$root/build-fribidi"
meson install -C "$root/build-fribidi"
# Reuse the same FreeType and HarfBuzz archives already used by SDL_ttf.
ttf_source="$WEBOS_TOOLCHAIN/src/SDL_ttf/external"
ttf_build="$WEBOS_TOOLCHAIN/build/platform/SDL_ttf/external"
cp "$ttf_build/freetype/libfreetype.a" "$ttf_build/harfbuzz/libharfbuzz.a" "$prefix/lib/"
# FreeType uses its libtool version in pkg-config, not the public 2.x version.
ft_version=$(rg '^version_info=' "$ttf_source/freetype/builds/unix/configure.raw" | cut -d"'" -f2 | tr ':' '.')
printf 'Name: FreeType\nDescription: SDL_ttf FreeType\nVersion: %s\nLibs: -L%s/lib -lfreetype\nCflags: -I%s/freetype/include -I%s/freetype/include\n' "$ft_version" "$prefix" "$ttf_build" "$ttf_source" >"$prefix/lib/pkgconfig/freetype2.pc"
hb_version=$(rg '^#define HB_VERSION_STRING ' "$ttf_source/harfbuzz/src/hb-version.h" | cut -d'"' -f2)
printf 'Name: HarfBuzz\nDescription: SDL_ttf HarfBuzz\nVersion: %s\nLibs: -L%s/lib -lharfbuzz\nCflags: -I%s/harfbuzz/src\n' "$hb_version" "$prefix" "$ttf_source" >"$prefix/lib/pkgconfig/harfbuzz.pc"
meson setup "$root/build-libass" "$WEBOS_TOOLCHAIN/src/libass" --reconfigure --cross-file "$root/cross.ini" --prefix "$prefix" --libdir lib --buildtype release --default-library static -Dfontconfig=disabled -Ddirectwrite=disabled -Dcoretext=disabled -Drequire-system-font-provider=false -Dlibunibreak=disabled -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dcheckasm=disabled -Dfuzz=disabled
meson compile -C "$root/build-libass"
meson install -C "$root/build-libass"
cp "$WEBOS_TOOLCHAIN/src/libass/COPYING" "$prefix/share/licenses/libass.txt"
cp "$WEBOS_TOOLCHAIN/src/fribidi/COPYING" "$prefix/share/licenses/FriBidi.txt"
cp "$ttf_source/harfbuzz/COPYING" "$prefix/share/licenses/HarfBuzz.txt"
cp "$ttf_source/freetype/docs/FTL.TXT" "$prefix/share/licenses/FreeType.txt"
printf '%s\n' 'This software is based in part on the work of the FreeType Team.' >"$prefix/share/licenses/FreeType-notice.txt"
# Add only the text subtitle formats handled by the native overlay.
ff_source="$WEBOS_TOOLCHAIN/src/ffmpeg"
mkdir -p "$root/ffmpeg-build"
(
	cd "$root/ffmpeg-build"
	# FFmpeg embeds its configure arguments in the shared libraries.
	rel_sdk=$(realpath --relative-to="$PWD" "$sdk")
	rel_sysroot=$(realpath --relative-to="$PWD" "$sysroot")
	"$ff_source/configure" --prefix=../ffmpeg --target-os=linux --arch=arm --cpu=cortex-a9 \
		--enable-cross-compile --cross-prefix="$rel_sdk/bin/arm-webos-linux-gnueabi-" \
		--sysroot="$rel_sysroot" --pkg-config="$rel_sdk/bin/pkg-config" \
		--extra-cflags='-march=armv7-a -mfpu=neon -mfloat-abi=softfp' --enable-shared --disable-static --disable-programs --disable-doc --disable-debug --disable-asm --disable-autodetect --disable-everything --disable-avdevice --disable-avfilter --disable-swscale --disable-swresample --disable-network --disable-openssl --enable-zlib --enable-demuxer=mov,matroska,srt,ass --enable-muxer=adts,h264,hevc,obu --enable-parser=aac,vp9,h264,hevc,av1 --enable-decoder=aac,vp9,h264,hevc,av1,subrip --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,av1_metadata --enable-protocol=file
	make -j"${JOBS:-4}"
	make install
)
cp "$ff_source/COPYING.LGPLv2.1" "$prefix/share/licenses/FFmpeg.txt"
touch "$root/ready-$stamp"
