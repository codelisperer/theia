# CLAUDE.md -- Theia (formerly camtasia-toolkit)

Project constitution for Claude-enabled editors. Always loaded, so keep it light: anything
not specific to THIS project belongs in AGENTS.md, not here.

@AGENTS.md

**AGENTS.md** (imported above, installed by `cons init` / `cons conform`) is canonical --
the DAG, house style, Coalton gotchas, the data layer, build/test, the evidence rules, and
the no-AI-trailer rule for commits. Follow it; do not restate it here.

## What this is

Theia compiles **cvir**, a JSON description of a video (canvas, assets, scenes,
shots; schema in `docs/cvir.schema.json`), into a Camtasia 2025 project bundle
(`NAME.tscproj/` folder holding the media and the `NAME.tscproj` JSON). Camtasia then only has
to open and export it. Pipeline: `ir` (parse and validate) → `build` (resolve, probe, copy:
the effectful shell) → `tscproj` (pure compiler) → `json` (ordered output).

## Project-local notes

- Config/env via cons: secrets in `.env` (gitignored), every key documented in
  `.env.example`, loaded with `cons/env:load-dotenv`.
- **Unsupported is an error, not a no-op.** Valid cvir that the compiler cannot honour yet
  signals `cvir-unsupported` with the JSON path. Never silently drop a feature.
- **Emit Camtasia's "safe" key set** (every key Camtasia writes itself) until a smaller set
  has been seen to open in Camtasia. Key order follows Camtasia's files (`json.lisp`).
- Times: 705,600,000 ticks/s, frame-snapped, laid out in whole frames so rounding never
  accumulates. Ids are dense: sourceBin 1..n, timeline n+1, clips after.
- Translation is pixels from canvas centre with **+y up**; scale is relative to the source's
  own pixels.
- **No real media and no client data in the repo.** Tests and `cons demo` generate PNGs
  (`png.lisp`).
- Only Bob opens generated projects in Camtasia. Agents do not launch Camtasia or Audiate.
- The placement arithmetic is in the typed Coalton core, `src/core.lisp` (slice 2): the shell
  resolves the IR (seconds to whole frames, assets to sourceBin ids and pixel sizes), calls
  `core:plan`, and writes JSON from the placed clips, overlays and transitions. New arithmetic about the timeline goes
  in the core; reading files, probing and JSON stay in CL. Every list the shell passes into
  the core is wrapped in `boundary:check-elements`.
- Callouts copy the key set and order of the title Camtasia 2025 wrote when it re-saved test T2
  (round 1). The transition names in `ir.lisp` are only names, listed from the thumbnails of
  Camtasia 2025 (25.0); nothing of TechSmith's is copied, and nothing at build or test time
  needs Camtasia installed.
- Camtasia 2025 round-trip findings (2026-11-17), to apply when video and audio arrive: clip
  durations must be whole frames, rounded down to fit the media; clip ids are numbered in track
  order; a source's `lastMod` is UTC.
- Round trip (round 2, decision C3): we write what Camtasia 2025 writes on re-save, so a re-save
  changes only the thumbnail, canvas zoom and title. That means every clip's metadata gets
  `audiateLinkedSession ""`, a scale of 1 is left out, `trimStartSum` sits after `trackNumber`,
  scale goes before crop, colour channels are rounded to 15 significant digits, and a Dissolve
  gets `Offset.x`/`Offset.y` (`*transition-parameters*` in `tscproj.lisp`). Other transitions'
  extra parameters aren't known yet; add them to that table when a re-save shows them.
- Two targets, per project (cvir `"target"`, or `--target` on the CLI): `camtasia-2025` (format
  9.0, the default) and `camtasia-2027` alias `camtasia-editor` (format 10.0). 10.0 is 9.0 plus
  empty `parameters` on the timeline, each track and each source track, `tag 0` on each source
  track, and `HardlinkProjectMedia false` in the metadata (Bob's Editor Save As, 2026-11-18).
  Both have a golden file. Check new kinds of clip in both versions.
- Slice 4 (2026-11-18): tracks bottom to top are narration (only if any), shots, overlays,
  music. A video that keeps its sound is a UnifiedMedia (wrapper, VMFile, AMFile: three ids);
  key orders come from Camtasia's own saves (round-1 T2, Bob's FF project). Media probing is
  ours (`probe.lisp`): WAV in samples; an MP4/MOV track with an edit list as the list's length
  at the movie's timescale, otherwise its own duration at its own timescale (checked on 35
  videos, round 5); display width from `pasp`. Gains are single precision printed to 15 digits.
  Narration goes through `narrate:speak` (Audiate CLI, cached); tests bind
  `narrate:*synthesizer*` to a fake, so nothing at test time needs Audiate. Running the real
  CLI uses Bob's TechSmith quota: Bob allowed it on 2026-11-18; keep it to real builds.
- Slice 5 (2026-11-18): shapes and lines are "remix" callouts with the def keys of Camtasia's
  own templates (`_analysis/shape-callouts.md` in Bob's Camtasia folder); a line is an `arrow`
  with no head or tail, drawn from the clip's position to `tail-x/y`. Clips on one track can't
  overlap in time, so a shape with text and a tree are a `Group` clip with one inner track per
  piece (edges, then circles, then labels), as the templates package shapes. A group takes
  several ids (`ResolvedOverlay`'s last field), its own first, then its pieces bottom track up.
  The tree layout is in the core (`tree-columns`, `tree-positions`): in-order rank for the
  column, depth for the row. Round 6 (2026-11-21) confirmed it in Camtasia: a generated
  Group opens and re-saves as written, a line joins its position to `tail-x/y` (relative, +y
  up), and text inside a shape's def is kept but not drawn, so labels stay separate callouts.
- Word anchors (2026-11-21): `build` reads each spoken segment's Audiate words file onto its
  source (`source-words`); `tscproj` resolves every overlay start and tree node `at` to frames
  before planning (`overlay-timings`, kept on the layout), counting a scene's segments back to
  back from its lead-in as the core's `voices-from` does. Change one, change the other.
- Camtasia for Mac (2026.2.5) also saves format 10.0, but with a `.cmproj` bundle, `./media/` paths
  and different metadata and still-image source tracks: `docs/camtasia-mac.md`, from a separate
  project's generated projects, not yet checked against theia's output. Making the media a video
  uses (HTML graphics, ffmpeg previews, recordings, delivery) is in the `video-production` skill.
- `tests/golden/demo.tscproj` pins the whole demo project, key order included, with the
  build-time timestamps blanked. An intended output change updates it with
  `(theia/tests::update-golden)`, and the golden diff is reviewed in the same commit.
