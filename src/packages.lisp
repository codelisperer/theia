;;;; packages.lisp --- theia package definitions.
;;;;
;;;; Package-per-module; :local-nicknames over long prefixes.
;;;;
;;;; The pipeline, one package per stage:
;;;;   ir       cvir JSON -> validated IR structs (signals CVIR-ERROR)
;;;;   time     seconds -> Camtasia ticks, frame-snapped
;;;;   core     the typed Coalton core: resolved scenes -> placed clips (ids, ticks, scale)
;;;;   probe    image dimensions read from file headers
;;;;   json     ordered JSON objects for jzon (key order matches Camtasia's own files)
;;;;   tscproj  pure compiler: validated IR + probed sources -> .tscproj JSON tree
;;;;   build    the effectful shell: resolve asset paths, probe, copy media, write the bundle
;;;;   theia   the CLI

(cl:defpackage #:theia/json
  (:use #:cl)
  (:local-nicknames (#:jzon #:com.inuoe.jzon))
  (:documentation "Ordered JSON objects, written by jzon in the order they were built.")
  (:export #:jobj #:jobj-p #:jobj-pairs #:obj #:arr #:jget #:write-json-file #:to-json-string))

(cl:defpackage #:theia/time
  (:use #:cl)
  (:documentation "Camtasia's timeline unit: 705,600,000 ticks per second, snapped to frames.")
  (:export #:+edit-rate+ #:supported-fps-p #:ticks-per-frame #:seconds->frames
           #:frames->ticks #:seconds->ticks))

(cl:defpackage #:theia/core
  (:use #:coalton #:coalton-prelude)
  (:local-nicknames (#:lst #:coalton-library/list))
  (:documentation "The typed core, in Coalton and free of IO: resolved scenes (whole frames,
sourceBin ids, probed pixel sizes) in, clips placed on the timeline out. The CL shell builds
and reads its values only through the MAKE-* functions and the accessors exported here.")
  (:export #:framing-from #:framing-scale #:anchor-x #:anchor-y
           #:make-canvas #:ticks-per-frame #:make-transition
           #:make-shot #:make-fixed-length #:make-auto-length #:make-overlay #:make-voice
           #:tree-columns #:tree-positions
           #:make-scene #:make-music
           #:resolvedshot #:resolvedoverlay #:resolvedvoice #:resolvedscene #:resolvedmusic
           #:plan #:plan-clips #:plan-overlays #:plan-transitions #:plan-audio #:plan-track-count
           #:clip-id #:clip-tag #:clip-source-id #:clip-track #:clip-start #:clip-duration
           #:clip-scale #:clip-x #:clip-y #:clip-media-start #:clip-linked
           #:audio-tag #:audio-kind #:audio-track #:audio-id #:audio-start #:audio-duration
           #:audio-media-start
           #:overlay-tag #:overlay-track #:overlay-id #:overlay-start #:overlay-duration
           #:transition-track #:transition-name #:transition-ticks #:transition-left
           #:transition-right))

(cl:defpackage #:theia/ir
  (:use #:cl)
  (:local-nicknames (#:jzon #:com.inuoe.jzon)
                    (#:tm #:theia/time))
  (:documentation "The cvir authoring IR: parse a cvir JSON document and validate it into
structs. Anything malformed signals CVIR-ERROR naming the JSON path; anything valid in cvir 0.1
that this compiler does not handle yet signals CVIR-UNSUPPORTED (a subtype).")
  (:export #:cvir-error #:cvir-error-path #:cvir-error-message #:cvir-unsupported
           #:fail #:unsupported #:path-key #:path-index
           #:parse-cvir #:parse-cvir-file
           #:video #:video-title #:video-description #:video-target #:video-asset-root #:video-canvas
           #:parse-target #:*targets*
           #:video-assets #:video-scenes
           #:canvas #:canvas-width #:canvas-height #:canvas-fps #:canvas-background
           #:canvas-loudness #:canvas-normalize
           #:asset #:asset-key #:asset-src
           #:scene #:scene-id #:scene-shots #:scene-gap #:scene-duration
           #:shot #:shot-asset #:shot-duration #:shot-framing #:shot-transition-in
           #:shot-in #:shot-weight #:shot-audio #:shot-gain-db #:shot-path
           #:scene-narration #:scene-lead-in #:scene-pad
           #:video-narration #:video-music
           #:voice #:voice-engine #:voice-id
           #:segment #:segment-id #:segment-text #:segment-audio #:segment-voice #:segment-gain
           #:segment-path
           #:narration #:narration-voice #:narration-normalize #:narration-segments
           #:music #:music-asset #:music-start #:music-end #:music-in #:music-gain-db
           #:music-fade-in #:music-fade-out #:music-path
           #:asset-src-for
           #:shot-transition-out #:scene-transition #:scene-overlays
           #:transition #:transition-name #:transition-seconds #:*transition-names*
           #:video-styles
           #:text-style #:text-style-font #:text-style-size #:text-style-color
           #:text-style-weight #:text-style-outline-color #:text-style-outline-width
           #:text-style-align #:text-style-box
           #:overlay #:overlay-text #:overlay-style #:overlay-position #:overlay-start
           #:overlay-duration #:overlay-fade-in #:overlay-fade-out #:overlay-path
           #:overlay-kind #:overlay-spec
           #:shape-spec #:shape-spec-shape #:shape-spec-rect #:shape-spec-fill
           #:shape-spec-outline-color #:shape-spec-outline-width #:shape-spec-label-style
           #:line-spec #:line-spec-from #:line-spec-to #:line-spec-color #:line-spec-thickness
           #:tree-node #:tree-node-id #:tree-node-label #:tree-node-parent #:tree-node-side
           #:tree-node-at #:tree-node-path
           #:word-anchor #:word-anchor-p #:word-anchor-word #:word-anchor-segment
           #:word-anchor-occurrence #:word-anchor-edge #:word-anchor-offset #:word-anchor-path
           #:tree-spec #:tree-spec-nodes #:tree-spec-rect #:tree-spec-node-size
           #:tree-spec-node-fill #:tree-spec-node-outline-color #:tree-spec-node-outline-width
           #:tree-spec-edge-color #:tree-spec-edge-thickness #:tree-spec-every
           #:tree-spec-label-style #:*default-text-style* #:merge-styles #:make-text-style
           #:framing #:make-framing #:framing-kind #:framing-scale #:framing-x #:framing-y
           #:shot-asset-src #:shots-length #:scene-length))

(cl:defpackage #:theia/probe
  (:use #:cl)
  (:documentation "Media facts read straight from file headers (no external tools).")
  (:export #:probe-error #:image-dimensions #:image-file-p
           #:media-info #:media-info-tracks #:media-file-p #:audio-file-p #:video-file-p
           #:media-seconds #:media-has #:media-size
           #:media-track #:media-track-kind #:media-track-range #:media-track-edit-rate
           #:media-track-width #:media-track-height #:media-track-sample-rate
           #:media-track-bit-depth #:media-track-channels))

(cl:defpackage #:theia/png
  (:use #:cl)
  (:documentation "A tiny PNG writer for generated test and demo media.")
  (:export #:write-png #:png-octets #:framed-card #:crc32 #:adler32))

(cl:defpackage #:theia/wav
  (:use #:cl)
  (:documentation "A tiny WAV writer for generated test and demo audio.")
  (:export #:write-wav #:chord))

(cl:defpackage #:theia/narrate
  (:use #:cl)
  (:local-nicknames (#:jzon #:com.inuoe.jzon))
  (:documentation "Narration text to speech through Audiate's headless command line, cached by
voice and text under ~/.theia/cache/tts/ so a rebuild never spends quota twice.")
  (:export #:speak #:narration-error #:narration-error-message #:*synthesizer*
           #:*cache-directory* #:cache-key))

(cl:defpackage #:theia/tscproj
  (:use #:cl)
  (:local-nicknames (#:ir #:theia/ir)
                    (#:probe #:theia/probe)
                    (#:tm #:theia/time)
                    (#:core #:theia/core)
                    (#:boundary #:aion/boundary)
                    (#:j #:theia/json))
  (:documentation "Pure compiler from a validated IR plus probed sources to the Camtasia 2025
.tscproj v9.0 JSON tree. No IO: file facts arrive in SOURCE structs.")
  (:export #:source #:make-source #:source-src #:source-file-name #:source-words #:source-width
           #:source-height #:source-last-mod #:source-time-added #:source-kind #:source-tracks
           #:source-normalize #:segment-src
           #:compile-project #:framing-scale-factor))

(cl:defpackage #:theia/build
  (:use #:cl)
  (:local-nicknames (#:ir #:theia/ir)
                    (#:narrate #:theia/narrate)
                    (#:probe #:theia/probe)
                    (#:tsc #:theia/tscproj)
                    (#:j #:theia/json)
                    (#:path #:aion/path)
                    (#:fs #:aion/fs)
                    (#:png #:theia/png)
                    (#:wav #:theia/wav)
                    (#:jzon #:com.inuoe.jzon)
                    (#:log #:aion/log))
  (:documentation "The effectful shell: read the IR, resolve and probe media, copy it into the
bundle and write NAME.tscproj/NAME.tscproj.")
  (:export #:build-project #:project-name #:sanitize-name #:write-demo #:+demo-cvir+))

(cl:defpackage #:theia
  (:use #:cl)
  (:local-nicknames (#:env #:cons/env)
                    (#:ir #:theia/ir)
                    (#:build #:theia/build))
  (:documentation "theia: generate Camtasia projects from cvir JSON.")
  (:export #:version #:main #:cli-command #:run-cli #:demo))
