#!/usr/bin/env bash
set -euo pipefail

host_arch=$(uname -m)
default_arch=amd64
if [[ $host_arch == aarch64 ]]; then default_arch=arm64; fi
arch=${1:-$default_arch}

case "$arch" in
	amd64)
		[[ $host_arch == x86_64 ]] || { echo 'native x86_64 host required for amd64' >&2; exit 1; }
		bash scripts/build-clay.sh build/linux vendor/clay/linux/clay.a
		mkdir -p build/linux
		odin build src -vet -o:speed -source-code-locations:filename -no-rpath -extra-linker-flags:"-s" -out:build/linux/xenon
		;;
	arm64)
		if [[ $host_arch == aarch64 && -z "${SYSROOT:-}" && -z "${ARM64_SYSROOT:-}" ]]; then
			bash scripts/build-clay.sh build/linux-arm64 vendor/clay/linux-arm64/clay.a
			mkdir -p build/linux-arm64
			odin build src -vet -target:linux_arm64 -o:speed -source-code-locations:filename -no-rpath -extra-linker-flags:"-s" -out:build/linux-arm64/xenon
			exit 0
		fi
		sysroot=$(realpath -m "${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}")
		[[ -f "$sysroot/usr/lib/libSDL3_ttf.so" ]] || {
			echo "missing arm64 sysroot at $sysroot (set SYSROOT or sync ~/.cache/arm64-sysroot)" >&2
			exit 1
		}
		work=build/linux-arm64-obj
		clay=vendor/clay/linux-arm64/clay.a
		target=(--target=aarch64-unknown-linux-gnu --sysroot="$sysroot")
		bash scripts/build-clay.sh "$work" "$clay" clang llvm-ar "${target[@]}"
		mkdir -p build/linux-arm64
		odin build src -vet -target:linux_arm64 -use-single-module -build-mode:obj -o:speed -source-code-locations:filename -out:"$work/xenon.o"
		clang "${target[@]}" -fuse-ld=lld "$work/xenon.o" "$clay" \
			-L"$sysroot/usr/lib" -Wl,--allow-shlib-undefined -s \
			-lSDL3 -lSDL3_image -lSDL3_ttf -lturbojpeg -lnfs -lass -lmpv -lm \
			-o build/linux-arm64/xenon
		;;
	*)
		echo "unsupported arch '$arch' (use amd64 or arm64)" >&2
		exit 2
		;;
esac
