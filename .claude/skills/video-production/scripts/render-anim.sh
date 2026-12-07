#!/bin/zsh
# Render a ?t=<seconds> HTML animation to ProRes 4444 with alpha.
#   render-anim.sh <page.html> <seconds> <out.mov> [extra query, e.g. "&id=s05&speed=1.2"]
# Env: CHROME (path), FPS (30), SIZE (1920,1080), JOBS (12), SCALE (1; 2 = 4K from a 1080p layout)
# The page must draw the whole frame from ?t= (see anim.js). Fractional seconds are fine.
set -e
page=${1:A}; secs=$2; out=${3:A}; extra=$4
[[ -f $page && -n $secs && -n $out ]] || { echo "usage: render-anim.sh <page.html> <seconds> <out.mov> [query]"; exit 2; }
chrome=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
fps=${FPS:-30}; size=${SIZE:-1920,1080}; jobs=${JOBS:-12}; scale=${SCALE:-1}
work=$(mktemp -d -t render-anim); frames=$work/frames; mkdir -p $frames
trap '[[ -d $work && $work == *render-anim* ]] && rm -rf -- $work' EXIT
n=$(printf '%.0f' $(( secs * fps )))
one() {
  local i=$1 t
  t=$(printf '%.4f' $(( i * 1.0 / fps )))
  "$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
    --default-background-color=00000000 --window-size=$size --force-device-scale-factor=$scale \
    --virtual-time-budget=800 --user-data-dir=$work/prof$(( i % jobs )) \
    --screenshot="$frames/f$(printf %05d $i).png" "file://$page?t=$t$extra" >/dev/null 2>&1
}
for (( i=0; i<n; i++ )); do
  one $i &
  (( (i+1) % jobs == 0 )) && wait
done
wait
count=$(ls $frames | wc -l | tr -d ' ')
[[ $count -eq $n ]] || { echo "only $count of $n frames rendered"; exit 1; }
mkdir -p ${out:h}
ffmpeg -v error -y -framerate $fps -i $frames/f%05d.png -c:v prores_ks -profile:v 4444 \
  -pix_fmt yuva444p10le -alpha_bits 16 -vendor apl0 $out
echo "$out ($n frames, $secs s at $fps fps)"
