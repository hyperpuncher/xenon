#!/usr/bin/env bash
set -euo pipefail

build_dir=${1:-build/linux}
native=linux
if [[ $(uname -m) == aarch64 ]]; then native=linux-arm64; fi
archive=${2:-vendor/clay/$native/clay.a}
compiler=${3:-cc}
archiver=${4:-ar}
shift $(($# < 4 ? $# : 4))
object=$build_dir/clay.o
inputs=$(sha256sum "$0" src/native/clay.c vendor/clay/clay.h)
key=$(printf '%s\n' "$inputs" "$(command -v "$compiler")" "$("$compiler" --version)" "$archiver" "$@" | sha256sum)
mkdir -p "$build_dir" "$(dirname "$archive")"
if [[ -f "$archive" && -f "$archive.key" && $(<"$archive.key") == "$key" ]]; then exit 0; fi
extra_flags=(-fPIC -O3)
if [[ $# -eq 0 && $(uname -m) == x86_64 ]]; then extra_flags+=(-march=x86-64 -mtune=generic); fi
"$compiler" "${extra_flags[@]}" "$@" -c src/native/clay.c -std=c11 -o "$object"
"$archiver" rcs "$archive" "$object"
printf '%s\n' "$key" >"$archive.key"
