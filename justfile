set shell := ["bash", "-euo", "pipefail", "-c"]
set script-interpreter := ["bash", "-euo", "pipefail"]
set lazy

linux_arch := if arch() == "aarch64" { "arm64" } else if arch() == "x86_64" { "amd64" } else { error("unsupported arch: " + arch()) }
pkg_arch := if arch() == "x86_64" { "x64" } else if arch() == "aarch64" { "arm64" } else { error("unsupported arch: " + arch()) }
app_id := `jq -r .id app/webos/appinfo.json`
vet_flags := "-vet -vet-cast -vet-style -vet-semicolon -vet-tabs -vet-atomic-access"
project_packages := "browser,cache,library,main,nfs,playback,player,preferences,progress,remote,storage,subtitles"

default:
	@just --list

# Build the local Clay static archive when clay.h changes.
[group('build')]
clay:
	bash scripts/build-clay.sh

[group('dev')]
fmt:
	odinfmt src -w
	odinfmt vendor/clay -w
	shfmt -w scripts packaging

[group('dev')]
check: clay
	odin check src {{vet_flags}} -vet-packages:{{project_packages}}
	odin check src/catalog {{vet_flags}}
	odin check src/probe {{vet_flags}}

# Build an artifact without accessing a device.
[group('build')]
[arg('platform', pattern='linux|amd64|arm64|webos|android')]
[arg('profile', pattern='dev|release')]
[script]
build platform="linux" profile="dev":
	case {{quote(platform)}} in
		linux) bash scripts/build-linux.sh '' {{quote(profile)}} ;;
		amd64|arm64) bash scripts/build-linux.sh {{quote(platform)}} {{quote(profile)}} ;;
		webos) bash scripts/build-webos.sh {{quote(profile)}} ;;
		android) bash scripts/build-android.sh {{quote(profile)}} ;;
	esac

[group('build')]
bundle: (build "linux" "release")
	sh packaging/linux/bundle.sh build/release/xenon-linux-{{pkg_arch}}.tar.zst

[group('dev')]
check-packaging:
	shellcheck -x packaging/linux/*.sh scripts/build-linux.sh scripts/install-odroid.sh scripts/android-env.sh scripts/setup-android.sh scripts/build-android.sh scripts/install-android.sh
	shellcheck --shell=bash --exclude=SC2034,SC2154 packaging/aur/xenon-bin/PKGBUILD.in packaging/aur/xenon-git/PKGBUILD
	desktop-file-validate app/linux/xenon.desktop

# Install an existing artifact without rebuilding or launching it.
[group('device')]
[arg('platform', pattern='odroid|webos|android')]
[arg('profile', pattern='dev|release')]
[script]
install platform profile="dev" device="":
	case {{quote(platform)}} in
		odroid) bash scripts/install-odroid.sh {{quote(profile)}} {{quote(device)}} ;;
		webos) bash scripts/install-webos.sh {{quote(profile)}} {{quote(device)}} ;;
		android) bash scripts/install-android.sh {{quote(profile)}} {{quote(device)}} ;;
	esac

# Preview the mounted library. Does not access the TV.
[group('dev')]
dev root: build
	build/linux-{{linux_arch}}/dev/xenon {{quote(root)}}

# Save a PNG with the real offscreen UI. Does not access the TV.
[group('dev')]
snapshot root output: build
	build/linux-{{linux_arch}}/dev/xenon {{quote(root)}} --snapshot {{quote(output)}}

# Inspect server-generated NFO files without SDL or TV access.
[group('dev')]
catalog root:
	mkdir -p build
	odin run src/catalog -out:build/catalog -- {{quote(root)}}

[group('dev')]
test: clay
	mkdir -p build
	odin test src -all-packages {{vet_flags}} -vet-packages:{{project_packages}} -out:build/xenon-test -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
	odin test src/webos {{vet_flags}} -out:build/native-request-test -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true
	bash scripts/test-reader.sh

# Read packets without a display or hardware decoder.
[group('dev')]
probe source position="0" audio="-1":
	mkdir -p build
	odin run src/probe -vet -out:build/probe -- {{quote(source)}} {{quote(position)}} {{quote(audio)}}

# Prepare the pinned webOS toolchain without accessing the TV.
[group('webos')]
setup-webos:
	bash scripts/setup-webos.sh
	bun install --frozen-lockfile

[group('webos')]
check-webos:
	bash -c 'source scripts/webos-env.sh; "$compiler" check src/webos -target:linux_arm32 -vet'

[group('webos')]
probe-webos:
	bash scripts/build-probe.sh

[group('webos')]
tv-run device="tv-ssh":
	ares-launch -d {{quote(device)}} {{app_id}}

[group('webos')]
tv-stop device="tv-ssh":
	-ares-launch -d {{quote(device)}} --close {{app_id}}
	ares-shell -d {{quote(device)}} -r 'for i in 1 2 3 4 5; do if ! pidof xenon >/dev/null; then exit 0; fi; sleep 1; done; exit 1'

# Launch the installed app and verify catalog refresh and artwork. Does not build or install.
[group('webos')]
tv-smoke device="tv-ssh":
	bash scripts/test-webos.sh {{quote(device)}}

[group('webos')]
tv-logs device="tv-ssh":
	@mkdir -p build
	@ares-pull -d {{quote(device)}} /tmp/xenon.log build >/dev/null
	@tail -n 100 build/xenon.log

# Prepare the pinned Android TV toolchain and native libraries.
[group('android')]
setup-android:
	bash scripts/setup-android.sh

[group('android')]
check-android:
	bash -c 'source scripts/android-env.sh; for t in linux_arm64 linux_arm32; do odin check src -target:"$t" -subtarget:android -minimum-os-version:"$ANDROID_API" -no-entry-point {{vet_flags}} -vet-packages:{{project_packages}}; done'

[group('android')]
[script]
android-run device="":
	adb_args=()
	if [[ -n {{quote(device)}} ]]; then adb_args=(-s {{quote(device)}}); fi
	adb "${adb_args[@]}" shell am start -n org.hyperpuncher.xenon/.XenonActivity

[group('android')]
[script]
android-logs device="":
	adb_args=()
	if [[ -n {{quote(device)}} ]]; then adb_args=(-s {{quote(device)}}); fi
	adb "${adb_args[@]}" logcat -d -s xenon SDL ExoPlayerImpl AndroidRuntime | tail -n 120
