#!/bin/sh
set -eu
# Run from the source tree or extracted Linux archive.
dest=${1:?package root required}
package=${2:-xenon}
arch=amd64
if [ "$(uname -m)" = "aarch64" ]; then arch=arm64; fi
bin=${3:-build/linux-$arch/release/xenon}
install -Dm755 "$bin" "$dest/usr/bin/xenon"
install -Dm644 app/linux/xenon.desktop "$dest/usr/share/applications/xenon.desktop"
install -Dm644 app/icon.svg "$dest/usr/share/icons/hicolor/scalable/apps/xenon.svg"
licenses="$dest/usr/share/licenses/$package"
install -Dm644 app/fonts/Rubik-OFL.txt "$licenses/Rubik.txt"
install -Dm644 app/fonts/OFL.txt "$licenses/Geist.txt"
install -Dm644 app/icons/LICENSE "$licenses/Lucide.txt"
install -Dm644 vendor/clay/LICENSE.md "$licenses/Clay.txt"
