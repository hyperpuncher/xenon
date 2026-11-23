export PATH := "node_modules/.bin:" + env_var("PATH")

app_id := `jq -r .id app/tv/appinfo.json`

default:
	@just --list

clay:
	mkdir -p build vendor/clay/linux
	cc -c src/native/clay.c -std=c11 -O2 -o build/clay.o
	ar rcs vendor/clay/linux/clay.a build/clay.o

fmt:
	odinfmt src -w
	odinfmt vendor/clay -w

check: clay
	odin check src -vet
	odin check src/catalog -vet
	odin check src/probe -vet

build: clay
	odin build src -vet -out:build/xenon

# cross-compile xenon for odroid-n2 (linux_arm64)
build-odroid:
	./scripts/build-odroid.sh

# deploy xenon + desktop entry + icon to odroid-n2
deploy-odroid target="odroid": build-odroid
	./scripts/deploy-odroid.sh {{quote(target)}}

# Preview the mounted library. Does not access the TV.
dev root:
	just build
	build/xenon {{quote(root)}}

# Save a PNG with the real offscreen UI. Does not access the TV.
snapshot root output:
	just build
	build/xenon {{quote(root)}} --snapshot {{quote(output)}}

# Inspect server-generated NFO files without SDL or TV access.
catalog root:
	mkdir -p build
	odin run src/catalog -out:build/catalog -- {{quote(root)}}

test:
	mkdir -p build
	odin test src -all-packages -vet -out:build/xenon-test -define:ODIN_TEST_THREADS=1
	odin test src/progress -vet -out:build/progress-test -define:ODIN_TEST_THREADS=1
	odin test src/tv -vet -out:build/native-request-test -define:ODIN_TEST_THREADS=1
	bash scripts/test-reader.sh

# Read packets without a display or hardware decoder.
probe source position="0" audio="-1":
	mkdir -p build
	odin run src/probe -vet -out:build/probe -- {{quote(source)}} {{quote(position)}} {{quote(audio)}}

# Build this project’s pinned webOS tools and libraries. Does not access the TV.
tv-setup:
	bun install --frozen-lockfile
	bash scripts/setup-toolchain.sh
	bash scripts/setup-platform.sh
	bash scripts/setup-nfs.sh
	bash scripts/setup-subtitles.sh

tv-check:
	bash -c 'source scripts/tv-env.sh; "$compiler" check src/tv -target:linux_arm32 -vet'

tv-probe:
	bash scripts/build-probe.sh

tv-build:
	bash scripts/build-tv.sh

# Build and install on the TV without launching the app.
tv-install device="tv-ssh": tv-build
	ares-install -d {{quote(device)}} build/org.hyperpuncher.xenon_0.1.0_arm.ipk

# Update only the executable after code changes. Use tv-install for assets or libraries.
tv-deploy device="tv-ssh": tv-build
	just tv-stop {{quote(device)}}
	ares-push -d {{quote(device)}} build/tv-app/xenon /media/developer/apps/usr/palm/applications/{{app_id}}/xenon
	ares-shell -d {{quote(device)}} -r 'chmod 755 /media/developer/apps/usr/palm/applications/{{app_id}}/xenon'

tv-run device="tv-ssh":
	ares-launch -d {{quote(device)}} {{app_id}}

tv-stop device="tv-ssh":
	-ares-launch -d {{quote(device)}} --close {{app_id}}
	ares-shell -d {{quote(device)}} -r 'for i in 1 2 3 4 5; do if ! pidof xenon >/dev/null; then exit 0; fi; sleep 1; done; exit 1'

tv-logs device="tv-ssh":
	@mkdir -p build
	@ares-pull -d {{quote(device)}} /tmp/xenon.log build >/dev/null
	@tail -n 100 build/xenon.log
