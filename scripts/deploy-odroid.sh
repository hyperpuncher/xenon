#!/usr/bin/env bash
set -euo pipefail

target="${1:-odroid}"

if [ ! -f build/xenon-arm64 ]; then
	echo "error: build/xenon-arm64 not found; run 'just build-odroid' first" >&2
	exit 1
fi

ssh "$target" 'mkdir -p ~/.local/bin ~/.local/share/applications ~/.local/share/icons/hicolor/scalable/apps ~/.local/share/fonts ~/.config/xenon'
scp -q build/xenon-arm64 "$target:~/.local/bin/xenon.new"
scp -q app/linux/xenon.svg "$target:~/.local/share/icons/hicolor/scalable/apps/xenon.svg"
scp -q app/linux/xenon.desktop "$target:~/.local/share/applications/xenon.desktop"
scp -q app/fonts/Rubik-Medium.ttf "$target:~/.local/share/fonts/Rubik-Medium.ttf"
if [ -f app/tv/library.json ]; then
	ssh "$target" '[ -f ~/.config/xenon/library.json ]' || scp -q app/tv/library.json "$target:~/.config/xenon/library.json"
fi
ssh "$target" 'chmod 755 ~/.local/bin/xenon.new && mv -f ~/.local/bin/xenon.new ~/.local/bin/xenon'
echo "deployed ~/.local/bin/xenon to $target"
