#!/usr/bin/env bash
# Sourced from the project root. Use this project's Android SDK, NDK, and cache.
: "${ANDROID_SDK_DIR:=$HOME/.cache/android-sdk}"
: "${ANDROID_TOOLCHAIN:=$PWD/.cache/android-toolchain}"
ANDROID_SDK_DIR=$(realpath -m "$ANDROID_SDK_DIR")
ANDROID_TOOLCHAIN=$(realpath -m "$ANDROID_TOOLCHAIN")
ANDROID_NDK_VERSION=30.0.16248370
ANDROID_PLATFORM_VERSION=37.0
ANDROID_BUILD_TOOLS_VERSION=37.0.0
ANDROID_API=29
ANDROID_NDK="$ANDROID_SDK_DIR/ndk/$ANDROID_NDK_VERSION"
if [[ -n "${ANDROID_ABIS:-}" ]]; then
	read -r -a ANDROID_ABIS <<<"$ANDROID_ABIS"
else
	ANDROID_ABIS=(arm64-v8a armeabi-v7a)
fi

export ANDROID_SDK_DIR ANDROID_TOOLCHAIN ANDROID_NDK ANDROID_API
export ANDROID_NDK_VERSION ANDROID_PLATFORM_VERSION ANDROID_BUILD_TOOLS_VERSION
export ANDROID_HOME="$ANDROID_SDK_DIR"
unset ANDROID_SDK_ROOT
export ODIN_ANDROID_NDK="$ANDROID_NDK"

android_strip="$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip"
export android_strip

# Upstream Odin emits hard-float AAPCS32 HFA calling convention for linux_arm32,
# while Android armeabi-v7a uses softfp. Use the softfp-patched Odin for armeabi-v7a.
android_odin_arm32="${ANDROID_ODIN_ARM32:-$PWD/.cache/toolchain/odin/odin}"
if [[ ! -x "$android_odin_arm32" ]]; then
	android_odin_arm32="$ANDROID_TOOLCHAIN/odin/odin"
fi
export android_odin_arm32

android_odin_target_for_abi() {
	case "$1" in
	arm64-v8a) printf 'linux_arm64\n' ;;
	armeabi-v7a) printf 'linux_arm32\n' ;;
	*)
		printf 'unsupported Android ABI: %s\n' "$1" >&2
		return 1
		;;
	esac
}

android_odin_for_abi() {
	case "$1" in
	arm64-v8a)
		if command -v odin >/dev/null 2>&1; then
			printf 'odin\n'
		else
			printf '%s\n' "$android_odin_arm32"
		fi
		;;
	armeabi-v7a) printf '%s\n' "$android_odin_arm32" ;;
	*)
		printf 'unsupported Android ABI: %s\n' "$1" >&2
		return 1
		;;
	esac
}
