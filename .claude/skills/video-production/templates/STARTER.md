# Starting a new video project

A layout that worked for a script-built video project with a Python pipeline (`tools/video.py`: doctor, ids, check, render, preview, export, build-camtasia, read-camtasia). With theia, the cvir file takes the place of `timelines/` and `build-camtasia`.

## Layout
```
<project>/
  AGENTS.md            from templates/AGENTS.md, filled in (CLAUDE.md can just say "Read AGENTS.md")
  README.md            setup and each person's loop
  storyboard.md        scenes, times, text, visuals, claims to confirm (⚠)
  change-list.md       feedback items with IDs and the revision that did each
  NOTES.md             dated log, plus "Waiting on <person>" sections
  timelines/
    SCHEMA.md          the timeline format
    <name>.json
    <name>.layout.json composite layouts (not timelines: skip them in the timeline check)
  graphics/src/        HTML pages, anim.js, logos, brand assets
  inputs/
    README.md          where recordings live, and the screening rules
    manifest.json      {"files": [...]}: one screened entry per external file
    media/             link to the synced shared folder (ignored by git)
  tools/
    video.py            doctor, ids, check, render, preview, export, build-camtasia, read-camtasia
    render-anim.sh
    composite.py       if any picture-in-picture moves
    camtasia-template/ only if Camtasia is used
    versions.txt
  build/  exports/  backups/  camtasia/     all ignored by git
```

## What a copied pipeline script needs changed
- `STILLS`, `ANIMS`, `CARDS`, `PLACEHOLDERS`, and `DRAFT_ANIMS` (the claim-tagged animations): empty them and register the new project's graphics.
- `WRITING_RULES`: the new project's banned words and spellings.
- `MAX_LEN`, `W`, `H`, `FPS`: if it isn't a 1920×1080, 30 fps loop of at most 300 s. A new size or frame rate also needs a new Camtasia template.
- The background and logo used for animation review MP4s.
- The doctor's font list.

## `.gitignore` essentials
`build/ exports/ backups/ inputs/media/ /camtasia/`, every media extension (`*.mp4 *.mov *.trec *.wav …`), and inside any `.cmproj`: `media/ recordings/ docPrefs bookmarks.plist ~*`.

## CI (GitLab example)
Standard-library Python only: no rendering, no secrets, no artefacts.
```yaml
check:
  image: python:3.12-slim
  script:
    - python3 -m py_compile tools/video.py
    - python3 -m json.tool inputs/manifest.json > /dev/null
    - for f in timelines/*.layout.json; do python3 -m json.tool "$f" > /dev/null; done
    - for f in timelines/*.json; do case "$f" in *.layout.json) continue;; esac; python3 tools/video.py check --no-hash "$f"; done
```

## Machine setup (Mac)
`brew install git ffmpeg` and `brew install --cask google-chrome font-inter font-jetbrains-mono`. Python 3.9+ standard library only. Node is needed only for `serve.mjs` and `shoot.mjs`. Ask before installing anything.
