#!/usr/bin/env bash
set -euo pipefail

device=${1:-odroid}
out=build/odroid
[[ -x "$out/bin/xenon" && -f "$out/lib/xenon/libmpv.so.2" ]] || {
	echo 'incomplete ODROID artifact; run just build odroid first' >&2
	exit 1
}
ssh "$device" 'mkdir -p ~/.local/bin ~/.local/lib/xenon ~/.local/share'
scp -q "$out/lib/xenon/libmpv.so.2" "$device:~/.local/lib/xenon/libmpv.so.2.new"
scp -q "$out/bin/xenon" "$device:~/.local/bin/xenon.new"
tar -C "$out/share" -cf - . | ssh "$device" 'tar -xf - -C "$HOME/.local/share"'
ssh "$device" '
	set -e
	chmod 755 ~/.local/bin/xenon.new
	mv -f ~/.local/lib/xenon/libmpv.so.2.new ~/.local/lib/xenon/libmpv.so.2
	mv -f ~/.local/bin/xenon.new ~/.local/bin/xenon
'
