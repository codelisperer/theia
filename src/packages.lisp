;;;; packages.lisp --- camtasia-toolkit package definitions.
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
;;;;   camtasia-toolkit   the CLI

(cl:defpackage #:camtasia-toolkit/json
  (:use #:cl)
  (:local-nicknames (#:jzon #:com.inuoe.jzon))
  (:documentation "Ordered JSON objects, written by jzon in the order they were built.")
  (:export #:jobj #:jobj-p #:jobj-pairs #:obj #:arr #:jget #:write-json-file #:to-json-string))

(cl:defpackage #:camtasia-toolkit/time
  (:use #:cl)
  (:documentation "Camtasia's timeline unit: 705,600,000 ticks per second, snapped to frames.")
  (:export #:+edit-rate+ #:supported-fps-p #:ticks-per-frame #:seconds->frames
           #:frames->ticks #:seconds->ticks))

(cl:defpackage #:camtasia-toolkit/core
  (:use #:coalton #:coalton-prelude)
  (:local-nicknames (#:lst #:coalton-library/list))
  (:documentation "The typed core, in Coalton and free of IO: resolved scenes (whole frames,
sourceBin ids, probed pixel sizes) in, clips placed on the timeline out. The CL shell builds
and reads its values only through the MAKE-* functions and the accessors exported here.")
  (:export #:framing-from #:framing-scale #:anchor-x #:anchor-y
           #:make-canvas #:ticks-per-frame #:make-transition
           #:make-shot #:make-overlay #:make-scene
           #:resolvedshot #:resolvedoverlay #:resolvedscene
           #:plan #:plan-clips #:plan-overlays #:plan-transitions #:plan-track-count
           #:clip-id #:clip-source-id #:clip-start #:clip-duration #:clip-scale #:clip-x
           #:clip-y
           #:overlay-tag #:overlay-track #:overlay-id #:overlay-start #:overlay-duration
           #:transition-track #:transition-name #:transition-ticks #:transition-left
           #:transition-right))

(cl:defpackage #:camtasia-toolkit/ir
  (:use #:cl)
  (:local-nicknames (#:jzon #:com.inuoe.jzon)
                    (#:tm #:camtasia-toolkit/time))
  (:documentation "The cvir authoring IR: parse a cvir JSON document and validate it into
structs. Anything malformed signals CVIR-ERROR naming the JSON path; anything valid in cvir 0.1
that this compiler does not handle yet signals CVIR-UNSUPPORTED (a subtype).")
  (:export #:cvir-error #:cvir-error-path #:cvir-error-message #:cvir-unsupported
           #:fail #:unsupported #:path-key #:path-index
           #:parse-cvir #:parse-cvir-file
           #:video #:video-title #:video-description #:video-asset-root #:video-canvas
           #:video-assets #:video-scenes
           #:canvas #:canvas-width #:canvas-height #:canvas-fps #:canvas-background
           #:canvas-loudness #:canvas-normalize
           #:asset #:asset-key #:asset-src
           #:scene #:scene-id #:scene-shots #:scene-gap #:scene-duration
           #:shot #:shot-asset #:shot-duration #:shot-framing #:shot-transition-in
           #:shot-transition-out #:scene-transition #:scene-overlays
           #:transition #:transition-name #:transition-seconds #:*transition-names*
           #:video-styles
           #:text-style #:text-style-font #:text-style-size #:text-style-color
           #:text-style-weight #:text-style-outline-color #:text-style-outline-width
           #:text-style-align #:text-style-box
           #:overlay #:overlay-text #:overlay-style #:overlay-position #:overlay-start
           #:overlay-duration #:overlay-fade-in #:overlay-fade-out #:overlay-path
           #:framing #:make-framing #:framing-kind #:framing-scale #:framing-x #:framing-y
           #:shot-asset-src #:shots-length #:scene-length))

(cl:defpackage #:camtasia-toolkit/probe
  (:use #:cl)
  (:documentation "Media facts read straight from file headers (no external tools).")
  (:export #:probe-error #:image-dimensions #:image-file-p))

(cl:defpackage #:camtasia-toolkit/png
  (:use #:cl)
  (:documentation "A tiny PNG writer for generated test and demo media.")
  (:export #:write-png #:png-octets #:framed-card #:crc32 #:adler32))

(cl:defpackage #:camtasia-toolkit/tscproj
  (:use #:cl)
  (:local-nicknames (#:ir #:camtasia-toolkit/ir)
                    (#:tm #:camtasia-toolkit/time)
                    (#:core #:camtasia-toolkit/core)
                    (#:boundary #:aion/boundary)
                    (#:j #:camtasia-toolkit/json))
  (:documentation "Pure compiler from a validated IR plus probed sources to the Camtasia 2025
.tscproj v9.0 JSON tree. No IO: file facts arrive in SOURCE structs.")
  (:export #:source #:make-source #:source-src #:source-file-name #:source-width
           #:source-height #:source-last-mod #:source-time-added
           #:compile-project #:framing-scale-factor))

(cl:defpackage #:camtasia-toolkit/build
  (:use #:cl)
  (:local-nicknames (#:ir #:camtasia-toolkit/ir)
                    (#:probe #:camtasia-toolkit/probe)
                    (#:tsc #:camtasia-toolkit/tscproj)
                    (#:j #:camtasia-toolkit/json)
                    (#:path #:aion/path)
                    (#:fs #:aion/fs)
                    (#:png #:camtasia-toolkit/png)
                    (#:log #:aion/log))
  (:documentation "The effectful shell: read the IR, resolve and probe media, copy it into the
bundle and write NAME.tscproj/NAME.tscproj.")
  (:export #:build-project #:project-name #:sanitize-name #:write-demo #:+demo-cvir+))

(cl:defpackage #:camtasia-toolkit
  (:use #:cl)
  (:local-nicknames (#:env #:cons/env)
                    (#:ir #:camtasia-toolkit/ir)
                    (#:build #:camtasia-toolkit/build))
  (:documentation "camtasia-toolkit: generate Camtasia projects from cvir JSON.")
  (:export #:version #:main #:cli-command #:run-cli #:demo))
