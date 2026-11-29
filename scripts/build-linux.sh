#!/usr/bin/env bash
set -euo pipefail

host_arch=$(uname -m)
default_arch=amd64
if [[ $host_arch == aarch64 ]]; then default_arch=arm64; fi
arch=${1:-$default_arch}
profile=${2:-dev}

odin_flags=(-vet -source-code-locations:filename)
case "$profile" in
dev) ;;
release) odin_flags+=(-o:speed) ;;
*)
	echo "unsupported profile '$profile' (use dev or release)" >&2
	exit 2
	;;
esac

case "$arch" in
amd64)
	[[ $host_arch == x86_64 ]] || {
		echo 'native x86_64 host required for amd64' >&2
		exit 1
	}
	native_dir=linux
	;;
arm64)
	if [[ $host_arch == aarch64 && -z "${SYSROOT:-}" && -z "${ARM64_SYSROOT:-}" ]]; then
		native_dir=linux-arm64
	fi
	;;
*)
	echo "unsupported arch '$arch' (use amd64 or arm64)" >&2
	exit 2
	;;
esac

if [[ -n "${native_dir:-}" ]]; then
	bash scripts/build-clay.sh "build/$native_dir" "vendor/clay/$native_dir/clay.a"
	mkdir -p "build/$native_dir"
	odin build src "${odin_flags[@]}" -no-rpath -extra-linker-flags:"-s" -out:"build/$native_dir/xenon"
	exit 0
fi

sysroot=$(realpath -m "${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}")
[[ -f "$sysroot/usr/lib/libSDL3_ttf.so" ]] || {
	echo "missing arm64 sysroot at $sysroot (set SYSROOT or sync ~/.cache/arm64-sysroot)" >&2
	exit 1
}
work=build/linux-arm64-obj
obj=$work/obj
clay=vendor/clay/linux-arm64/clay.a
target=(--target=aarch64-unknown-linux-gnu --sysroot="$sysroot")
bash scripts/build-clay.sh "$work" "$clay" clang llvm-ar "${target[@]}"
rm -rf "$obj"
mkdir -p "$obj" build/linux-arm64
odin build src -target:linux_arm64 -build-mode:obj "${odin_flags[@]}" -out:"$obj/xenon.o"
clang "${target[@]}" -fuse-ld=lld "$obj"/*.o "$clay" \
	-L"$sysroot/usr/lib" -Wl,--allow-shlib-undefined -s \
	-lSDL3 -lSDL3_image -lSDL3_ttf -lturbojpeg -lnfs -lass -lmpv -lm \
	-o build/linux-arm64/xenon
