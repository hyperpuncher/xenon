#!/usr/bin/env bash
set -euo pipefail
source scripts/tv-env.sh
root="$WEBOS_TOOLCHAIN/subtitles"
prefix="$root/install"
stamp=$(sha256sum "$0" scripts/toolchain.sources scripts/setup-platform.sh scripts/platform/CMakeLists.txt | sha256sum | cut -d' ' -f1)
if [[ -f "$root/ready-$stamp" ]]; then exit 0; fi
mkdir -p "$root/sources" "$prefix/lib/pkgconfig" "$prefix/share/licenses"
fetch() {
	local name=$1 revision=$2 checksum=$3
	local archive="$root/${name##*/}-$revision.tar.gz"
	if [[ ! -f "$archive" ]]; then curl -fL --retry 3 "https://codeload.github.com/$name/tar.gz/$revision" -o "$archive"; fi
	printf '%s  %s\n' "$checksum" "$archive" | sha256sum -c -
	mkdir -p "$root/sources/${name##*/}"
	tar -xzf "$archive" --strip-components=1 -C "$root/sources/${name##*/}"
}
# Each dependency stays in this checkout. The existing SDK is read-only.
fetch libass/libass 00fe2ec7ae677b7568fbbcbcbcb67d34bb4292a3 0f9f1df8079142305f7fdd2fbacf7561987aa6cd06f6facb9a8823089c1dd94c
fetch fribidi/fribidi 15393e4937aa95bcf865d92143735746aeb654fa 3e8c03cf8182ff3570a3696c7efd3c456f1fcf288a509b588abe67fc2ff4f630
printf "[binaries]\nc = '%s'\ncpp = '%s'\nar = '%s/bin/arm-webos-linux-gnueabi-ar'\nstrip = '%s/bin/arm-webos-linux-gnueabi-strip'\npkg-config = 'pkg-config'\n[host_machine]\nsystem = 'linux'\ncpu_family = 'arm'\ncpu = 'cortex-a9'\nendian = 'little'\n[properties]\nneeds_exe_wrapper = true\n[built-in options]\nc_args = ['-march=armv7-a', '-mfpu=neon', '-mfloat-abi=softfp']\ncpp_args = ['-march=armv7-a', '-mfpu=neon', '-mfloat-abi=softfp']\npkg_config_path = ['%s/lib/pkgconfig']\n" "$cc" "$cxx" "$sdk" "$sdk" "$prefix" >"$root/cross.ini"
meson setup "$root/fribidi-build" "$root/sources/fribidi" --reconfigure --cross-file "$root/cross.ini" --prefix "$prefix" --libdir lib --buildtype release -Ddocs=false -Dbin=false -Dtests=false
meson compile -C "$root/fribidi-build"
meson install -C "$root/fribidi-build"
# Reuse the same FreeType and HarfBuzz archives already used by SDL_ttf.
ttf_source="$WEBOS_TOOLCHAIN/src/SDL_ttf/external"
ttf_build="$WEBOS_TOOLCHAIN/build/platform/SDL_ttf/external"
cp "$ttf_build/freetype/libfreetype.a" "$ttf_build/harfbuzz/libharfbuzz.a" "$prefix/lib/"
# FreeType uses its libtool version in pkg-config, not the public 2.x version.
ft_version=$(rg '^version_info=' "$ttf_source/freetype/builds/unix/configure.raw" | cut -d"'" -f2 | tr ':' '.')
printf 'Name: FreeType\nDescription: SDL_ttf FreeType\nVersion: %s\nLibs: -L%s/lib -lfreetype\nCflags: -I%s/freetype/include -I%s/freetype/include\n' "$ft_version" "$prefix" "$ttf_build" "$ttf_source" >"$prefix/lib/pkgconfig/freetype2.pc"
hb_version=$(rg '^#define HB_VERSION_STRING ' "$ttf_source/harfbuzz/src/hb-version.h" | cut -d'"' -f2)
printf 'Name: HarfBuzz\nDescription: SDL_ttf HarfBuzz\nVersion: %s\nLibs: -L%s/lib -lharfbuzz\nCflags: -I%s/harfbuzz/src\n' "$hb_version" "$prefix" "$ttf_source" >"$prefix/lib/pkgconfig/harfbuzz.pc"
meson setup "$root/ass-build" "$root/sources/libass" --reconfigure --cross-file "$root/cross.ini" --prefix "$prefix" --libdir lib --buildtype release --default-library static -Dfontconfig=disabled -Ddirectwrite=disabled -Dcoretext=disabled -Drequire-system-font-provider=false -Dlibunibreak=disabled -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dcheckasm=disabled -Dfuzz=disabled
meson compile -C "$root/ass-build"
meson install -C "$root/ass-build"
cp "$root/sources/libass/COPYING" "$prefix/share/licenses/libass.txt"
cp "$root/sources/fribidi/COPYING" "$prefix/share/licenses/FriBidi.txt"
cp "$ttf_source/harfbuzz/COPYING" "$prefix/share/licenses/HarfBuzz.txt"
cp "$ttf_source/freetype/docs/FTL.TXT" "$prefix/share/licenses/FreeType.txt"
printf '%s\n' 'This software is based in part on the work of the FreeType Team.' >"$prefix/share/licenses/FreeType-notice.txt"
# Keep the same media formats and codecs, and add only the SubRip decoder.
ff_source="$WEBOS_TOOLCHAIN/src/ffmpeg"
mkdir -p "$root/ffmpeg-build"
(
	cd "$root/ffmpeg-build"
	"$ff_source/configure" --prefix="$root/ffmpeg" --target-os=linux --arch=arm --cpu=cortex-a9 --enable-cross-compile --cross-prefix="$sdk/bin/arm-webos-linux-gnueabi-" --sysroot="$sysroot" --pkg-config="$sdk/bin/pkg-config" --extra-cflags='-march=armv7-a -mfpu=neon -mfloat-abi=softfp' --enable-shared --disable-static --disable-programs --disable-doc --disable-debug --disable-asm --disable-autodetect --disable-everything --disable-avdevice --disable-avfilter --disable-swscale --disable-swresample --enable-network --enable-openssl --enable-zlib --enable-demuxer=mov,matroska --enable-muxer=adts,h264,hevc,obu --enable-parser=aac,vp9,h264,hevc,av1 --enable-decoder=aac,vp9,h264,hevc,av1,subrip --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,av1_metadata --enable-protocol=file,http,https,tcp,tls
	make -j"$(getconf _NPROCESSORS_ONLN)"
	make install
)
cp "$ff_source/COPYING.LGPLv2.1" "$prefix/share/licenses/FFmpeg.txt"
touch "$root/ready-$stamp"
