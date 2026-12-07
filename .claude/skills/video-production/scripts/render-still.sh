#!/bin/zsh
# Render one HTML page to a transparent PNG.
#   render-still.sh <page.html> <out.png> [query without "?", e.g. "id=s05&pos=tc"] [scale: 1 | 2 for 4K]
# Env: CHROME, SIZE (1920,1080)
set -e
page=${1:A}; out=${2:A}; q=$3; scale=${4:-1}
[[ -f $page && -n $out ]] || { echo "usage: render-still.sh <page.html> <out.png> [query] [scale]"; exit 2; }
chrome=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
prof=$(mktemp -d -t render-still); trap '[[ $prof == *render-still* ]] && rm -rf -- $prof' EXIT
mkdir -p ${out:h}; rm -f $out
"$chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
  --default-background-color=00000000 --window-size=${SIZE:-1920,1080} --force-device-scale-factor=$scale \
  --virtual-time-budget=2000 --user-data-dir=$prof --screenshot=$out "file://$page${q:+?$q}" >/dev/null 2>&1
[[ -f $out ]] || { echo "Chrome did not write $out"; exit 1; }
echo $out
