#!/bin/bash
# Builds the app with its checks and runs them in Apple's simulator.
# Uses the stand-in engine in Tests/standin, so tones can show whether "music" is removed.
#   test-simulator.sh              all checks
#   test-simulator.sh <check>...   chosen checks, for example: engine home webm off-file
# A page kind such as "webm" plays Tests/pages/index.html?kind=webm and measures inside the app.
# "off-" checks that the page's own sound returns when Sukut is off. The checks play their tones aloud.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
out=$root/results
b=$root/build/simulator-app
id=io.github.altarafiya.Sukut.browser
library=Libraries/SukutLibraries.xcframework/ios-arm64-simulator
checks=(engine home home-ar off-webm off-file webm webmfile aac mixed mp3stream file late away mp3 awaymp3 blob html detached effects synth frame
        ads ads-off ads-video video-phone video-surround video-two-sounds video-slow video-no-sound video-broken gallery)
[ $# = 0 ] || checks=("$@")

for file in engine/separator.tflite engine/window_576_q15.bin engine/window_960_q15.bin model/AssetSeal.h; do
  [ -s "Tests/standin/$file" ] || { echo "Tests/standin/$file is missing. The maintainer supplies the stand-in engine, see README.md." >&2; exit 1; }
done
bash scripts/check-inputs.sh
for clip in phone.mov surround.mp4 two-sounds.mov steady.mp4 no-sound.mp4; do
  [ -s "Tests/videos/$clip" ] || { bash Tests/videos/make-clips.sh; break; }
done

mkdir -p "$out" build
: > "$out/results.txt"
udid=${SUKUT_SIMULATOR:-$(xcrun simctl list devices available -j | python3 -c "
import json,sys
o=[]
for k,v in json.load(sys.stdin)['devices'].items():
    if '.iOS-' in k:
        version=tuple(map(int,k.split('.iOS-')[1].split('-')))
        o+=[(version,x['name']=='iPhone 17',x['udid']) for x in v if version[0]>=26 and x['name'].startswith('iPhone')]
print(max(o)[2]) if o else sys.exit('Install an iPhone simulator with iOS 26 or newer in Xcode.')")}
xcrun simctl boot "$udid" 2>/dev/null & boot=$!
if [ -z "${SUKUT_SKIP_BUILD:-}" ]; then
  # The stand-in loader comes before the one in Windows/src, which cannot read the stand-in files.
  xcodebuild -project Sukut.xcodeproj -scheme Sukut -configuration Release -destination "generic/platform=iOS Simulator" -derivedDataPath "$b" ARCHS=arm64 \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=SUKUT_CHECKS' 'GCC_PREPROCESSOR_DEFINITIONS=SUKUT_CHECKS=1' \
    "HEADER_SEARCH_PATHS=$root/Tests/standin \$(inherited) $root/Engine $root/../Windows/src" CODE_SIGN_IDENTITY=- build > "$out/simulator-build.log" 2>&1 \
    || { grep -E "error|warning: unre" "$out/simulator-build.log" | sort -u | head -40; exit 1; }
fi
app=$b/Build/Products/Release-iphonesimulator/Sukut.app
for l in en ar; do [ -f "$app/$l.lproj/InfoPlist.strings" ] || { echo "The $l texts for the Photos question are missing from the app"; exit 1; }; done
cp Tests/check.js "$app/"
mkdir -p "$app/videos"
cp Tests/videos/* "$app/videos/"
cp Tests/standin/engine/* "$app/engine/"
codesign -s - -f "$app" 2>/dev/null
wait $boot || true
xcrun simctl bootstatus "$udid" -b > /dev/null

engine() {
  xcrun -sdk iphonesimulator clang++ -std=c++20 -O2 -ffp-contract=off -target arm64-apple-ios26.0-simulator \
    -ITests/standin -IEngine -I../Windows/src -I"$library/Headers" \
    Tests/FilterTest.cpp Engine/*.cpp "$library/libSukutLibraries.a" -framework Foundation -o build/filter-test
  # Runs from a temporary folder: macOS stops simulator programs from reading Downloads, Documents or the desktop until someone allows it.
  local place; place=$(mktemp -d)
  cp -R build/filter-test Tests/standin/engine "$place/"
  SIMCTL_CHILD_SUKUT_STANDIN=1 xcrun simctl spawn "$udid" "$place/filter-test" "$place/engine" 2>&1 | tee "$out/engine.txt"
  rm -rf "$place"
}
# run <name> <seconds until a picture> [arguments for App/Checks.swift]
run() {
  local name=$1 picture=$2; shift 2
  ( sleep "$picture"; xcrun simctl io "$udid" screenshot "$out/$name.png" > /dev/null 2>&1 ) & local p=$!
  xcrun simctl launch --console-pty --terminate-running-process "$udid" $id -case "$name" "$@" 2>&1 \
    | grep -a --line-buffered SUKUT | sed 's/^.*SUKUT //' | tr -d '\r' | tee -a "$out/results.txt" || true
  wait $p || true
}
# Puts a video in Photos, opens it from Sukut's gallery and measures it there.
gallery() {
  xcrun simctl addmedia "$udid" Tests/videos/phone.mov
  xcrun simctl terminate "$udid" $id 2>/dev/null || true
  xcrun simctl privacy "$udid" grant photos $id
  # The simulator stores an older kind of answer, and Photos then asks again. This only changes the simulator.
  local db="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/TCC/TCC.db"
  sqlite3 "$db" "UPDATE access SET auth_value=2, auth_version=2 WHERE service='kTCCServicePhotos' AND client='$id'" || true
  xcrun simctl spawn "$udid" launchctl kickstart -k system/com.apple.tccd 2>&1 || xcrun simctl spawn "$udid" launchctl stop com.apple.tccd || true
  sleep 2
  run gallery 15
}

xcrun simctl install "$udid" "$app"
python3 Tests/serve.py > /dev/null 2>&1 & server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for check in "${checks[@]}"; do
  case $check in
    engine | gallery) $check ;;
    home) run home 4 ;;
    home-ar) run home-ar 4 -AppleLanguages "(ar)" -AppleLocale ar_SA ;;
    off-*) run "$check" 5 -kind "${check#off-}" -off YES -seconds 5 ;;
    *) run "$check" 5 ;;
  esac
done
# The engine check prints its own lines and stops the script when one fails.
[ "${checks[*]}" = engine ] || python3 Tests/verdict.py "$out/results.txt"
