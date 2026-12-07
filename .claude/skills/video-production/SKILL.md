---
name: video-production
description: Make the media a theia video uses, and check and deliver the result. HTML/CSS graphics and animations rendered frame by frame with headless Chrome (PNG, ProRes 4444 with alpha), ffmpeg previews and final exports without Camtasia, moving picture-in-picture built as one video layer, screen recordings brought in and screened, review, versions, and delivery to TVs and websites. Use when planning or building a video, making assets for a cvir file, turning screen recordings into a cut, checking a generated project against a preview, or encoding video for a web page. For the Camtasia project format itself, read CLAUDE.md and docs/camtasia-mac.md.
---

# Video production around theia

theia writes the Camtasia project. This skill covers everything around that: making the pictures that go into it, previewing the cut without Camtasia, and getting the finished video to the people who need it. It was learned on a script-built trade-show booth loop (19 revisions, shown at the event), a four-scenario composite video and two website videos, made in November and December 2026 with Camtasia 2026.2.5 for Mac. That project used its own Python pipeline and a JSON timeline. The lessons carry over to cvir.

## The idea
Everything on screen comes from text files an agent can edit and diff:
- **Graphics** are HTML pages at the canvas size with a transparent background. An animation is a page that draws one frame for `?t=<seconds>`.
- **The cut** is a description of the video: cvir for theia, or a simple timeline JSON.
- **ffmpeg** composites the same description into a preview anyone can watch, and can make the final file when nothing Camtasia-only is needed.
- **Camtasia** opens a generated project for the polish only a person in the UI can do.

So a change request ("move the card up 80 px", "make the fourth clip faster") is an edit, a re-render and a preview, which takes minutes and needs no UI.

## The loop
1. **Storyboard** in markdown: scene, time, on-screen text, visual, and the claims someone must confirm (mark them ⚠).
2. **Graphics** as HTML, each registered under an id and rendered only when its source changed. See `references/html-graphics.md`.
3. **The description** (cvir), checked: no overlaps, every asset exists, inputs screened, writing rules met.
4. **Preview** with ffmpeg. **Look at it yourself**: pull frames at the moments that changed and read them before showing anyone. See `references/review-and-delivery.md`.
5. **Hand over**: commit on a feature branch, give the project or export a new revision number, and say what changed and at what time.
6. **Feedback** goes into a change list with an ID per item, so each revision can say which items it covers.

## Which reference to read
| Task | Read |
|---|---|
| Write or change a card, caption, overlay or animation | `references/html-graphics.md` |
| Preview, export, encode, cut, speed up, fit, picture-in-picture, check quality | `references/ffmpeg-recipes.md` |
| Bring in a screen recording, or record an app demo | `references/recordings.md` |
| Review, versions, FINAL, sending files, TVs, websites | `references/review-and-delivery.md` |
| The Camtasia project format | `CLAUDE.md` (Windows 2025 and Editor 2027 findings), `docs/camtasia-mac.md` (Camtasia for Mac) |
| Start a separate video project that uses theia | `templates/STARTER.md`, `templates/video-project-AGENTS.md` |

## Scripts (`scripts/`)
- `render-anim.sh <page.html> <seconds> <out.mov> [query]`: renders a `?t=` page to ProRes 4444 with alpha. `render-still.sh <page.html> <out.png> [query] [scale]` renders one PNG.
- `anim.js`: the frame helpers (`T`, `ease`, `prog`, `fade`, `mix`, `lin`, `loop`, `qpt`, `&speed=`) and a claim-tag helper.
- `composite.py <layout.json>`: a full-screen video that shrinks into a thumbnail while other videos pop up in slots and play at speeds that make them the same length.
- `contact-sheet.sh <video> <out.png> [times...]`: a grid of frames to check or to send.
- `serve.mjs <root> [port]`: a local static server with byte ranges (Safari won't play video without them).
- `shoot.mjs <page> <out-prefix>`: screenshots of a page at desktop and phone widths, in dark and light.

They need Google Chrome, ffmpeg with `prores_ks` and `libx264`, zsh, and the Python 3 standard library (`composite.py`). Node is needed only for the two `.mjs` files. None of them is part of theia's build or tests.

## Using rendered graphics with theia today
- A rendered **still** or **animation** can be a shot (`"asset"` pointing at the PNG or MOV). That covers full-screen cards and scenes.
- theia refuses `image`, `video` and `pip` overlays for now (cvir 0.1 defines them). The booth loop depended on them: it stacked full-frame alpha PNGs and ProRes clips on tracks above the base (background, animation, caption panel, logo). Until those overlays are supported, either bake the stack into one video with ffmpeg and use it as a shot, or keep the layered build outside theia.
- Moving or resizing picture-in-picture (cvir `motion`) is also refused. Build it with `scripts/composite.py` as one full-frame video and use that as a shot.
- theia's text overlays and shapes are drawn by Camtasia. HTML-rendered cards are pixels. Use theia's text when someone will edit the words in Camtasia, and HTML when the look must match the rest of the graphics exactly.

## Rules that held up
- **Never edit a render.** Change the source and re-render. Renders, recordings and exports stay out of git.
- **Renders are deterministic.** The same sources, fonts and tools give byte-identical PNGs. If a render differs, a source or a tool changed.
- **Every external file is screened** before it goes into a video (credentials, host names, IP addresses, personal or customer data), and is listed with its sha256. Checks refuse anything unlisted or changed.
- **Claims must be true on the recording date.** An unconfirmed claim renders with a visible tag (`PLACEHOLDER · CLAIM TO CONFIRM`), and the export refuses it unless the run is marked draft, which puts DRAFT in the file name.
- **Never overwrite a delivered file.** A new revision gets a new name (`-r12`). Before replacing a FINAL, move the old one to `backups/<timestamp>-<what>/`.
- **Camtasia must be fully quit** before anything writes into a project it has open, and a person's working project is never rewritten unless they ask, after a backup.
- **Captions are short enough to read from the viewing distance.** About 3 words a second at most. For a TV watched from 3 m, 24 px is the smallest text that worked at 1080p.
- Keep geometry in one place. When a layout file and an overlay page both need it, say so in comments at both ends and change them together.

## Mistakes made, and what to do instead
- A recording was cut from a thumbnail by eye. Pull frames near the cut and find the exact moment instead (a zoom started at 49.0 s, so the cut went at 48.5).
- Recordings were assumed to be 16:9. They came in at 2554×1348, 1.892:1 and other shapes. Fit them inside the slot and pad with transparency or black. Don't stretch them.
- An overlay crowded the layout after the thumbnail shrank and the slots grew. After any size change, check every label, card and arrow at the busiest frame.
- A file was re-sent under a name the reviewer already had open. The player kept the old window, and they watched a stale video. Send each version under a new name.
- An element stayed on top of everything for the whole length (a logo card covering a two-minute export). Check a frame from the middle, not only the start.
