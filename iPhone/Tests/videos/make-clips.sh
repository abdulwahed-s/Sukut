#!/bin/bash
# Makes the test videos with ffmpeg. The "voice" climbs 100 Hz per second from 400 Hz, so its pitch shows
# the place in the video. The "music" stays at 6 kHz. "steady" uses fixed tones, for listening tests.
set -euo pipefail
cd "$(dirname "$0")"; q="ffmpeg -v error -y"; film="testsrc2=s=180x320:r=30"; x="-c:v libx264 -preset veryfast -crf 34 -pix_fmt yuv420p -g 60 -c:a aac"
m='0.12*sin(2*PI*6000*t)'; s="0.12*sin(2*PI*(400*t+50*t*t))+$m"; f="0.12*sin(2*PI*1000*t)+$m"
$q -f lavfi -i "$film:d=20" -f lavfi -i "aevalsrc='$s':s=44100:d=20" $x -b:a 96k phone.mov &
$q -f lavfi -i "$film:d=20" -f lavfi -i "aevalsrc='$s|$s|$s|0|0|0':c=5.1:s=48000:d=20" $x -b:a 192k surround.mp4 &
$q -f lavfi -i "$film:d=20" -f lavfi -i "aevalsrc='$s|$s':s=48000:d=20" -f lavfi -i "aevalsrc='4*$m|4*$m|4*$m|4*$m|0|0':c=5.1:s=48000:d=20" -map 0 -map 1 -map 2 $x -b:a 96k two-sounds.mov &
$q -f lavfi -i "$film:d=30" -f lavfi -i "aevalsrc='$f|$f':s=48000:d=30" $x -b:a 96k steady.mp4 &
$q -f lavfi -i "$film:d=5" $x no-sound.mp4 &
wait; ls -la
