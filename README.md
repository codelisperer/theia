# Theia

Named for the Titaness of sight and shining light, a daughter of Ouranos: Theia makes things
visible. (Until 2026-11-18 it was called camtasia-toolkit.)

Generate Camtasia 2025 or Camtasia Editor (2027) projects from **cvir**, a JSON description of a video. Camtasia then only
has to open the project and export it.

## Status: slice 5 (shapes, lines and trees), not yet checked in Camtasia

Slice 1 compiled stills into a project that Camtasia 2025 opens and re-saves without changing
the timeline (checked 2026-11-17). Slice 2 moved the timeline arithmetic into a typed Coalton
core (`src/core.lisp`). Slice 3 added titles and transitions (checked in Camtasia 2025 on
2026-11-17). Since decision C3 Theia writes projects exactly as Camtasia 2025 saves them: a
re-save changes only the thumbnail, the canvas zoom and the title (round 3, 2026-11-17), and the
same holds for Camtasia Editor projects (`"target": "camtasia-editor"`, round 4, 2026-11-18).
Slice 4 added video, sound, narration spoken by Audiate, and music; round 5 checks it in
Camtasia. Slice 5 added shapes, lines and binary trees that Theia lays out itself; round 7
checks them.

Supported:

- canvas size, frame rate and background colour;
- still images (PNG, JPEG) in scenes of back-to-back shots, with framing `fit`, `fill`,
  `native`, `width`, `height` or `{scale, x, y}`, and scene `duration` and `gap`;
- **transitions**: a shot's `transition_in` and `transition_out` (`"fade"` from or to black,
  `{"dissolve": s}`, or `{"type": NAME, "duration": s}` with any of Camtasia 2025's 179
  transition names), and a scene's `transition`, used across each cut between its shots that do
  not set their own (`"fade"` there dips through black);
- **text overlays** (`"kind": "text"`) with a plain-string `text`, a named `style`, a `position`
  (`center`, `upper-third`, `lower-third`, `top`, `bottom`, `left`, `right`, the four corners,
  or `{x, y}` in pixels from the centre, +y up), `start` and `duration` in seconds within the
  scene (default: until the scene ends), and `fade_in`/`fade_out`. Overlays that overlap in time
  go on separate tracks above the photos;
- top-level `styles` with `font`, `size`, `weight` (regular or bold), `color`,
  `outline {color, width}`, `align`, `box [width, height]` and `extends`;
- **video shots** (MP4, MOV, M4V): `in` (seconds into the video), `audio` `"mute"` (the
  default) or `"keep"` (Camtasia's linked video and sound), and `gain_db` for kept sound;
- **automatic shot lengths**: a shot without a `duration` (or with `"auto"`) shares the scene's
  spare time with the other automatic shots in proportion to its `weight`; a video shot can
  last `{"until": "media_end"}`;
- **narration**: top-level `narration` with a `voice` (`{"engine": "audiate", "id": ...}`, ids
  from Audiate's `--list-voices`, or `{"engine": "file"}` for recordings) and `segments` of
  `text` to speak or an `audio` recording, each with an `id` and optional `gain`. A scene speaks
  segments by id (`"narration": "N1"` or a list) after its `lead_in` and before its `pad`, and
  lasts as long as that takes. Narration goes on the bottom track. Text is spoken by Audiate's
  headless command line and cached under `~/.theia/cache/tts/`, so a rebuild costs no quota;
- **music**: top-level `music` beds (WAV) with `start`, `end` (default: the end of the video),
  `in`, `gain_db`, `fade_in` and `fade_out`, on the top track;
- **shapes** (`"kind": "shape"`): an `ellipse`, `rectangle` or `triangle` filling `rect`
  `[x, y, width, height]` (the centre from canvas centre, +y up), with a fill `color`, an
  `outline {color, width}` and optional `text` in a `style` (unstyled text is sized to the
  shape);
- **lines** (`"kind": "line"`) `from` `[x, y]` `to` `[x, y]`, with `color` and `thickness`;
- **binary trees** (`"kind": "tree"`): `nodes` listed in the order they appear, each with an
  `id`, an optional `label`, and the `parent` and `side` (`left` or `right`) it hangs from.
  Theia lays the tree out in its `rect` (default: most of the canvas), so no two nodes overlap
  and a node keeps its place as the tree grows, and reveals one node and its edge every `every`
  seconds (default 1; a node's own `at` overrides it). `node {size, color, outline}`,
  `edge {color, thickness}` and a label `style` set the look. A tree is one Group clip on the
  timeline, with a track per edge, circle and label inside it;
- **word anchors**: an overlay's `start` or a tree node's `at` can be a spoken word,
  `{"at_word": "thirty"}`, instead of seconds. Theia finds the word in Audiate's word timings
  for the scene's narration (without case or punctuation; several words match as a phrase), so
  the overlay or node appears exactly when it is said. `segment` names the segment to look in,
  `occurrence` picks a later repeat, `edge` `"end"` uses the end of the word, and `offset` adds
  seconds. Recordings have no word timings, so anchors need narration spoken from text.

Any other cvir 0.1 feature (captions, word anchors on music, music ducking and looping, MP3, image
overlays, arrows, rounded rectangles, text runs with their own styles, behaviors, motion, speed) is **refused** with a
`not supported yet` error naming the JSON path. Nothing is silently dropped.

The schema for the whole of cvir 0.1 is [`docs/cvir.schema.json`](docs/cvir.schema.json).

## Use

    theia validate VIDEO.cvir.json
    theia build VIDEO.cvir.json OUT-DIR [--name NAME] [--force]
    theia demo OUT-DIR [--force]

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
    cons bin                # dump a native bin/theia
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
