#!/usr/bin/env bash
set -euo pipefail
source scripts/webos-env.sh
source_dir="$WEBOS_TOOLCHAIN/src/libnfs"
build_dir="$WEBOS_TOOLCHAIN/build/nfs"
stamp=$(sha256sum "$0" scripts/toolchain.sources scripts/webos-env.sh | sha256sum | cut -d' ' -f1)
if [[ -f "$build_dir/ready-$stamp" && -e "$nfs/lib/libnfs.so" ]]; then exit 0; fi
cmake -S "$source_dir" -B "$build_dir" \
	-DCMAKE_TOOLCHAIN_FILE="$sdk/share/buildroot/toolchainfile.cmake" \
	-DCMAKE_INSTALL_PREFIX="$nfs" -DCMAKE_INSTALL_LIBDIR=lib \
	-DCMAKE_C_FLAGS="${cpu[*]}" \
	-DBUILD_SHARED_LIBS=ON -DENABLE_TLS=OFF -DENABLE_KRB5=OFF -DENABLE_RDMA=OFF \
	-DENABLE_TESTS=OFF -DENABLE_UTILS=OFF -DENABLE_EXAMPLES=OFF -DENABLE_DOCUMENTATION=OFF
cmake --build "$build_dir" -j "${JOBS:-4}"
cmake --install "$build_dir"
touch "$build_dir/ready-$stamp"
