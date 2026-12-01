#!/usr/bin/env bash
# Sourced from the project root. Use this project's Android SDK, NDK, and cache.
: "${ANDROID_SDK_DIR:=$HOME/.cache/android-sdk}"
: "${ANDROID_TOOLCHAIN:=$PWD/.cache/android-toolchain}"
ANDROID_SDK_DIR=$(realpath -m "$ANDROID_SDK_DIR")
ANDROID_TOOLCHAIN=$(realpath -m "$ANDROID_TOOLCHAIN")
ANDROID_NDK_VERSION=29.0.14206865
ANDROID_API=29
ANDROID_NDK="$ANDROID_SDK_DIR/ndk/$ANDROID_NDK_VERSION"
ANDROID_GRADLE_VERSION=9.3.1
ANDROID_GRADLE_SHA256=b266d5ff6b90eada6dc3b20cb090e3731302e553a27c5d3e4df1f0d76beaff06
if [[ -n "${ANDROID_ABIS:-}" ]]; then
	read -r -a ANDROID_ABIS <<<"$ANDROID_ABIS"
else
	ANDROID_ABIS=(arm64-v8a armeabi-v7a)
fi

export ANDROID_SDK_DIR ANDROID_TOOLCHAIN ANDROID_NDK ANDROID_API
export ANDROID_HOME="$ANDROID_SDK_DIR"
export ANDROID_SDK_ROOT="$ANDROID_SDK_DIR"
export ODIN_ANDROID_NDK="$ANDROID_NDK"

if [[ -z "${JAVA_HOME:-}" && -d /usr/lib/jvm/java-25-openjdk ]]; then
	export JAVA_HOME=/usr/lib/jvm/java-25-openjdk
fi

ndk_bin="$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
ndk_sysroot="$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
android_ar="$ndk_bin/llvm-ar"
android_strip="$ndk_bin/llvm-strip"
android_gradle="$ANDROID_TOOLCHAIN/gradle/gradle-${ANDROID_GRADLE_VERSION}/bin/gradle"

android_cc_for_abi() {
	case "$1" in
	arm64-v8a) printf '%s\n' "$ndk_bin/aarch64-linux-android${ANDROID_API}-clang" ;;
	armeabi-v7a) printf '%s\n' "$ndk_bin/armv7a-linux-androideabi${ANDROID_API}-clang" ;;
	*)
		printf 'unsupported Android ABI: %s\n' "$1" >&2
		return 1
		;;
	esac
}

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

android_stl_for_abi() {
	case "$1" in
	arm64-v8a) printf '%s\n' "$ndk_sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" ;;
	armeabi-v7a) printf '%s\n' "$ndk_sysroot/usr/lib/arm-linux-androideabi/libc++_shared.so" ;;
	*)
		printf 'unsupported Android ABI: %s\n' "$1" >&2
		return 1
		;;
	esac
}

# Upstream Odin emits hard-float AAPCS32 HFA calling convention for linux_arm32,
# while Android armeabi-v7a uses softfp. Use the softfp-patched Odin for armeabi-v7a.
android_odin_arm32="${ANDROID_ODIN_ARM32:-$PWD/.cache/toolchain/odin/odin}"
if [[ ! -x "$android_odin_arm32" ]]; then
	android_odin_arm32="$ANDROID_TOOLCHAIN/odin/odin"
fi

android_odin_for_abi() {
	case "$1" in
	arm64-v8a) printf 'odin\n' ;;
	armeabi-v7a) printf '%s\n' "$android_odin_arm32" ;;
	*)
		printf 'unsupported Android ABI: %s\n' "$1" >&2
		return 1
		;;
	esac
}
