#!/bin/bash
# Tests "Filter a File" with the preview app from "ui-dev.sh Mac/build/ui" and temporary copies of the test clips.
#   test-files.sh [en|ar]
set -euo pipefail
cd "$(dirname "$0")/../.."
for clip in phone.mov surround.mp4 two-sounds.mov steady.mp4 no-sound.mp4; do
    [ -s "iPhone/Tests/videos/$clip" ] || { bash iPhone/Tests/videos/make-clips.sh; break; }
done
app="$PWD/Mac/build/ui/Sukut.app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = io.github.altarafiya.Sukut.dev
work=$(mktemp -d /private/tmp/sukut-files.XXXXXXXX)
trap 'hdiutil detach -quiet "$work/small" 2>/dev/null || true; chmod -R u+w "$work"; rm -rf "$work"' EXIT
mkdir "$work/clips" "$work/out" "$work/small"
cp iPhone/Tests/videos/*.mp4 iPhone/Tests/videos/*.mov iPhone/Tests/videos/make-clips.sh "$work/clips/"
# Films whose sound or picture ends early, and one with a short first picture that is switched off.
if command -v ffmpeg >/dev/null; then
    film="$work/clips/phone.mov"
    ffmpeg -nostdin -v error -i "$film" -t 2 -i "$film" -map 0:v:0 -map 1:a:0 -c copy "$work/clips/short-sound.mov"
    ffmpeg -nostdin -v error -t 2 -i "$film" -i "$film" -map 0:v:0 -map 1:a:0 -c copy "$work/clips/short-picture.mov"
    ffmpeg -nostdin -v error -t 2 -i "$film" -i "$film" -map 0:v:0 -map 1:v:0 -map 1:a:0 -c copy \
        -disposition:v:0 0 -disposition:v:1 default "$work/clips/second-picture.mov"
    # American television speed, a beginning that is hidden by an edit list, and a second sound that is switched off.
    ffmpeg -nostdin -v error -i "$film" -vf fps=30000/1001 -c:v h264_videotoolbox -b:v 1M -g 60 -c:a copy "$work/clips/rate.mov"
    ffmpeg -nostdin -v error -ss 1 -i "$film" -c copy "$work/clips/hidden-start.mov"
    ffmpeg -nostdin -v error -i "$film" -itsoffset 12 -i "$film" -i "$film" -map 0:v:0 -map 1:a:0 -map 2:a:0 -t 20 -c:v copy -c:a aac \
        -ac:a:0 2 -ac:a:1 6 -disposition:a:0 default -disposition:a:1 0 "$work/clips/late-sound.mov"
fi
hdiutil create -quiet -size 4m -fs ExFAT -volname small "$work/small.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$work/small" "$work/small.dmg"
# Leave less room than the copy needs.
free=$(df -k "$work/small" | awk 'END {print $4}')
dd if=/dev/zero of="$work/small/full" bs=1k count=$((free - 200)) 2>/dev/null
ditto "$app" "$work/Sukut.app"
# Started directly, so macOS asks no question about the disk image.
"$work/Sukut.app/Contents/MacOS/Sukut" -previewState off -setupSeen YES -upgradeSeen YES -startFiltering NO -page files \
    -filesTest "$work/clips" -filesOut "$work/out" -filesSmall "$work/small" -AppleLanguages "(${1:-en})" > "$work/results" 2> "$work/errors" &
app=$!
for _ in $(seq 600); do kill -0 $app 2>/dev/null || break; sleep 0.5; done
kill $app 2>/dev/null && echo "stopped after five minutes"
cat "$work/results"
grep -q '^PASS all file checks$' "$work/results"
