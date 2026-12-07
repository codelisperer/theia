# <Video name> (<ticket>)

<One or two sentences: what the video is, where it plays (booth TV, website, sales deck), its length limit, whether it has sound, and the deadline.> Owners: <names>. Read `README.md`, then `storyboard.md` and `NOTES.md`.

## How the video is defined
- `timelines/*.json` is the source of truth (format: `timelines/SCHEMA.md`). Clips are full frame; anything that moves or resizes is built by `tools/composite.py` from a `timelines/*.layout.json`.
- Graphics are HTML in `graphics/src/`. Animations draw one frame per `?t=<seconds>`. Never edit a rendered PNG or MOV: change the source and re-render. New graphics get an id in `STILLS` or `ANIMS` in `tools/<pipeline>.py`.
- External recordings live on <shared storage>, synced into `inputs/media/`, and are listed and screened in `inputs/manifest.json`.

## The loop
`check` → `render` → `preview` → watch `build/preview/<name>.mp4` (pull frames at what changed and look at them) → commit on a feature branch → push → merge request. Raise `revision` for every version handed over. `export` makes the final file. `build-camtasia` writes a new Camtasia project for <licence holder>.

## Git
- Branches: `feature/<ticket>-<topic>`. `main` and `developer` are protected: merge requests only. No force pushes.
- Commit messages: `type(scope): [<ticket>] summary`, one line.
- Don't commit renders, recordings or exports.
- Push, merge, upload or email only when <owner> says so.

## Rules
- **Camtasia:** only <licence holder> has it. Never change their working `.cmproj` unless asked, and then only with Camtasia quit (`pgrep -x Camtasia`) and the whole `.cmproj` copied to `backups/<timestamp>/` first. Scripts write new projects only.
- **Media:** never delete or overwrite a recording or a delivered file. New files get new names. A FINAL is moved to `backups/` before it's replaced.
- **Nothing sensitive on screen or in git:** no credentials, connection strings, host names, IP addresses, personal data, customer data or CUI. Record against mock data. Every new input is screened and gets a manifest entry before it goes on a timeline. Flag any frame that shows something sensitive.
- **Claims must be true on the recording date.** Unconfirmed claims carry the visible claim tag, and the export refuses them. Don't strengthen the wording. New wording nobody has approved is marked `[PLACEHOLDER: <who>]`.
- **Writing:** plain, specific, short. <Project spellings and banned words, e.g. exact event and partner spellings; no "seamless", "unlock" or emoji.> Captions short enough to read from <distance>.
- Keep the video under <N> s.
- Log what you made, and what's waiting on whom, in `NOTES.md`. Record feedback items in `change-list.md`.

## Know-how
The `video-production` Claude skill (in theia: `.claude/skills/video-production/`) holds what has been learned: HTML animation rendering, ffmpeg recipes and export profiles, recordings, the Camtasia file format and its dead ends, review and delivery. Read the relevant reference before you start.
