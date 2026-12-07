# Review, versions and delivery

## Before showing anyone
- Watch the preview yourself first: pull frames at every moment that changed, plus the busiest frame (the most elements on screen) and the loop point. Look for overlaps, clipped text, things on screen too long, and anything sensitive.
- When the person reviewing is relaying another reviewer ("the client wants…"), make their change exactly, and offer anything else you noticed as a question. Don't add it unasked.
- Say what changed, at which time codes, and what still waits on whom.

## Versions
- Timelines have a `revision`. Raise it by one for each version you hand over. Exports and projects are named `<name>-r<rev>`, and nothing is ever overwritten.
- A revision that isn't ready (placeholders, unconfirmed claims) exports as `-DRAFT`.
- **FINAL** is a label, not a revision: `--label FINAL` writes `<name>-FINAL.mp4/.mov/.cmproj`. Before replacing a FINAL, move the old one to `backups/<timestamp>-<rev>-<what>-final/`. The log records which revision and which recording each FINAL was.
- Keep a change list (`change-list.md`) with an ID per request (A1, J9, K3…), who asked for it, and the revision that did it.
- Log every change in the project's NOTES (date, revision, what, and who asked), plus a "Waiting on" section per person.

## Sending files
- Put deliverables where the person shares from (`~/Downloads`), with the revision in the name. Never send a new file under a name they already opened, because a player window left open shows the old one.
- For a quick look, a contact sheet PNG often beats a video.
- Share links, uploads, MRs and emails only after the user says so. Questions for someone outside the session go through whoever relays them.

## Trade-show booth / TV playback
- Silent loop, 5 minutes or less, readable from 3 m. Large type, few words, each caption on screen long enough to read twice.
- The loop seam: the end card should match the opening card, so the restart doesn't jump (check SSIM between the last and first frames).
- Give a one-loop file and an hour-long repeat (`--repeat 13`), H.264 High 4.1 with a silent audio track. Test on the actual player if you can, since TVs vary in which codecs, levels and audio-less files they accept.
- Don't put details that may change (booth number, dates) into a graphic that is hard to update.

## Website video
- Encode for the web (`ffmpeg-recipes.md`): no audio, `+faststart`, CRF 23–28, plus a poster JPEG from a representative frame.
- Markup that worked:
  ```html
  <video data-loop-video muted loop playsinline controls preload="none"
         poster="images/x-poster.jpg" width="1920" height="1080"
         aria-label="Video, no sound: what it shows">
    <source src="videos/x.mp4" type="video/mp4">
  </video>
  ```
  A small script plays it only while it's on screen (IntersectionObserver), switches `preload` to auto when it first comes into view, respects `prefers-reduced-motion`, and doesn't restart a video the visitor paused.
- When a video replaces something on a page, check what else depended on it (scripts like d3 that only that element used, build tools and docs that pointed at the page).
- **Check locally before handing over**: serve with byte ranges (`scripts/serve.mjs`). Safari won't play `<video>` from a server without range support (`python -m http.server` has none). Take screenshots at 1440 and 390 px wide, in dark and light (`scripts/shoot.mjs`), and play the video in Safari and Chrome.
- Stop local servers when the review is over, or when the user asks.
- Website repos have their own rules (who may push, merge or deploy). Follow the repo's CLAUDE.md or AGENTS.md. Never deploy to production from a session.
