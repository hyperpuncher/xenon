#!/usr/bin/env bash
set -euo pipefail
profile=${1:-dev}
case "$profile" in
dev)
	odin_flags=(-debug)
	gradle_task=assembleDebug
	apk_rel=outputs/apk/debug/app-debug.apk
	;;
release)
	odin_flags=(-o:speed)
	gradle_task=assembleRelease
	apk_rel=outputs/apk/release/app-release.apk
	;;
*)
	echo 'expected dev or release' >&2
	exit 2
	;;
esac

if ! command -v gradle >/dev/null 2>&1; then
	printf 'missing gradle; install Gradle 9.9+ first\n' >&2
	exit 1
fi

bash scripts/setup-android.sh
source scripts/android-env.sh

app_version=$(jq -r .version app/webos/appinfo.json)
IFS=. read -r ver_major ver_minor ver_patch <<<"$app_version"
app_version_code=$((10#$ver_major * 10000 + 10#$ver_minor * 100 + 10#$ver_patch))

out="$PWD/build/android/$profile"
work="$PWD/build/android-obj/$profile"
jni_root="$work/jniLibs"
gradle_build="$work/gradle"
mkdir -p "$out" "$jni_root"

# Remove ABI directories not requested in ANDROID_ABIS without wiping unchanged libs.
for existing in "$jni_root"/*; do
	[[ -d "$existing" ]] || continue
	name=${existing##*/}
	if [[ " ${ANDROID_ABIS[*]} " != *" $name "* ]]; then
		rm -rf "$existing"
	fi
done

build_abi() {
	local abi=$1
	local jnilibs="$jni_root/$abi"
	local runtime_dir="$ANDROID_TOOLCHAIN/runtime/$abi"
	local odin_target odin_bin
	odin_target=$(android_odin_target_for_abi "$abi")
	odin_bin=$(android_odin_for_abi "$abi")
	mkdir -p "$jnilibs"

	local abi_odin_flags=("${odin_flags[@]}")
	# LLVM's ARM32 backend hits an llvm::Align assertion under -o:speed/-o:size.
	if [[ "$profile" == release && "$odin_target" == linux_arm32 ]]; then
		abi_odin_flags=(-o:minimal)
	fi

	"$odin_bin" build src -target:"$odin_target" -subtarget:android -minimum-os-version:"$ANDROID_API" \
		-build-mode:shared -no-entry-point \
		"${abi_odin_flags[@]}" -source-code-locations:filename -vet \
		-extra-linker-flags:"-L$runtime_dir -lSDL3 -lSDL3_ttf -lSDL3_image -lnfs -llog -landroid" \
		-out:"$jnilibs/libmain.so"

	if [[ "$profile" == release ]]; then
		"$android_strip" --strip-unneeded "$jnilibs/libmain.so"
	fi

	rm -f "$jnilibs/libc++_shared.so"
	cp -L -u "$runtime_dir"/*.so "$jnilibs/"
}

pids=()
for abi in "${ANDROID_ABIS[@]}"; do
	build_abi "$abi" &
	pids+=("$!")
done
for pid in "${pids[@]}"; do
	wait "$pid"
done

assets_dir="$work/assets"
mkdir -p "$assets_dir"
cp -u app/fonts/Rubik-Medium.ttf "$assets_dir/Rubik-Medium.ttf"
cp -u app/fonts/Rubik-MediumItalic.ttf "$assets_dir/Rubik-MediumItalic.ttf"

gradle -p app/android "$gradle_task" \
	-PsdlJavaDir="$ANDROID_TOOLCHAIN/src/SDL/android-project/app/src/main/java" \
	-PjniLibsDir="$jni_root" \
	-PassetsDir="$assets_dir" \
	-PxenonBuildDir="$gradle_build" \
	-PappVersionName="$app_version" \
	-PappVersionCode="$app_version_code"

cp "$gradle_build/$apk_rel" "$out/xenon.apk"
printf 'built %s\n' "$out/xenon.apk"
