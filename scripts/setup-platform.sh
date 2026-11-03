#!/usr/bin/env bash
set -euo pipefail
source scripts/tv-env.sh
root=$WEBOS_TOOLCHAIN
stamp=$(sha256sum "$0" scripts/toolchain.sources scripts/platform/CMakeLists.txt patches/sdl3-webos.patch | sha256sum | cut -d' ' -f1)
if [[ -f "$root/ready-platform-$stamp" ]]; then exit 0; fi
mkdir -p "$platform/runtime"
export CCACHE_DIR="$root/ccache"
jobs=${JOBS:-4}
cflags="${cpu[*]}"
wayland_options=(-Dtests=false -Ddocumentation=false -Ddtd_validation=false --buildtype=release)
# The protocol scanner runs on the build host, not the TV.
meson setup --reconfigure "$root/build/wayland-host" "$root/src/wayland" --prefix="$root/host" --libdir=lib \
	-Dlibraries=false "${wayland_options[@]}"
meson compile -C "$root/build/wayland-host" -j "$jobs"
meson install -C "$root/build/wayland-host"
export PKG_CONFIG_PATH_FOR_BUILD="$root/host/lib/pkgconfig"
sysroot="$sdk/arm-webos-linux-gnueabi/sysroot"
meson setup --reconfigure "$root/build/wayland" "$root/src/wayland" --prefix=/usr --libdir=lib \
	--cross-file "$sdk/etc/meson/cross-compilation.conf" \
	-Dscanner=false "${wayland_options[@]}" -Dc_args="$cflags" -Dc_link_args="$cflags"
meson compile -C "$root/build/wayland" -j "$jobs"
# Replace the SDK's link-only EGL stub with Wayland's development symlink.
if [[ -f "$sysroot/usr/lib/libwayland-egl.so" && ! -L "$sysroot/usr/lib/libwayland-egl.so" ]]; then
	trash -- "$sysroot/usr/lib/libwayland-egl.so"
fi
# Upgrade only the private SDK sysroot. No TV system library is changed.
DESTDIR="$sysroot" meson install -C "$root/build/wayland"
unset PKG_CONFIG_PATH_FOR_BUILD
meson setup --reconfigure "$root/build/xkbcommon" "$root/src/xkbcommon" --prefix=/usr --libdir=lib \
	--cross-file "$sdk/etc/meson/cross-compilation.conf" --buildtype=release \
	-Denable-x11=false -Denable-wayland=false -Denable-tools=false \
	-Denable-docs=false -Denable-xkbregistry=false -Denable-bash-completion=false \
	-Dxkb-config-root=/usr/share/X11/xkb -Dx-locale-root=/usr/share/X11/locale \
	-Dc_args="$cflags" -Dc_link_args="$cflags"
# Build only the runtime library, not cross-compiled test programs.
meson compile -C "$root/build/xkbcommon" xkbcommon -j "$jobs"
DESTDIR="$sysroot" meson install -C "$root/build/xkbcommon" --no-rebuild
# Build the app's network stack in the private SDK, never on the TV.
cmake -S "$root/src/zlib" -B "$root/build/zlib" -G Ninja \
	-DCMAKE_TOOLCHAIN_FILE="$sdk/share/buildroot/toolchainfile.cmake" \
	-DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_C_FLAGS="$cflags" -DZLIB_BUILD_TESTING=OFF
cmake --build "$root/build/zlib" --parallel "$jobs"
DESTDIR="$sysroot" cmake --install "$root/build/zlib"
# OpenSSL 4.1 generates this header even with no-apps in an out-of-tree build.
mkdir -p "$root/build/openssl/apps/include"
(
	cd "$root/build/openssl"
	"$root/src/openssl/Configure" linux-armv4 shared no-tests no-apps no-docs no-module \
		--cross-compile-prefix="$sdk/bin/arm-webos-linux-gnueabi-" \
		--prefix=/usr --libdir=lib --openssldir=/etc/ssl \
		-march=armv7-a -mfpu=neon -mfloat-abi=softfp
	make -j"$jobs"
	make DESTDIR="$sysroot" install_sw
)
cmake -S scripts/platform -B "$root/build/platform" -G Ninja \
	-DSOURCE_ROOT="$root/src" -DCMAKE_SYSTEM_NAME=Linux \
	-DCMAKE_TOOLCHAIN_FILE="$sdk/share/buildroot/toolchainfile.cmake" \
	-DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER_LAUNCHER=ccache \
	-DCMAKE_C_FLAGS="$cflags" -DCMAKE_CXX_FLAGS="$cflags"
cmake --build "$root/build/platform" --parallel "$jobs"
for library in SDL:SDL3 SDL_ttf:SDL3_ttf SDL_image:SDL3_image; do
	component=${library%%:*}
	name=${library#*:}
	cp -L "$root/build/platform/$component/lib$name.so.0" "$platform/runtime/"
done
for library in libwayland-client.so.0 libwayland-cursor.so.0 libffi.so.8 libxkbcommon.so.0 libssl.so.4 libcrypto.so.4 libz.so.1; do
	cp -L "$sysroot/usr/lib/$library" "$platform/runtime/"
done
for library in libgcc_s.so.1 libatomic.so.1; do
	cp -L "$("$sdk/bin/arm-webos-linux-gnueabi-gcc" -print-file-name="$library")" "$platform/runtime/"
done
"$sdk/bin/arm-webos-linux-gnueabi-strip" --strip-unneeded "$platform"/runtime/*.so.*
mkdir -p "$platform/licenses"
cp "$root/src/openssl/LICENSE.txt" "$platform/licenses/OpenSSL.txt"
cp "$root/src/zlib/LICENSE" "$platform/licenses/zlib.txt"
for component in SDL SDL_ttf SDL_image; do
	cp "$root/src/$component/LICENSE.txt" "$platform/licenses/$component.txt"
done
cp "$root/src/wayland/COPYING" "$platform/licenses/Wayland.txt"
cp "$root/src/xkbcommon/LICENSE" "$platform/licenses/xkbcommon.txt"
touch "$root/ready-platform-$stamp"
printf 'webOS native libraries built\n'
