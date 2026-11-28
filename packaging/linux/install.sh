#!/bin/sh
set -eu
# Run from the source tree or extracted Linux archive.
dest=${1:?package root required}
package=${2:-xenon}
if [ -n "${3:-}" ]; then
	bin=$3
elif [ -f build/linux/xenon ]; then
	bin=build/linux/xenon
else
	bin=build/linux-arm64/xenon
fi
install -Dm755 "$bin" "$dest/usr/bin/xenon"
install -Dm644 app/linux/xenon.desktop "$dest/usr/share/applications/xenon.desktop"
install -Dm644 app/icon.svg "$dest/usr/share/icons/hicolor/scalable/apps/xenon.svg"
licenses="$dest/usr/share/licenses/$package"
install -Dm644 app/fonts/Rubik-OFL.txt "$licenses/Rubik.txt"
install -Dm644 app/fonts/OFL.txt "$licenses/Geist.txt"
install -Dm644 app/icons/LICENSE "$licenses/Lucide.txt"
install -Dm644 vendor/clay/LICENSE.md "$licenses/Clay.txt"
