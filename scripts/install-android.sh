#!/usr/bin/env bash
set -euo pipefail
profile=${1:-dev}
device=${2:-}
apk="build/android/$profile/xenon.apk"
if [[ ! -f "$apk" ]]; then
	printf 'missing %s (run just build android %s first)\n' "$apk" "$profile" >&2
	exit 1
fi
adb_args=()
if [[ -n "$device" ]]; then
	adb_args=(-s "$device")
fi
adb "${adb_args[@]}" install -r "$apk"
