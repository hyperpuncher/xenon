#!/usr/bin/env bash
set -euo pipefail

profile=${1:-dev}
device=${2:-tv-ssh}
package=build/webos/$profile/xenon.ipk
[[ -f "$package" ]] || {
	echo "no webOS artifact; run just build webos $profile first" >&2
	exit 1
}
# The stock installer loses the SSH exec channel after uploading via SFTP on this TV.
installer=node_modules/.bin/ares-install
[[ -x "$installer" ]] || {
	echo 'missing patched ares-install; run bun install --frozen-lockfile' >&2
	exit 1
}
id=$(jq -er .id app/webos/appinfo.json)
[[ $id =~ ^[a-zA-Z0-9.]+$ ]]
# Preserve a config from packages built before it was moved out of the app.
ares-shell -d "$device" -r "sh -ec '
	dir=/media/developer/xenon
	old=/media/developer/apps/usr/palm/applications/$id/library.json
	mkdir -p \"\$dir\"
	if [ ! -e \"\$dir/library.json\" ] && [ -f \"\$old\" ]; then
		umask 022
		cp \"\$old\" \"\$dir/library.json.new\"
		mv \"\$dir/library.json.new\" \"\$dir/library.json\"
	fi
'"
"$installer" -d "$device" "$package"
