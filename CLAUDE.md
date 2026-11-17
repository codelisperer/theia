# CLAUDE.md -- camtasia-toolkit

Project constitution for Claude-enabled editors. Always loaded, so keep it light: anything
not specific to THIS project belongs in AGENTS.md, not here.

@AGENTS.md

**AGENTS.md** (imported above, installed by `cons init` / `cons conform`) is canonical --
the DAG, house style, Coalton gotchas, the data layer, build/test, the evidence rules, and
the no-AI-trailer rule for commits. Follow it; do not restate it here.

## What this is

camtasia-toolkit compiles **cvir**, a JSON description of a video (canvas, assets, scenes,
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
- Slice 2 (planned): the typed Coalton core for the resolved IR, once Bob has confirmed the
  slice-1 output opens.
