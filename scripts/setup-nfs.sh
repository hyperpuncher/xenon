#!/usr/bin/env bash
set -euo pipefail
source scripts/tv-env.sh
revision=affe4c88829cd07bba082fe544df05d89c770d49
source_dir="$PWD/.cache/libnfs"
build_dir="$WEBOS_TOOLCHAIN/build/libnfs"
if [[ ! -d "$source_dir/.git" ]]; then
	git clone --depth=1 --single-branch --no-tags https://github.com/sahlberg/libnfs.git "$source_dir"
	git -C "$source_dir" fetch --depth=1 origin "$revision"
	git -C "$source_dir" checkout --detach "$revision"
fi
[[ $(git -C "$source_dir" rev-parse HEAD) == "$revision" ]] || {
	printf 'unexpected libnfs revision\n' >&2
	exit 1
}
cmake -S "$source_dir" -B "$build_dir" \
	-DCMAKE_TOOLCHAIN_FILE="$sdk/share/buildroot/toolchainfile.cmake" \
	-DCMAKE_INSTALL_PREFIX="$PWD/.cache/nfs" -DCMAKE_INSTALL_LIBDIR=lib \
	-DCMAKE_C_FLAGS="-march=armv7-a -mfpu=neon -mfloat-abi=softfp" \
	-DBUILD_SHARED_LIBS=ON -DENABLE_TLS=OFF -DENABLE_KRB5=OFF -DENABLE_RDMA=OFF \
	-DENABLE_TESTS=OFF -DENABLE_UTILS=OFF -DENABLE_EXAMPLES=OFF -DENABLE_DOCUMENTATION=OFF
cmake --build "$build_dir" -j "$(getconf _NPROCESSORS_ONLN)"
cmake --install "$build_dir"
