#!/bin/sh
set -eu
out=${1:?output .tar.zst path required}
bin=${2:-build/linux/xenon}
mkdir -p "$(dirname "$out")"
tar --zstd -cf "$out" \
	"$bin" \
	app/linux/xenon.desktop \
	app/icon.svg \
	packaging/linux/install.sh \
	app/fonts/Rubik-OFL.txt \
	app/fonts/OFL.txt \
	app/icons/LICENSE \
	vendor/clay/LICENSE.md
