# camtasia-toolkit

Generate Camtasia 2025 projects from **cvir**, a JSON description of a video. Camtasia then only
has to open the project and export it.

## Status: slice 2

Slice 1 compiled stills into a project that Camtasia 2025 opens and re-saves without changing
the timeline (checked 2026-11-17). Slice 2 moved the timeline arithmetic into a typed Coalton
core (`src/core.lisp`); the output is the same as slice 1's.

Supported: canvas size, frame rate and background colour; still images (PNG, JPEG); scenes of
back-to-back shots; framing `fit`, `fill`, `native`, `width`, `height` or
`{scale, x, y}`; scene `duration` and `gap`. Any other cvir 0.1 feature (narration, music,
captions, overlays, transitions, video, motion) is **refused** with a `not supported yet`
error naming the JSON path. Nothing is silently dropped.

The schema for the whole of cvir 0.1 is [`docs/cvir.schema.json`](docs/cvir.schema.json).

## Use

    camtasia-toolkit validate VIDEO.cvir.json
    camtasia-toolkit build VIDEO.cvir.json OUT-DIR [--name NAME] [--force]
    camtasia-toolkit demo OUT-DIR [--force]

`build` writes `OUT-DIR/NAME.tscproj/`, a folder holding copies of the media and the project
file `NAME.tscproj`. Open that file with Camtasia 2025
(`C:\Program Files\TechSmith\Camtasia 2025\CamtasiaStudio.exe`, then File > Open; a newer
Camtasia may own the file association).

Exit codes: 0 ok, 1 the cvir document was rejected, 2 usage error, 3 other failure.

A minimal cvir file:

```json
{
  "cvir": "0.1",
  "title": "Hello",
  "canvas": { "width": 1920, "height": 1080, "fps": 30 },
  "assets": { "photo": "photo.jpg" },
  "scenes": [ { "shots": [ { "asset": "photo", "duration": 4, "framing": "fit" } ] } ]
}
```

Relative asset paths resolve against `asset_root` (itself relative to the cvir file), or the
cvir file's folder.

## Develop

    cons build              # compile
    cons test               # run tests (check the "Did N checks" line)
    cons demo OUT=<folder>  # build the generated demo project into <folder>
    cons repl               # SBCL REPL with the tree on the path
    cons bin                # dump a native bin/camtasia-toolkit
    cons                    # list all targets

Built on Ouranos (see `ouranos.pin`): jzon for JSON, `aion/path`, `aion/fs`, `aion/log`,
clingon, fiveam.

## Provenance

The format analysis, the cvir design and this code were produced with AI agents (Claude) working
under Bob's direction. Bob owns every decision and checks each generated project in Camtasia
himself.

## Commits

No `Co-Authored-By` trailers naming an AI assistant -- see `AGENTS.md` (Attribution) for
where AI's role is recorded instead. A `commit-msg` hook enforces it; wire it once, after
`git init`:

    git config core.hooksPath .githooks

Scaffolded by `cons init`.
