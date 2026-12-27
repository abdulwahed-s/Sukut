#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mac_root=$PWD
if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' "Sukut.app must be built on macOS." >&2
    exit 1
fi

host_arch=$(uname -m)
requested="${1:-$host_arch}"
if [ "$#" -gt 1 ]; then requested=invalid; fi
case "$requested" in
  arm64|x86_64|universal) ;;
  *) printf '%s\n' "Usage: bash Mac/scripts/build.sh [arm64|x86_64|universal]" >&2; exit 2 ;;
esac
# Files that are not in this repository. Stop before the long part of the build.
missing=()
for file in Windows/assets/engine/separator.tflite Windows/assets/engine/window_576_q15.bin Windows/assets/engine/window_960_q15.bin \
    Windows/src/model/AssetSeal.h Mac/companion/Sukut.apk Mac/companion/Sukut.apk.sha256 Mac/companion/Sukut.apk.version; do
    [ -s "../$file" ] || missing+=("$file")
done
if [ ${#missing[@]} -gt 0 ]; then
    printf 'Missing %s\n' "${missing[@]}" >&2
    echo "The maintainer supplies these files. See \"Building\" in Mac/README.md." >&2
    exit 1
fi
bash scripts/check-strings.sh
bash scripts/bootstrap.sh
cmake="$mac_root/build/toolchain/cmake-3.31.12-macos-universal/CMake.app/Contents/bin/cmake"
ctest="$(dirname "$cmake")/ctest"
workers=$(sysctl -n hw.logicalcpu)
if [ "$workers" -gt 4 ]; then workers=4; fi
workers=${SUKUT_MAC_JOBS:-$workers}
if ! [[ "$workers" =~ ^[1-9][0-9]*$ ]]; then echo "Invalid SUKUT_MAC_JOBS" >&2; exit 2; fi

build_slice() {
    local arch=$1 build="$mac_root/build/$1" fresh="" compiler
    if [ -f "$build/CMakeCache.txt" ]; then  # an Xcode update can move the compiler
        compiler=$(sed -n 's/^CMAKE_CXX_COMPILER:[A-Z]*=//p' "$build/CMakeCache.txt")
        [ -x "$compiler" ] || fresh=--fresh
    fi
    "$cmake" $fresh -S "$mac_root" -B "$build" -G "Unix Makefiles" \
        -DCMAKE_BUILD_TYPE=Release -DSUKUT_MAC_TESTS_ONLY=OFF -DSUKUT_MAC_ENGINE_ONLY=OFF "-DSUKUT_MAC_CAPTURE_TEST=${SUKUT_MAC_CAPTURE_TEST:-OFF}" "-DCMAKE_OSX_ARCHITECTURES=$arch"
    "$cmake" --build "$build" --parallel "$workers"
    if [ "$host_arch" = "$arch" ]; then
        "$ctest" --test-dir "$build" --output-on-failure
    fi
}

app="$mac_root/build/$requested/out/Sukut.app"
if [ "$requested" = universal ]; then
    build_slice arm64
    build_slice x86_64
    mkdir -p "$(dirname "$app")"
    /usr/bin/ditto "$mac_root/build/arm64/out/Sukut.app" "$app"
    executable="$app/Contents/MacOS/Sukut"
    /usr/bin/lipo -create -output "$executable.new" \
        "$mac_root/build/arm64/out/Sukut.app/Contents/MacOS/Sukut" \
        "$mac_root/build/x86_64/out/Sukut.app/Contents/MacOS/Sukut"
    chmod +x "$executable.new"
    mv "$executable.new" "$executable"
else
    build_slice "$requested"
fi

identity="${SUKUT_MAC_SIGNING_IDENTITY:--}"
if [ "$identity" = - ]; then
    /usr/bin/codesign --force --sign - "$app"
else
    /usr/bin/codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
/usr/bin/codesign --verify --strict --verbose=2 "$app"
/usr/bin/plutil -lint "$app/Contents/Info.plist" "$app/Contents/Resources/ar.lproj/"*.strings
/usr/bin/lipo -archs "$app/Contents/MacOS/Sukut"
case "$requested" in
    universal) /usr/bin/lipo "$app/Contents/MacOS/Sukut" -verify_arch arm64 x86_64 ;;
    *) /usr/bin/lipo "$app/Contents/MacOS/Sukut" -verify_arch "$requested" ;;
esac
for asset in engine/separator.tflite engine/window_576_q15.bin engine/window_960_q15.bin android/Sukut.apk android/activate-worker.sh Sukut.icns; do
    test -s "$app/Contents/Resources/$asset" || { echo "Missing resource $asset" >&2; exit 1; }
done
printf 'Built %s\n' "$app"
