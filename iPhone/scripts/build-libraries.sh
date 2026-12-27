#!/bin/bash
# Builds Libraries/SukutLibraries.xcframework (TensorFlow Lite 2.16.1 and KissFFT 131.1.0) for
# iPhone and the simulator. Takes about 15 minutes.
#   build-libraries.sh [device] [simulator]
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
parts=("$@")
[ $# -gt 0 ] || parts=(device simulator)
[ "$(uname -s)" = Darwin ] || { echo "Run this on a Mac with Xcode 26 or newer." >&2; exit 1; }
[ -s ../Windows/src/model/AssetSeal.h ] || { echo "Windows/src/model/AssetSeal.h is missing. The maintainer supplies it, see iPhone/README.md." >&2; exit 1; }
[ -d ../Mac/build/deps/prefetch/neon2sse ] || bash ../Mac/scripts/bootstrap.sh
cmake=$(command -v cmake || true)
own=$root/../Mac/build/toolchain/cmake-3.31.12-macos-universal/CMake.app/Contents/bin/cmake
[ -x "$own" ] && cmake=$own
deps=$root/../Mac/build/deps
headers=$root/build/headers
rm -rf "$headers"
mkdir -p "$headers" Libraries
for h in builtin_ops.h c/c_api.h c/c_api_types.h core/async/c/types.h core/c/c_api.h core/c/c_api_types.h core/c/registration_external.h; do
  mkdir -p "$headers/tensorflow/lite/$(dirname $h)"
  cp "$deps/src/tensorflow-2.16.1/tensorflow/lite/$h" "$headers/tensorflow/lite/$h"
done
cp "$deps"/src/kissfft-131.1.0/kiss_fft{,r}.h "$headers/"
for part in "${parts[@]}"; do
  sdk=iphoneos
  [ "$part" = simulator ] && sdk=iphonesimulator
  b=$root/build/$part
  "$cmake" -S . -B "$b" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$sdk \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DSUKUT_DEPS_DIR="$deps" \
    > "$b.log" 2>&1 || { tail -40 "$b.log"; exit 1; }
  "$cmake" --build "$b" --target libraries --parallel "$(sysctl -n hw.logicalcpu)" >> "$b.log" 2>&1 \
    || { grep -n -A6 "error" "$b.log" | head -60; tail -5 "$b.log"; exit 1; }
  find "$b" -name '*.a' -print0 | xargs -0 libtool -static -no_warning_for_no_symbols -o "$b/libSukutLibraries.a"
  ls -l "$b/libSukutLibraries.a"
done
rm -rf Libraries/SukutLibraries.xcframework
join=()
for part in device simulator; do
  [ -f "build/$part/libSukutLibraries.a" ] && join+=(-library "build/$part/libSukutLibraries.a" -headers "$headers")
done
xcodebuild -create-xcframework "${join[@]}" -output Libraries/SukutLibraries.xcframework
