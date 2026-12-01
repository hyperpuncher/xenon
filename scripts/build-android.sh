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
	apk_rel=outputs/apk/release/app-release-unsigned.apk
	;;
*)
	echo 'expected dev or release' >&2
	exit 2
	;;
esac

bash scripts/setup-android.sh
source scripts/android-env.sh

out="$PWD/build/android/$profile"
work="$PWD/build/android-obj/$profile"
gradle_build="$work/gradle"
mkdir -p "$out" "$work"

build_abi() {
	local abi=$1
	local abi_work="$work/$abi"
	local jnilibs="$work/jniLibs/$abi"
	local runtime_dir="$ANDROID_TOOLCHAIN/runtime/$abi"
	local cc odin_target odin_bin
	cc=$(android_cc_for_abi "$abi")
	odin_target=$(android_odin_target_for_abi "$abi")
	odin_bin=$(android_odin_for_abi "$abi")
	mkdir -p "$abi_work" "$jnilibs"

	bash scripts/build-clay.sh "$abi_work" "$abi_work/clay.a" "$cc" "$android_ar" -fPIC

	local abi_odin_flags=("${odin_flags[@]}")
	# LLVM's ARM32 backend hits an llvm::Align assertion under -o:speed/-o:size.
	if [[ "$profile" == release && "$odin_target" == linux_arm32 ]]; then
		abi_odin_flags=(-o:minimal)
	fi

	"$odin_bin" build src -target:"$odin_target" -subtarget:android -minimum-os-version:"$ANDROID_API" \
		-no-entry-point -build-mode:obj -use-single-module \
		-out:"$abi_work/xenon.o" "${abi_odin_flags[@]}" -source-code-locations:filename -vet

	"$cc" -shared -fPIC "$abi_work/xenon.o" "$abi_work/clay.a" \
		-L"$runtime_dir" \
		-lSDL3 -lSDL3_ttf -lSDL3_image -lnfs -llog -landroid -lm \
		-Wl,-soname,libmain.so -Wl,--exclude-libs,ALL \
		-o "$jnilibs/libmain.so"

	if [[ "$profile" == release ]]; then
		"$android_strip" --strip-unneeded "$jnilibs/libmain.so"
	fi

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

"$android_gradle" -p app/android "$gradle_task" \
	-PsdlJavaDir="$ANDROID_TOOLCHAIN/src/SDL/android-project/app/src/main/java" \
	-PjniLibsDir="$work/jniLibs" \
	-PassetsDir="$assets_dir" \
	-PxenonBuildDir="$gradle_build"

cp "$gradle_build/$apk_rel" "$out/xenon.apk"
printf 'built %s\n' "$out/xenon.apk"
