#!/usr/bin/env bash
set -euo pipefail
for tool in curl tar sha256sum cmake ninja; do
	command -v "$tool" >/dev/null || {
		printf 'missing Android setup tool: %s\n' "$tool" >&2
		exit 1
	}
done

source scripts/android-env.sh
root="$ANDROID_TOOLCHAIN"
stamp=$(sha256sum "$0" scripts/android-env.sh scripts/android/CMakeLists.txt scripts/toolchain.sources patches/odin-arm32-softfp.patch src/native/clay.c vendor/clay/clay.h | sha256sum | cut -d' ' -f1)
if [[ -f "$root/ready-$stamp" && -x "$android_odin_arm32" ]]; then exit 0; fi

find_sdk_tool() {
	local name="$1"
	if [[ -n "${ANDROID_HOME:-}" && -x "$ANDROID_HOME/cmdline-tools/latest/bin/$name" ]]; then
		printf '%s\n' "$ANDROID_HOME/cmdline-tools/latest/bin/$name"
	elif [[ -x "/opt/android-sdk/cmdline-tools/latest/bin/$name" ]]; then
		printf '%s\n' "/opt/android-sdk/cmdline-tools/latest/bin/$name"
	elif command -v "$name" >/dev/null 2>&1; then
		command -v "$name"
	fi
}

android_cli=$(find_sdk_tool android)
sdkmanager_cli=$(find_sdk_tool sdkmanager)

install_pkg() {
	local pkg="$1"
	if [[ -d "$ANDROID_SDK_DIR/$pkg" ]]; then
		return 0
	fi
	printf 'installing Android SDK package %s...\n' "$pkg"
	if [[ -n "$android_cli" ]]; then
		printf 'y\n%.0s' {1..5} | "$android_cli" --no-metrics sdk --sdk="$ANDROID_SDK_DIR" install "$pkg"
	elif [[ -n "$sdkmanager_cli" ]]; then
		local sdk_pkg="${pkg//\//;}"
		printf 'y\n%.0s' {1..10} | "$sdkmanager_cli" --sdk_root="$ANDROID_SDK_DIR" --licenses >/dev/null
		printf 'y\n%.0s' {1..5} | "$sdkmanager_cli" --sdk_root="$ANDROID_SDK_DIR" "$sdk_pkg"
	else
		printf 'missing Android SDK package %s and no android/sdkmanager CLI found\n' "$pkg" >&2
		exit 1
	fi
}

mkdir -p "$ANDROID_SDK_DIR" "$root/downloads" "$root/src"
install_pkg "platforms/android-$ANDROID_PLATFORM_VERSION"
install_pkg "build-tools/$ANDROID_BUILD_TOOLS_VERSION"
install_pkg "ndk/$ANDROID_NDK_VERSION"

# Fetch pinned C/C++ sources shared with toolchain.sources.
fetch_tar() {
	local destination=$1 checksum=$2 url=$3
	local archive="$root/downloads/$checksum.tar"
	if [[ ! -f "$archive" ]]; then
		curl -fL --retry 3 "$url" -o "$archive.part"
		printf '%s  %s\n' "$checksum" "$archive.part" | sha256sum -c -
		mv "$archive.part" "$archive"
	else
		printf '%s  %s\n' "$checksum" "$archive" | sha256sum -c -
	fi
	if [[ ! -d "$root/$destination" ]]; then
		mkdir -p "$root/$destination"
		tar -xf "$archive" --strip-components=1 -C "$root/$destination"
	fi
}

while read -r destination checksum url; do
	[[ -n "$destination" && "$destination" != \#* ]] || continue
	case "$destination" in
	src/SDL | src/SDL_ttf | src/SDL_ttf/external/* | src/SDL_image | src/SDL_image/external/* | src/libnfs)
		fetch_tar "$destination" "$checksum" "$url"
		;;
	odin)
		if [[ ! -x "$android_odin_arm32" ]]; then
			fetch_tar "$destination" "$checksum" "$url"
		fi
		;;
	esac
done <scripts/toolchain.sources

if [[ ! -x "$android_odin_arm32" ]]; then
	patch -d "$root/odin" -p1 --forward --batch <patches/odin-arm32-softfp.patch
	(
		cd "$root/odin"
		LLVM_CONFIG="${LLVM_CONFIG:-llvm-config}" CPPFLAGS='-DGIT_SHA="709b1cf"' ./build_odin.sh release
	)
fi

ccache_args=()
if command -v ccache >/dev/null 2>&1; then
	export CCACHE_DIR="$root/ccache"
	ccache_args=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi

jobs=${JOBS:-$(nproc)}
for abi in "${ANDROID_ABIS[@]}"; do
	build_dir="$root/build/$abi"
	runtime_dir="$root/runtime/$abi"
	rm -rf "$build_dir"
	mkdir -p "$runtime_dir"
	cmake -S scripts/android -B "$build_dir" -G Ninja \
		-DSOURCE_ROOT="$root/src" \
		-DPROJECT_ROOT="$PWD" \
		-DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
		-DANDROID_ABI="$abi" \
		-DANDROID_PLATFORM="android-$ANDROID_API" \
		-DANDROID_STL=c++_static \
		-DCMAKE_BUILD_TYPE=Release \
		"${ccache_args[@]}"
	cmake --build "$build_dir" --parallel "$jobs"

	rm -f "$runtime_dir/libc++_shared.so"
	cp -L "$build_dir/SDL/libSDL3.so" "$runtime_dir/libSDL3.so"
	cp -L "$build_dir/SDL_ttf/libSDL3_ttf.so" "$runtime_dir/libSDL3_ttf.so"
	cp -L "$build_dir/SDL_image/libSDL3_image.so" "$runtime_dir/libSDL3_image.so"
	cp -L "$build_dir/libnfs/lib/libnfs.so" "$runtime_dir/libnfs.so"
	"$android_strip" --strip-unneeded "$runtime_dir"/*.so
	cp -L "$build_dir/libclay.a" "$runtime_dir/libclay.a"
done

touch "$root/ready-$stamp"
printf 'Android TV native libraries built (%s)\n' "${ANDROID_ABIS[*]}"
