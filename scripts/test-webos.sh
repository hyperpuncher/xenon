#!/usr/bin/env bash
set -euo pipefail

device=$1
# Refuse to interrupt Xenon if it is already running. Discard stale test state.
ares-shell -d "$device" -r "sh -ec '
	if pidof xenon >/dev/null; then
		echo \"stop Xenon before running the smoke test\" >&2
		exit 1
	fi
	if [ -e /tmp/xenon-state.json ]; then : > /tmp/xenon-state.json; fi
'"
trap 'just tv-stop "$device" >/dev/null || exit 1' EXIT
just tv-run "$device"
state=$(timeout 15s ares-shell -d "$device" -r "sh -ec '
	for i in 1 2 3 4 5 6 7 8 9 10; do
		state=\$(cat /tmp/xenon-state.json 2>/dev/null || :)
		if [ -n \"\$state\" ] &&
		   grep -q \"library refresh .* ok=true\" /tmp/xenon.log &&
		   grep -q \"artwork upload_ms=\" /tmp/xenon.log; then
			printf \"%s\\n\" \"\$state\"
			exit 0
		fi
		sleep 1
	done
	echo \"library refresh or artwork upload timed out; run just tv-logs\" >&2
	exit 1
'")
jq -e '{library, items, notice, closed} | select(.library and .items > 0 and .notice == "" and .closed == false)' <<<"$state"
