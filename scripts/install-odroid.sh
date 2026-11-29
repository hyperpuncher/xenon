#!/usr/bin/env bash
set -euo pipefail

device=${1:-odroid}
bin=build/linux-arm64/xenon
[[ -x "$bin" ]] || {
	echo 'missing arm64 binary; run just build arm64 first' >&2
	exit 1
}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
sh packaging/linux/install.sh "$stage" xenon "$bin"
rsync -a "$stage/usr/" "$device:.local/"
