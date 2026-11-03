#!/usr/bin/env bash
# Reuse the already-built leantube toolchain without modifying it.
export PATH="$PWD/../leantube/node_modules/.bin:$PATH"
: "${WEBOS_TOOLCHAIN:=$PWD/../leantube/.cache/toolchain}"
WEBOS_TOOLCHAIN=$(realpath "$WEBOS_TOOLCHAIN")
sdk="$WEBOS_TOOLCHAIN/sdk"
platform="$WEBOS_TOOLCHAIN/platform"
compiler="$WEBOS_TOOLCHAIN/odin/odin"
cc="$sdk/bin/arm-webos-linux-gnueabi-gcc"
cxx="$sdk/bin/arm-webos-linux-gnueabi-g++"
sysroot="$sdk/arm-webos-linux-gnueabi/sysroot"
ffmpeg="$PWD/.cache/subtitles/ffmpeg"
cpu=(-march=armv7-a -mfpu=neon -mfloat-abi=softfp)
