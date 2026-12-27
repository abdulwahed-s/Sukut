#!/bin/bash
# Prepares the pinned build tools and engine dependencies for the Mac and iPhone apps in Mac/build.
# Everything downloaded is checked against its SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
mac_root=$PWD
tool_dir="$mac_root/build/toolchain"
deps="$mac_root/build/deps"

if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' "Run this script on macOS." >&2
    exit 1
fi

# The sources that TensorFlow Lite 2.16.1 fetches for itself. The build never fetches them,
# so all platforms compile the same ones, from the folder of the Windows build.
fetched=(abseil-cpp eigen farmhash fft2d flatbuffers gemmlowp ml_dtypes ruy cpuinfo pthreadpool-source)
prefetched="$mac_root/../Windows/deps/dependency-sources"
for name in "${fetched[@]}"; do
    if [ ! -d "$prefetched/$name" ]; then
        printf 'Missing Windows/deps/dependency-sources/%s. See "Building" in the README.\n' "$name" >&2
        exit 1
    fi
done
mkdir -p "$tool_dir" "$deps/src" "$deps/prefetch"

download() {
    local url=$1 digest=$2 target=$3
    if [ ! -f "$target" ]; then
        curl --fail --location --retry 3 "$url" -o "$target.part"
        printf '%s  %s\n' "$digest" "$target.part" | /usr/bin/shasum -a 256 -c
        mv "$target.part" "$target"
    else
        printf '%s  %s\n' "$digest" "$target" | /usr/bin/shasum -a 256 -c
    fi
}

cmake_archive="$tool_dir/cmake-3.31.12-macos-universal.tar.gz"
cmake="$tool_dir/cmake-3.31.12-macos-universal/CMake.app/Contents/bin/cmake"
download "https://github.com/Kitware/CMake/releases/download/v3.31.12/$(basename "$cmake_archive")" \
    799af7fd545db9bf1b9cfe72f8095880e727a2d4e0df0e3dffc3bc7b95c2d3b0 "$cmake_archive"
if [ ! -x "$cmake" ]; then /usr/bin/tar -xzf "$cmake_archive" -C "$tool_dir"; fi

adb_archive="$tool_dir/platform-tools_r37.0.3-darwin.zip"
download "https://dl.google.com/android/repository/$(basename "$adb_archive")" \
    df21339b9371fef9b19264404338dc686f59a88a1dce634b963da344909001d6 "$adb_archive"
if [ ! -x "$tool_dir/platform-tools/adb" ]; then /usr/bin/unzip -oq "$adb_archive" -d "$tool_dir"; fi

seed_source() (
    local name=$1 url=$2 digest=$3
    if [ -d "$deps/src/$name" ]; then return; fi
    local src="$mac_root/../Windows/deps/src/$name"
    if [ -d "$src" ]; then
        /usr/bin/ditto "$src" "$deps/src/$name"
        return
    fi
    local archive="$tool_dir/$name.zip" temp
    download "$url" "$digest" "$archive"
    temp=$(mktemp -d "$deps/src/.extract.XXXXXX")
    trap 'rm -rf "$temp"' EXIT
    /usr/bin/unzip -oq "$archive" -d "$temp"
    mv "$temp/$name" "$deps/src/$name"
)
seed_source tensorflow-2.16.1 https://codeload.github.com/tensorflow/tensorflow/zip/refs/tags/v2.16.1 \
    54c976f828182f85e10e03840dd3b0504109f57760a498075574e35e9aa983fe
seed_source kissfft-131.1.0 https://codeload.github.com/mborgerding/kissfft/zip/refs/tags/131.1.0 \
    9c2e19cc34ed910dcb509fd8ab561a523b923b6578703ace8c8f37f5a286bb25
seed_source FXdiv-63058eff77e11aa15bf531df5dd34395ec3017c8 https://codeload.github.com/Maratyszcza/FXdiv/zip/63058eff77e11aa15bf531df5dd34395ec3017c8 \
    3d7b0e9c4c658a84376a1086126be02f9b7f753caa95e009d9ac38d11da444db
# TensorFlow Lite 2.16.1 is older than Xcode 26, whose C++ library made std::abs<float> ambiguous as an argument.
elementwise="$deps/src/tensorflow-2.16.1/tensorflow/lite/kernels/elementwise.cc"
# Avoid invalidating the cached TensorFlow Lite archive on every UI build.
if grep -q 'node, std::abs<' "$elementwise"; then
    /usr/bin/sed -i '' -e 's/node, std::abs<float>, type/node, [](float v) { return std::abs(v); }, type/' \
        -e 's/node, std::abs<int32_t>, type/node, [](int32_t v) { return std::abs(v); }, type/' "$elementwise"
fi
if grep -q 'node, std::abs<' "$elementwise"; then echo "TensorFlow Lite could not be prepared." >&2; exit 1; fi
for name in "${fetched[@]}"; do
    src="$prefetched/$name"
    if [ ! -d "$src" ]; then printf 'Missing %s\n' "$src" >&2; exit 1; fi
    if [ ! -e "$deps/prefetch/$name" ]; then /usr/bin/ditto "$src" "$deps/prefetch/$name"; fi
done

neon="$tool_dir/neon2sse-a15b489e.tar.gz"
download "https://storage.googleapis.com/mirror.tensorflow.org/github.com/intel/ARM_NEON_2_x86_SSE/archive/a15b489e1222b2087007546b4912e21293ea86ff.tar.gz" \
    019fbc7ec25860070a1d90e12686fc160cfb33e22aa063c80f52b363f1361e9d "$neon"
mkdir -p "$deps/prefetch/neon2sse"
/usr/bin/tar -xzf "$neon" -C "$deps/prefetch/neon2sse" --strip-components=1

if ! sdk=$(/usr/bin/xcrun --sdk macosx --show-sdk-version 2>/dev/null); then
    /usr/bin/xcode-select --install
    printf '%s\n' "Finish the Apple Command Line Tools installer, then run this script again."
    exit 1
fi
if [ "${sdk%%.*}" -lt 26 ]; then
    printf '%s\n' "Install and select Apple’s Command Line Tools for Xcode 26 or Xcode 26+. The shared engine uses C++20 stop tokens."
    exit 1
fi

"$cmake" --version
"$tool_dir/platform-tools/adb" version
printf '%s\n' "macOS build tools ready."
