app_id := `jq -r .id app/webos/appinfo.json`

default:
	@just --list

[private]
_clay:
	bash scripts/build-clay.sh

fmt:
	odinfmt src -w
	odinfmt vendor/clay -w
	shfmt -w scripts packaging

check: _clay
	odin check src -vet
	odin check src/catalog -vet
	odin check src/probe -vet

# Build an artifact without accessing a device.
build platform="linux":
	#!/usr/bin/env bash
	set -euo pipefail
	case {{quote(platform)}} in
		linux) bash scripts/build-linux.sh ;;
		amd64|arm64) bash scripts/build-linux.sh {{quote(platform)}} ;;
		webos) bash scripts/build-webos.sh ;;
		*) echo 'expected linux, amd64, arm64, or webos' >&2; exit 2 ;;
	esac

# Build the optimized Linux release binary (used by PKGBUILD).
release platform="":
	bash scripts/build-linux.sh {{quote(platform)}} release

bundle: release
	#!/usr/bin/env bash
	set -euo pipefail
	arch=x64; bin=build/linux/xenon
	if [[ $(uname -m) == aarch64 ]]; then arch=arm64; bin=build/linux-arm64/xenon; fi
	sh packaging/linux/bundle.sh "build/release/xenon-linux-$arch.tar.zst" "$bin"

check-packaging:
	shellcheck packaging/linux/*.sh scripts/build-linux.sh scripts/install-odroid.sh
	shellcheck --shell=bash --exclude=SC2034,SC2154 packaging/aur/xenon-bin/PKGBUILD.in packaging/aur/xenon-git/PKGBUILD
	desktop-file-validate app/linux/xenon.desktop

# Install an existing artifact without rebuilding or launching it.
install platform device="":
	#!/usr/bin/env bash
	set -euo pipefail
	case {{quote(platform)}} in
		odroid) bash scripts/install-odroid.sh {{quote(device)}} ;;
		webos) bash scripts/install-webos.sh {{quote(device)}} ;;
		*) echo 'expected odroid or webos' >&2; exit 2 ;;
	esac

# Preview the mounted library. Does not access the TV.
dev root:
	just build
	build/linux/xenon {{quote(root)}}

# Save a PNG with the real offscreen UI. Does not access the TV.
snapshot root output:
	just build
	build/linux/xenon {{quote(root)}} --snapshot {{quote(output)}}

# Inspect server-generated NFO files without SDL or TV access.
catalog root:
	mkdir -p build
	odin run src/catalog -out:build/catalog -- {{quote(root)}}

test: _clay
	mkdir -p build
	odin test src -all-packages -vet -out:build/xenon-test -define:ODIN_TEST_THREADS=1
	odin test src/webos -vet -out:build/native-request-test -define:ODIN_TEST_THREADS=1
	bash scripts/test-reader.sh

# Read packets without a display or hardware decoder.
probe source position="0" audio="-1":
	mkdir -p build
	odin run src/probe -vet -out:build/probe -- {{quote(source)}} {{quote(position)}} {{quote(audio)}}

# Prepare the pinned webOS toolchain without accessing the TV.
setup-webos:
	bash scripts/setup-webos.sh
	bun install --frozen-lockfile

check-webos:
	bash -c 'source scripts/webos-env.sh; "$compiler" check src/webos -target:linux_arm32 -vet'

probe-webos:
	bash scripts/build-probe.sh

tv-run device="tv-ssh":
	ares-launch -d {{quote(device)}} {{app_id}}

tv-stop device="tv-ssh":
	-ares-launch -d {{quote(device)}} --close {{app_id}}
	ares-shell -d {{quote(device)}} -r 'for i in 1 2 3 4 5; do if ! pidof xenon >/dev/null; then exit 0; fi; sleep 1; done; exit 1'

# Launch the installed app and verify catalog refresh and artwork. Does not build or install.
tv-smoke device="tv-ssh":
	bash scripts/test-webos.sh {{quote(device)}}

tv-logs device="tv-ssh":
	@mkdir -p build
	@ares-pull -d {{quote(device)}} /tmp/xenon.log build >/dev/null
	@tail -n 100 build/xenon.log
