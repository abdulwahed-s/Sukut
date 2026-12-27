#!/bin/bash
# This uses the stable C++ objects, archives and licensed resources of a local arm64 build.
set -euo pipefail
if [[ $# != 1 ]]; then echo "Usage: $0 output-folder" >&2; exit 2; fi
mkdir -p "$1"
out=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
libs=$(cd "${SUKUT_LIBS:-build/arm64}" && pwd)
if [[ "$out" = "$libs/out" ]]; then echo "Choose a separate preview folder" >&2; exit 2; fi
app="$out/Sukut.app"
base="$libs/out/Sukut.app/Contents"
test -f "$base/Info.plist" || { echo "Missing arm64 release build" >&2; exit 1; }
bash scripts/check-strings.sh
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
version=$(awk '/^project\(SukutMac VERSION / {print $3}' CMakeLists.txt)
test -n "$version"
sed -e "s/@PROJECT_VERSION@/$version/g" -e 's/@CMAKE_OSX_DEPLOYMENT_TARGET@/14.2/g' resources/Info.plist.in > "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string io.github.altarafiya.Sukut.dev "$app/Contents/Info.plist"
for folder in engine licenses marks Sukut.icns; do
    ditto "$base/Resources/$folder" "$app/Contents/Resources/$folder"
done
ditto companion "$app/Contents/Resources/android"
ditto resources/ar.lproj "$app/Contents/Resources/ar.lproj"
export CLANG_MODULE_CACHE_PATH="${SUKUT_MODULES:-$out/modules}"
target=arm64-apple-macosx14.2
xcrun clang++ -target "$target" -std=c++20 -fobjc-arc -fobjc-arc-exceptions -Wall -Wextra \
    -Isrc -I../Windows/src -I../Linux/src -DSUKUT_PREVIEW -c src/bridge/SukutAudio.mm -o "$out/Audio.o"
xcrun clang++ -target "$target" -std=c++20 -fobjc-arc -fobjc-arc-exceptions -Wall -Wextra \
    -Isrc -I../Windows/src -I../Linux/src -DSUKUT_PREVIEW -c src/bridge/SukutPhone.mm -o "$out/Phone.o"
# The player's engine can be newer than the last release build.
xcrun clang++ -target "$target" -std=c++20 -O2 -fobjc-arc -fobjc-arc-exceptions -ffp-contract=off -Wall -Wextra \
    -I../iPhone/Engine -I../Windows/src -c ../iPhone/Engine/VideoFilter.mm -o "$out/Video.o"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find src/app -name '*.swift' | LC_ALL=C sort)
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library -whole-module-optimization \
    -DSUKUT_PREVIEW -module-name Sukut -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -import-objc-header src/bridge/Bridging.h -I ../iPhone/Engine \
    -c "${sources[@]}" -o "$out/UI.o"
# Reuse CMake's ordered transitive link dependencies, never execute a generated shell command.
python3 - "$libs" "$out" <<'PY'
import pathlib, shlex, subprocess, sys
libs, out = map(pathlib.Path,sys.argv[1:])
target = libs/'CMakeFiles/Sukut.dir'
args = shlex.split((target/'link.txt').read_text())
objects = []
for leaf in ['AudioSession.mm.o','PhoneTools.cpp.o','SukutFilter.cpp.o']:
    found = list(target.rglob(leaf))
    if len(found)!=1: sys.exit('Expected one cached '+leaf)
    objects.append(found[0])
archives = [arg for arg in args[args.index('-o')+2:] if arg.endswith('.a')]
swift = pathlib.Path(subprocess.check_output(['xcrun','--find','swiftc'],text=True).strip()).parents[1]/'lib/swift/macosx'
frameworks = ['AppKit','SwiftUI','AVFoundation','AudioToolbox','CoreAudio','ServiceManagement','AVKit','UniformTypeIdentifiers','Foundation','CoreGraphics','CoreMedia','MediaToolbox','QuartzCore']
subprocess.run(['xcrun','clang++','-target','arm64-apple-macosx14.2','-L'+str(swift),'-L/usr/lib/swift','-Wl,-rpath,/usr/lib/swift',
    out/'UI.o',out/'Audio.o',out/'Phone.o',out/'Video.o',*objects,*archives,*[flag for name in frameworks for flag in ['-framework',name]],
    '-o',out/'Sukut.app/Contents/MacOS/Sukut'],cwd=libs,check=True)
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
