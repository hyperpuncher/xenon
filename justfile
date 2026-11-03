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
	bash -c 'source scripts/tv-env.sh; ares-install -d "$1" build/org.hyperpuncher.xenon_0.1.0_arm.ipk' -- {{quote(device)}}
