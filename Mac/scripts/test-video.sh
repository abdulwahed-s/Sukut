#!/bin/bash
# Tests the video player with the preview app from "ui-dev.sh Mac/build/ui". Makes its own test media with "say" and ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/../.."
for clip in phone.mov surround.mp4 two-sounds.mov steady.mp4 no-sound.mp4; do
    [ -s "iPhone/Tests/videos/$clip" ] || { bash iPhone/Tests/videos/make-clips.sh; break; }
done
app="$PWD/Mac/build/ui/Sukut.app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = io.github.altarafiya.Sukut.dev
work=$(mktemp -d /private/tmp/sukut-video.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
for clip in phone.mov steady.mp4 surround.mp4 two-sounds.mov no-sound.mp4; do
    cp "iPhone/Tests/videos/$clip" "$work/"
done
head -c 256 "$work/phone.mov" > "$work/broken.mov"
ditto "$app" "$work/Sukut.app"
app="$work/Sukut.app"
cd "$work"
say -v Samantha -o voice.aiff "When you listen to a voice, you can follow the words. Listen closely to what happens in the background."
background=/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Crickets.m4r
ffmpeg -v error -i voice.aiff -stream_loop -1 -i "$background" \
    -filter_complex '[0:a]adelay=1500:all=1[speech];[speech][1:a]amix=inputs=2:duration=first:weights=1 0.55' -ar 48000 -ac 2 Interview.wav
ffmpeg -v error -i Interview.wav Interview.mp3
ffmpeg -v error -i Interview.wav Interview.m4a
ffmpeg -v error -f lavfi -i testsrc2=s=640x360:r=30:d=6 -i Interview.wav \
    -c:v libx264 -preset veryfast -crf 30 -c:a aac -shortest landscape.mp4
open -g -n -W --stdout "$work/results" -a "$app" "$work/phone.mov" --args -previewState off -previewMode 1 \
    -setupSeen YES -startFiltering NO -videoTest "$work" -AppleLanguages "(en)"
cat results
grep -q '^PASS all video checks$' results
