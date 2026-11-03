#!/usr/bin/env bash
# Sourced from the project root. Use this project's webOS tools and cache.
export PATH="$PWD/node_modules/.bin:$PATH"
: "${WEBOS_TOOLCHAIN:=$PWD/.cache/toolchain}"
WEBOS_TOOLCHAIN=$(realpath -m "$WEBOS_TOOLCHAIN")
export WEBOS_TOOLCHAIN
sdk="$WEBOS_TOOLCHAIN/sdk"
platform="$WEBOS_TOOLCHAIN/platform"
compiler="$WEBOS_TOOLCHAIN/odin/odin"
cc="$sdk/bin/arm-webos-linux-gnueabi-gcc"
cxx="$sdk/bin/arm-webos-linux-gnueabi-g++"
sysroot="$sdk/arm-webos-linux-gnueabi/sysroot"
ffmpeg="$WEBOS_TOOLCHAIN/subtitles/ffmpeg"
cpu=(-march=armv7-a -mfpu=neon -mfloat-abi=softfp)
