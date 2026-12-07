#!/bin/zsh
# A grid of frames from a video, labelled with their time, to check cuts and changes or to send a reviewer.
#   contact-sheet.sh <video> <out.png> [seconds ...]     (no times: 12 frames spread over the video)
# Env: COLS (4), W (480, width of each frame)
set -e
vid=${1:A}; out=${2:A}; shift 2
cols=${COLS:-4}; w=${W:-480}
times=("$@")
if (( ${#times} == 0 )); then
  d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 $vid)
  for i in {0..11}; do times+=$(printf '%.2f' $(( d * (i + 0.5) / 12 ))); done
fi
work=$(mktemp -d -t contact); trap '[[ $work == *contact* ]] && rm -rf -- $work' EXIT
# time labels need the drawtext filter (ffmpeg built with freetype; Homebrew's 9.0.2 build has none)
label=0; ffmpeg -hide_banner -filters 2>/dev/null | grep -q ' drawtext ' && label=1
i=0
for t in $times; do
  vf="scale=$w:-2"
  (( label )) && vf+=",drawtext=text='$t s':x=8:y=8:fontsize=20:fontcolor=white:box=1:boxcolor=black@0.6:boxborderw=4"
  ffmpeg -v error -y -ss $t -i $vid -frames:v 1 \
    -vf "$vf" \
    $work/f$(printf %03d $i).png
  i=$(( i + 1 ))
done
rows=$(( (i + cols - 1) / cols ))
ffmpeg -v error -y -pattern_type glob -i "$work/f*.png" -vf "tile=${cols}x${rows}:padding=4:color=black" -frames:v 1 $out
echo "$out ($i frames, left to right: $times)"
