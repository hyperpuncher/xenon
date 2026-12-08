#!/usr/bin/env bash
set -euo pipefail

host_arch=$(uname -m)
default_arch=amd64
if [[ $host_arch == aarch64 ]]; then default_arch=arm64; fi
arch=${1:-$default_arch}
profile=${2:-dev}

odin_flags=(-vet -source-code-locations:filename)
native_link_flags=(-no-rpath)
cross_link_flags=()
case "$profile" in
dev)
	odin_flags+=(-debug)
	;;
release)
	odin_flags+=(-o:speed)
	native_link_flags+=(-extra-linker-flags:-s)
	cross_link_flags+=(-s)
	;;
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
	clay_dir=linux
	native_dir=linux-amd64
	;;
arm64)
	if [[ $host_arch == aarch64 && -z "${SYSROOT:-}" && -z "${ARM64_SYSROOT:-}" ]]; then
		clay_dir=linux-arm64
		native_dir=linux-arm64
	fi
	;;
*)
	echo "unsupported arch '$arch' (use amd64 or arm64)" >&2
	exit 2
	;;
esac

if [[ -n "${native_dir:-}" ]]; then
	bash scripts/build-clay.sh "build/$native_dir" "vendor/clay/$clay_dir/clay.a"
	out=build/$native_dir/$profile
	mkdir -p "$out"
	odin build src "${odin_flags[@]}" "${native_link_flags[@]}" -out:"$out/xenon"
	exit 0
fi

sysroot=$(realpath -m "${SYSROOT:-${ARM64_SYSROOT:-$HOME/.cache/arm64-sysroot}}")
[[ -f "$sysroot/usr/lib/libSDL3_ttf.so" ]] || {
	echo "missing arm64 sysroot at $sysroot (set SYSROOT or sync ~/.cache/arm64-sysroot)" >&2
	exit 1
}
out=build/linux-arm64/$profile
work=build/linux-arm64-obj
obj=$work/$profile
clay=vendor/clay/linux-arm64/clay.a
target=(--target=aarch64-unknown-linux-gnu --sysroot="$sysroot")
bash scripts/build-clay.sh "$work" "$clay" clang llvm-ar "${target[@]}"
rm -rf "$obj"
mkdir -p "$obj" "$out"
odin build src -target:linux_arm64 -use-single-module -build-mode:obj "${odin_flags[@]}" -out:"$obj/xenon.o"
clang "${target[@]}" -fuse-ld=lld "$obj"/*.o "$clay" \
	-L"$sysroot/opt/ffmpeg-amlogic/lib" -L"$sysroot/usr/lib" \
	-Wl,-rpath,/opt/ffmpeg-amlogic/lib "${cross_link_flags[@]}" \
	-lSDL3 -lSDL3_image -lSDL3_ttf -lturbojpeg -lnfs -lass -lmpv -lm \
	-o "$out/xenon"
