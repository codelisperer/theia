# Graphics and animations as HTML

## Pages
- One page per kind of graphic (`cards.html`, `caption.html`, `background.html`, `scene03.html`). Variants come from the query string (`cards.html?id=s05&pos=tc`), so one page makes dozens of stills.
- The body is exactly the video size (`width:1920px;height:1080px;overflow:hidden;background:transparent`), and everything is absolutely positioned in pixels. Don't use responsive layout: the frame is fixed.
- Register every graphic under an id (`STILLS[id] = (page, query)`, `ANIMS[id] = (page, seconds, ..., extra query)`), and refer to it by id in timelines. A script lists the ids.
- Put shared helpers, logos and fonts next to the pages, and count them as sources when deciding what's stale (a change to `anim.js` re-renders every animation).

## Animations: one frame per `?t=`
- The page reads `t` once, computes the whole frame from it, and writes the DOM in one go. There is no clock, no `requestAnimationFrame` and no CSS transition, so every frame is reproducible and frames can render in parallel in any order.
- Helpers in `scripts/anim.js`:
  - `prog(a, b)`: eased 0→1 between a and b seconds
  - `fade(a, d)`: shorthand for `prog(a, a + d)`
  - `lin(a, b)`: linear 0→1
  - `mix(a, b, p)`: interpolate
  - `ease`: cubic in-out, the same curve `composite.py` uses, so HTML motion and ffmpeg motion match
- `&speed=k` multiplies `T`, so a scene plays k times faster without rewriting its timings (11 s → 9.5 s is `speed=1.1578947368` with 9.5 s rendered).
- Things that move continuously, like dashes or lights running along a path, use `(T * rate + offset) % 1`. They loop with no state.
- Draw paths, arrows and flowing dots in one full-frame `<svg>`, and panels and text as HTML on top. Quadratic Béziers (`M sx sy Q cx cy ex ey`) with `cx=sx, cy=ey` give a clean "out, then across" arrow. Compute a point on it with `q²·s + 2qu·c + u²·e`.
- Things that appear in turn, such as corners, chips and labels, each get their own `fade(popTime)`, so the timing lives in the query (`&pop=1.8,2.3,2.8,3.3`) and tracks the video layer.
- Look at the frame you are about to render: open `page.html?t=12.3&bg=1` in a browser (`bg=1` puts the background behind it, for checking only).

## Rendering
`scripts/render-still.sh` and `scripts/render-anim.sh` wrap the Chrome command that works:
```
"Google Chrome" --headless=new --disable-gpu --hide-scrollbars --allow-file-access-from-files \
  --default-background-color=00000000 --window-size=1920,1080 --virtual-time-budget=800 \
  --user-data-dir=<one per worker> --screenshot=out.png "file://…/page.html?t=1.2333"
```
- `--default-background-color=00000000` gives real alpha. `--virtual-time-budget` lets fonts and images load before the shot (use 2000 for stills).
- `--force-device-scale-factor=2` renders the same layout at 4K.
- Run about 12 Chrome processes at once, each with its own `--user-data-dir`. They share nothing.
- Count the frames before encoding. A Chrome process that dies leaves a gap, and the encoder would still produce a clip.
- Encode with `-c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le -alpha_bits 16 -vendor apl0`. Camtasia and ffmpeg both read the alpha.
- At 30 fps, a 20 s scene is 600 Chrome launches, which takes a few minutes. Render only the ids a timeline uses, and only when their source is newer than the output.

## An example house style (dark navy and gold, from a trade-show booth loop)
Replace it with the project's own brand. It is here because it worked on a TV across a booth:
- Fonts: Inter (text, 700 for headlines) and JetBrains Mono (labels, kickers, letter-spacing .12–.3em, upper case).
- Colours: navy `#000626`, text `#F4F8FF`, muted `#9AA0B1`, data blue `#7FD1FF`, gold `#D4A84B`, light gold `#FFE2A0`, deny `#FF8A80`, live `#42F7A8`.
- Glass panel: `background:rgba(5,12,48,.74); border:1px solid rgba(214,226,255,.16); box-shadow:0 18px 50px rgba(0,0,0,.5); border-radius:14–22px`. Cards have a 6 px gold left border, a gold mono kicker (such as "WATCH IT WORK") and a 24 px or larger bold line with `text-wrap:balance`.
- One background still behind everything, and a small logo in a corner for the whole video.
- Install the fonts on the rendering machine (Homebrew casks `font-inter`, `font-jetbrains-mono`), and check them in the project's doctor command. A missing font falls back silently.

## Text on screen
- Plain, specific, short. Follow the project's writing rules (exact spellings of event and partner names, banned words such as "seamless" and "unlock", no emoji). Make the checker enforce them on caption text.
- New wording that nobody has approved gets `[PLACEHOLDER: <who>]` in drafts, and only approved wording goes into an export. Reuse approved lines rather than inventing new ones.
- Captions as timeline clips (`{"caption": "...", "style": "lower"|"panel"}`) render through one `caption.html`, named by a hash of their text, so a wording change re-renders only that caption.
