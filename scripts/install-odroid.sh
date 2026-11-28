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
ssh "$device" 'mkdir -p ~/.local/bin ~/.local/share'
scp -q "$stage/usr/bin/xenon" "$device:~/.local/bin/xenon.new"
tar -C "$stage/usr/share" -cf - . | ssh "$device" 'tar -xf - -C "$HOME/.local/share"'
ssh "$device" '
	set -e
	chmod 755 ~/.local/bin/xenon.new
	mv -f ~/.local/bin/xenon.new ~/.local/bin/xenon
	rm -f ~/.local/lib/xenon/libmpv.so.2
'
