#!/usr/bin/env bash
# 録画の部品 (ClipEncoder) を作って addons/clip_encoder/ に置く。  build.sh linux|windows|android|ios
#   linux: g++ nasm   windows: g++-mingw-w64-x86-64 nasm   android: $ANDROID_NDK_LATEST_HOME か $ANDROID_NDK_HOME   ios: Xcode
# windows の DLL は、exe 1 つで配れるよう中に埋め込んで起動後に取り出す (sim/app/clip_recorder.gd)。
set -euo pipefail
target="$1"
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../../addons/clip_encoder"
work="$(mktemp -d)"
VER=0.9.10
SHA=b8de206369120cab1be98e587adad1389e2ec00b63c62cdb3c13238000c1290a
mkdir -p "$here/build" "$out"
src="$here/build/openh264-sys2-$VER/upstream/codec"
if [ ! -d "$src" ]; then
	# OpenH264 のソース (crates.io に置かれた、版の動かない写し)
	curl -sSfL --retry 3 -A susuru-build -o "$here/build/o.crate" "https://static.crates.io/crates/openh264-sys2/openh264-sys2-$VER.crate"
	echo "$SHA  $here/build/o.crate" | shasum -a 256 -c -
	tar xzf "$here/build/o.crate" -C "$here/build"
fi
arch=x86
flags="-O2 -fPIC -fno-strict-aliasing -fvisibility=hidden -DNDEBUG -w"
nasm_flags=""
case "$target" in
	linux) CXX=g++; nasm_flags="-f elf64 -DUNIX64" ;;
	windows) CXX=x86_64-w64-mingw32-g++-posix; nasm_flags="-f win64 -DWIN64"; flags="$flags -fno-stack-protector" ;;
	android)
		ndk="${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_HOME:?}}"
		CXX="$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android24-clang++)"; arch=arm64 ;;
	ios) CXX="xcrun -sdk iphoneos clang++ -arch arm64 -miphoneos-version-min=14.0"; arch=arm64 ;;
	*) echo "unknown target $target"; exit 1 ;;
esac
flags="$flags -I$src/api/wels -I$src/common/inc -I$src/encoder/core/inc -I$src/encoder/plus/inc"
flags="$flags -I$src/processing/interface -I$src/processing/src/common -I$src/common/$arch"
if [ $arch = x86 ]; then flags="$flags -DX86_ASM"; else flags="$flags -DHAVE_NEON_AARCH64"; fi

i=0
for f in $(find "$src/common/src" "$src/encoder/core/src" "$src/encoder/plus/src" "$src/processing/src" -name '*.cpp' ! -name DllEntry.cpp | sort) "$here/clip_encoder.cpp"; do
	i=$((i + 1)); echo "$CXX -std=c++17 $flags -c $f -o $work/$i.o" >> "$work/cmds"
done
for d in common encoder/core processing/src; do
	if [ $arch = x86 ]; then
		for f in "$src/$d"/x86/*.asm; do
			if [ "$(basename "$f")" = asm_inc.asm ]; then continue; fi
			i=$((i + 1)); echo "nasm $nasm_flags -I$src/common/x86/ $f -o $work/$i.o" >> "$work/cmds"
		done
	else
		for f in "$src/$d"/arm64/*.S; do
			if [ "$(basename "$f")" = arm_arch64_common_macro.S ]; then continue; fi
			i=$((i + 1)); echo "$CXX $flags -c $f -o $work/$i.o" >> "$work/cmds"
		done
	fi
done
# 場所の名前に空白は無い前提。1 行ずつ同時に実行する
tr '\n' '\0' < "$work/cmds" | xargs -0 -n 1 -P "$(getconf _NPROCESSORS_ONLN)" sh -c

case "$target" in
	linux) $CXX -shared -s -static-libstdc++ -static-libgcc -Wl,-Bsymbolic -o "$out/libclip_encoder.so" "$work"/*.o -lpthread
		lib='linux.x86_64 = "res://addons/clip_encoder/libclip_encoder.so"' ;;
	windows) $CXX -shared -s -static -o "$out/clip_encoder.dll" "$work"/*.o
		exit 0 ;;
	android) $CXX -shared -s -static-libstdc++ -Wl,-Bsymbolic -Wl,-z,max-page-size=16384 -o "$out/libclip_encoder.android.arm64.so" "$work"/*.o
		lib='android.arm64 = "res://addons/clip_encoder/libclip_encoder.android.arm64.so"' ;;
	ios) libtool -static -o "$work/libclip_encoder.a" "$work"/*.o
		xcodebuild -create-xcframework -library "$work/libclip_encoder.a" -output "$out/libclip_encoder.xcframework"
		lib='ios.debug = "res://addons/clip_encoder/libclip_encoder.xcframework"
ios.release = "res://addons/clip_encoder/libclip_encoder.xcframework"' ;;
esac
printf '[configuration]\n\nentry_symbol = "clip_encoder_init"\ncompatibility_minimum = "4.5"\n\n[libraries]\n\n%s\n' "$lib" > "$out/clip_encoder.gdextension"
ls -la "$out"
