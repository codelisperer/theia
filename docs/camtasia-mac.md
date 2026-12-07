# Camtasia for Mac: what a separate project found

These findings come from a separate project that wrote Camtasia projects from a JSON timeline with a Python script, between 2026-11-09 and 2026-12-04. The person with the licence opened every generated project in **Camtasia 2026.2.5 for Mac**. The projects were 1920×1080 at 30 fps, and held stills (PNG) and silent ProRes 4444 videos with alpha on named tracks. Nothing here has been checked against theia's own output yet. That is the first thing to test (see the end).

## The same as theia's `camtasia-editor` target
Camtasia for Mac 2026.2.5 saves **format `"version": "10.0"`**, the same version as Camtasia Editor 2027 on Windows. Comparing a Mac-saved project with `tests/golden/demo-2027.tscproj` shows the same:
- top-level keys, in the same order (`title` … `editRate`, `authoringClientName`, `sourceBin`, `timeline`, `metadata`);
- `editRate` 705,600,000;
- `timeline` keys and order (`id`, `sceneTrack`, `trackAttributes`, `parameters`, `captionAttributes`, `gain`, `legacyAttenuateAudioMix`, `backgroundColor`);
- `IMFile` keys and order;
- source track keys, including `tag 0` and an empty `parameters`;
- clip metadata starting with `audiateLinkedSession ""`, `clipSpeedAttribute` and `colorAttribute`;
- videos in a container measured in milliseconds (`range [0, 20000]`, `editRate 1000` for a 20 s MOV), as `probe.lisp` already does;
- `lastMod` in UTC (`20261109T201132` for a file saved at 15:11 Eastern).

## Different on the Mac
| | Camtasia for Mac 2026.2.5 | theia `camtasia-editor` (Windows 2027) |
|---|---|---|
| Bundle | a folder `NAME.cmproj/` holding `project.tscproj`, `media/`, `recordings/` | a folder `NAME.tscproj/` holding `NAME.tscproj` and the media |
| `src` in the sourceBin | `"./media/<file>"`. Camtasia puts imported video in `media/<unix timestamp>/<file>` and stills in `media/`. A flat `media/<file>` worked for both. | the bare file name |
| `authoringClientName` | `{"name": "Camtasia", "platform": "Mac", "version": "2026.2.5"}` | `"platform": "Windows"`, `"2027.0.0"` |
| Still image source track | `editRate 600`, `bitDepth 0` | `editRate 10000000`, `bitDepth 24` |
| Video source track (ProRes 4444, no audio) | `type 0`, `editRate 1000`, `sampleRate 30` (the frame rate), `bitDepth 0` | probed per stream |
| `timeAdded` | local time with microseconds, `20261109T151255.412109` | blank in the golden file |
| `IMFile` metadata | also `default-width`, `default-height`, `default-translation0/1/2` (typed doubles), `default-scale "1"`, `effectApplied "none"`, `lockAspectRatio true` | the three keys above only |
| Project `metadata` | `RulerGuidesX`, `RulerGuidesY`, `RulerShowing`, `commandCount`, `firstMedia`, `hasNotifiedAboutHFRMedia`, `projectDuration "MM:SS"`, optional `ProjectThumbnail` (base64 PNG) | `AutoSaveFile`, `CanvasZoom`, `Date`, `HardlinkProjectMedia`, `IsAutoSave`, `IsStandalone`, `Language`, `ProfileName`, ruler keys, `Title`, `audioNarrationNotes`, `calloutStyle` |
| Per-user files | `docPrefs` and `bookmarks.plist` in the bundle (window state, absolute paths). A bundle with only `project.tscproj`, `media/` and an empty `recordings/` opened cleanly. | |

A `VMFile` saved on the Mac had the keys `id, _type, src, trackNumber, attributes, parameters, effects, start, duration, mediaStart, mediaDuration, scalar, metadata, animationTracks` (no `trimStartSum`), with `mediaDuration` equal to `duration` at normal speed and `scalar 1`.

## Proven on the Mac
Opened with no warnings and exported correctly:
- stills added to the Media Bin of an existing project;
- a whole timeline of still and video clips on named tracks (55 clips on 5 tracks, 4:41);
- projects written from scratch, by cloning the entries of a Mac-saved template;
- silent ProRes 4444 clips with alpha stacked over stills, with the alpha honoured;
- reading a project back into the timeline: a round trip gave identical clips.

Not tried on the Mac: transitions, keyframes, callouts, text, captions, markers, groups, speed changes, audio.

## Working with Camtasia on a Mac
- `pgrep -x Camtasia` tells you whether it is running. A zero-byte `~project.tscproj` inside the bundle means the project is open. Camtasia rewrites `project.tscproj` when it saves, so nothing else should write to a project while it is open.
- **No command line**: the app bundle has only `Camtasia` and `CamtasiaSupport.app`, with no export or batch flags.
- **AppleScript does not work** (`Resources/CamtasiaGo.sdef`, every entry hidden). Tested on a throwaway project: `name`, `path` and `playheadTime` of `document 1` and `count tracks of project of document 1` work. Every project property and `count medias of track N` fail with "AppleEvent handler failed" (-10000). `add <file> at time <s>` fails with -1700 whether the file is given as a POSIX file, an alias or a path. The dictionary names `exportToFile:`, but that method exists nowhere in the app's code. So import means writing the project file, and export is done by hand in Camtasia or by compositing the same description with ffmpeg.
- An ffmpeg composite of the same timeline matched a Camtasia for Mac export at SSIM 0.992 (worst frame 0.989), and rendered 4:41 in 41 s. When nothing Camtasia-only has been added, that composite can be the final file.
- ffmpeg can't read Camtasia `.trec` recordings. Export them to MP4 from Camtasia first.

## A Mac test round for theia
To find out whether theia's output opens on the Mac, and what Camtasia for Mac changes on re-save:
1. Build the demo with `--target camtasia-editor`, rename the bundle to `NAME.cmproj/` and the project file to `project.tscproj`, and move the media into `media/` with `src` set to `./media/<file>`.
2. Have the licence holder open it in Camtasia for Mac, save, and quit.
3. Diff the re-saved `project.tscproj` against what theia wrote. Expect at least the metadata keys and the still source tracks in the table above to change.
4. If it opens and the differences are only the ones listed, a `camtasia-mac` target is the 10.0 writer with the bundle layout, `src` prefix, client name, still source track values, clip `default-*` metadata and project metadata of this page. Record the outcome in CLAUDE.md like the Windows rounds.
