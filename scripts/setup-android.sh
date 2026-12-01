#!/usr/bin/env bash
set -euo pipefail
for tool in android curl tar unzip sha256sum cmake ninja; do
	command -v "$tool" >/dev/null || {
		printf 'missing Android setup tool: %s\n' "$tool" >&2
		exit 1
	}
done

source scripts/android-env.sh
root="$ANDROID_TOOLCHAIN"
stamp=$(sha256sum "$0" scripts/android-env.sh scripts/android/CMakeLists.txt scripts/toolchain.sources patches/odin-arm32-softfp.patch | sha256sum | cut -d' ' -f1)
if [[ -f "$root/ready-$stamp" && -x "$android_odin_arm32" ]]; then exit 0; fi

# Install required Android SDK platform, build-tools, and NDK if missing.
mkdir -p "$ANDROID_SDK_DIR"
missing_pkgs=()
[[ -d "$ANDROID_SDK_DIR/platforms/android-36" ]] || missing_pkgs+=("platforms/android-36")
[[ -d "$ANDROID_SDK_DIR/build-tools/36.0.0" ]] || missing_pkgs+=("build-tools/36.0.0")
[[ -d "$ANDROID_NDK" ]] || missing_pkgs+=("ndk/$ANDROID_NDK_VERSION")
if ((${#missing_pkgs[@]} > 0)); then
	yes | android --sdk="$ANDROID_SDK_DIR" sdk install "${missing_pkgs[@]}"
fi

mkdir -p "$root/downloads" "$root/src"

# Download and verify Gradle.
gradle_zip="$root/downloads/gradle-${ANDROID_GRADLE_VERSION}-bin.zip"
if [[ ! -f "$gradle_zip" ]]; then
	curl -fL --retry 3 "https://services.gradle.org/distributions/gradle-${ANDROID_GRADLE_VERSION}-bin.zip" -o "$gradle_zip.part"
	printf '%s  %s\n' "$ANDROID_GRADLE_SHA256" "$gradle_zip.part" | sha256sum -c -
	mv "$gradle_zip.part" "$gradle_zip"
else
	printf '%s  %s\n' "$ANDROID_GRADLE_SHA256" "$gradle_zip" | sha256sum -c -
fi
if [[ ! -x "$android_gradle" ]]; then
	mkdir -p "$root/gradle"
	unzip -qo "$gradle_zip" -d "$root/gradle"
fi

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

jobs=${JOBS:-$(nproc)}
for abi in "${ANDROID_ABIS[@]}"; do
	build_dir="$root/build/$abi"
	runtime_dir="$root/runtime/$abi"
	mkdir -p "$runtime_dir"
	cmake -S scripts/android -B "$build_dir" -G Ninja \
		-DSOURCE_ROOT="$root/src" \
		-DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
		-DANDROID_ABI="$abi" \
		-DANDROID_PLATFORM="android-$ANDROID_API" \
		-DANDROID_STL=c++_shared \
		-DCMAKE_BUILD_TYPE=Release
	cmake --build "$build_dir" --parallel "$jobs"

	cp -L "$build_dir/SDL/libSDL3.so" "$runtime_dir/libSDL3.so"
	cp -L "$build_dir/SDL_ttf/libSDL3_ttf.so" "$runtime_dir/libSDL3_ttf.so"
	cp -L "$build_dir/SDL_image/libSDL3_image.so" "$runtime_dir/libSDL3_image.so"
	cp -L "$build_dir/libnfs/lib/libnfs.so" "$runtime_dir/libnfs.so"
	cp -L "$(android_stl_for_abi "$abi")" "$runtime_dir/libc++_shared.so"
	"$android_strip" --strip-unneeded "$runtime_dir"/*.so
done

touch "$root/ready-$stamp"
printf 'Android TV native libraries built (%s)\n' "${ANDROID_ABIS[*]}"
