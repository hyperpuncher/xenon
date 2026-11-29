#!/bin/sh
set -eu
out=${1:?output .tar.zst path required}
arch=amd64
if [ "$(uname -m)" = "aarch64" ]; then arch=arm64; fi
bin=build/linux-$arch/release/xenon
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
