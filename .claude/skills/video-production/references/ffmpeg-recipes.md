# ffmpeg recipes that worked

Every filter graph here ran on ffmpeg 9.0.2 (Homebrew; it has `prores_ks` and `libx264`). Use `-v error` and check the return code. For long filter graphs, write the graph to a file and pass `-/filter_complex <file>`.

## Compositing a timeline (preview and export)
- Start from `color=c=black:s=1920x1080:r=30:d=<len>`, then overlay each clip bottom track to top:
  `[n:v]fps=30,format=yuva420p,setpts=PTS-STARTPTS+<off>/TB[vn]; [cur][vn]overlay=eof_action=pass:enable='between(t,<off>,<off+dur-0.001>)'[next]`
- A still image is `-loop 1 -framerate 30 -t <dur> -i x.png`. A video is `-ss <in> -t <dur> -i x.mov`. Put `-ss` before `-i` so it seeks fast and accurately.
- Keep clip times on whole frames (multiples of 1/30) or you get off-by-one flashes at cuts.
- A preview at CRF 20 with `-preset veryfast` renders a 4:41 loop in about 40 s. `--half` (scale 960:540) is quicker still while you iterate. This matched a real Camtasia export at SSIM 0.99.

## Export profiles
| Use | Settings |
|---|---|
| **TV loop (trade-show booth), final** | `-c:v libx264 -preset slow -profile:v high -level:v 4.1 -pix_fmt yuv420p -crf 14 -maxrate 18M -bufsize 36M -x264-params aq-mode=3 -g 60 -bf 2 -color_primaries bt709 -color_trc bt709 -colorspace bt709 -movflags +faststart`, plus a silent stereo AAC track (`-f lavfi -i anullsrc=channel_layout=stereo:sample_rate=48000 … -c:a aac -b:a 96k -shortest`), because some TV players refuse files with no audio. `aq-mode=3` stops banding in dark gradients. SSIM 0.996 against lossless. |
| **Long file for a TV** | Make one loop, then `-f concat -safe 0 -i list.txt -c copy` (the list is `file 'x.mp4'` N times). It joins without re-encoding. An hour-long file means the player restarts once an hour, not every loop. |
| **Master for Camtasia or editors** | Also give a `.mov`. A ProRes 422 HQ or high-bitrate H.264 MOV opens anywhere. |
| **Website** | `-map 0:v -an -c:v libx264 -preset slow -crf 23 -profile:v high -pix_fmt yuv420p -movflags +faststart`. That made 15.5 MB for 3:30 and 12.7 MB for 2:02 of mostly flat graphics. Use CRF 26–28 when the size matters more. Always strip audio for muted autoplay. |
| **Poster image** | `ffmpeg -ss <a representative second> -i in.mp4 -frames:v 1 -vf scale=1280:720:flags=lanczos -q:v 4 poster.jpg` |
| **Intermediate layer** (built video that goes back on a timeline) | `-crf 16 -preset slow -profile:v high -level 4.1 -an -movflags +faststart`. Keep it high quality: it gets encoded again. |

## Recordings: normalise first
- To 1920×1080 at 30 fps, keeping the whole picture (black bars): `-vf "fps=30,scale=1920:-2,pad=1920:1080:(ow-iw)/2:(oh-ih)/2:black" -c:v libx264 -crf 16 -pix_fmt yuv420p -an`
- Fill the frame instead (crops the sides): `-vf "fps=30,scale=-2:1080,crop=1920:1080"`
- Speed up a section (2x): `-ss A -to B -i in.mp4 -vf "setpts=(PTS-STARTPTS)/2,fps=30"`. Do the speed change before `fps`, so frames are dropped evenly.
- Split one recording into parts (the flow, then the 3D view): two `-ss/-to` cuts into separate files. Each part then gets its own manifest entry, "derived from" the screened original.
- `ffmpeg` can't read Camtasia `.trec`. Export the recording to MP4 from Camtasia first.

## Moving picture-in-picture (`scripts/composite.py`)
The timeline format places clips full frame. Anything that moves or changes size is built as one full-frame video layer by ffmpeg, then placed on the timeline like any clip:
- **Animated scale and position** use `eval=frame` with expressions of `t`. The ease below is the same cubic as `anim.js`:
  `P = if(lt(U,0.5),4*U*U*U,1-pow(-2*U+2,3)/2)` with `U = clip((t-start)/dur,0,1)`
  `scale=w='trunc(W0+(W1-W0)*P)':h='trunc(H0+(H1-H0)*P)':eval=frame:flags=lanczos`, then `overlay=x='X0+(X1-X0)*P':y='…':eval=frame`
- **Freeze the last frame** and keep it: `tpad=stop_mode=clone:stop_duration=<s>`.
- **Same length at different speeds**: speed = source duration / target duration, applied as `setpts=(PTS-STARTPTS)/speed,fps=30`. With a target of 60 s, four recordings ran at 1.07x, 1.18x, 1.81x and 1.52x, and no reviewer noticed.
- **Fit any shape into a slot**: `scale=W:H:force_original_aspect_ratio=decrease,format=rgba,pad=W:H:(ow-iw)/2:(oh-ih)/2:color=black@0`
- **Pop in**: `fade=in:st=0:d=0.4:alpha=1`, then shift to its start time with `setpts=PTS+<off>/TB` and overlay with `eof_action=repeat`.
- Keep the frames, labels and arrows in a separate transparent HTML overlay on the timeline (its own anim id), so text changes don't rebuild the video layer.

## Checking
- Frame grab: `ffmpeg -ss 80 -i x.mp4 -frames:v 1 f.png`. Then look at it with the Read tool.
- Contact sheet: `scripts/contact-sheet.sh x.mp4 sheet.png 5 20 48.5 50 80`. Use it to compare revisions, check a cut, or show a reviewer the gist.
- Compare against a reference: `ffmpeg -i a.mp4 -i b.mp4 -lavfi ssim -f null -`. The loop seam is SSIM between the last and first frames: 0.89 → 0.97 after the end card matched the opening card.
- Probe: `ffprobe -v error -show_entries stream=codec_name,profile,width,height,avg_frame_rate,bit_rate:format=duration,bit_rate -of compact x.mp4`
- Duration only: `ffprobe -v error -show_entries format=duration -of csv=p=0 x.mp4`
