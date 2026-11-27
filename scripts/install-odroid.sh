#!/usr/bin/env bash
set -euo pipefail

device=${1:-odroid}
out=build/odroid
[[ -x "$out/bin/xenon" ]] || {
	echo 'no ODROID artifact; run just build odroid first' >&2
	exit 1
}
ssh "$device" 'mkdir -p ~/.local/bin ~/.local/share'
tar -C "$out/share" -cf - . | ssh "$device" 'tar -xf - -C "$HOME/.local/share"'
scp -q "$out/bin/xenon" "$device:~/.local/bin/xenon.new"
ssh "$device" 'chmod 755 ~/.local/bin/xenon.new && mv -f ~/.local/bin/xenon.new ~/.local/bin/xenon'
