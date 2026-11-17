;;;; tscproj.lisp --- pure compiler: validated IR + probed sources -> .tscproj JSON tree.
;;;;
;;;; Target: Camtasia 2025 (Windows), project format "9.0". The layout and the defaults below are
;;;; copied from projects Camtasia itself wrote (the "safe" key set). The smaller "minimal" key
;;;; set is not used until Camtasia has been seen to accept it.
;;;;
;;;; Invariants this module keeps:
;;;; - every time is integer ticks at 705,600,000/s, on a frame boundary;
;;;; - ids are dense and sequential: sourceBin 1..n, then the timeline, then clips in order;
;;;; - a still image clip has mediaDuration 1 (one "frame" of a still source);
;;;; - scale is relative to the source's own pixels; translation is pixels from canvas centre,
;;;;   +y up.
;;;;
;;;; Slice 1 compiles still images, back to back on one track, one scene after another.
;;;;
;;;; Since slice 2 the placement arithmetic (ids, ticks, scale) is in the typed Coalton core,
;;;; camtasia-toolkit/core. This file resolves the IR into the core's types (seconds become
;;;; whole frames, assets become sourceBin ids and pixel sizes), calls CORE:LAYOUT, and turns
;;;; the placed clips into Camtasia's JSON.

(cl:in-package #:camtasia-toolkit/tscproj)

(defstruct source
  "One sourceBin entry, as the shell resolved and probed it.
SRC is the IR src string(s) that resolve to this file; FILE-NAME is its bare name inside the
bundle."
  (src '() :type list)
  (file-name "" :type string)
  (width 0 :type (integer 0))
  (height 0 :type (integer 0))
  (last-mod "" :type string)
  (time-added "" :type string))

(defun d (x) (float x 1d0))

(defun base-name (file-name)
  "FILE-NAME without its last extension: Camtasia's clip 'ident'."
  (let ((dot (position #\. file-name :from-end t)))
    (if (and dot (plusp dot)) (subseq file-name 0 dot) file-name)))

(defun core-framing (framing)
  "FRAMING, an IR framing, as the core's Framing."
  (core:framing-from (ecase (ir:framing-kind framing)
                       (:fit "fit") (:fill "fill") (:native "native")
                       (:width "width") (:height "height") (:custom "custom"))
                     (d (ir:framing-scale framing))))

(defun framing-scale-factor (framing width height canvas-width canvas-height)
  "The uniform scale, a double, that places a WIDTH x HEIGHT source on the canvas as FRAMING
asks. Computed by the core."
  (core:framing-scale (core-framing framing) width height canvas-width canvas-height))

(defun source-for (video shot sources)
  (let ((src (ir:shot-asset-src video shot)))
    (or (position src sources :key #'source-src :test (lambda (s list) (member s list :test #'string=)))
        (error "No resolved source for ~S; the shell must resolve every shot's asset." src))))

(defun color-array (rgba) (apply #'j:arr rgba))

(defun image-source-entry (id source)
  (let ((rect (j:arr 0 0 (source-width source) (source-height source))))
    (j:obj "id" id
           "src" (source-file-name source)
           "rect" rect
           "lastMod" (source-last-mod source)
           "loudnessNormalization" t
           "sourceTracks" (j:arr (j:obj "range" (j:arr 0 1)
                                        "type" 1
                                        "editRate" 10000000
                                        "trackRect" (j:arr 0 0 (source-width source) (source-height source))
                                        "sampleRate" 0
                                        "bitDepth" 24
                                        "numChannels" 0
                                        ;; "Not measured" sentinels; a still has no audio.
                                        "integratedLUFS" 100d0
                                        "peakLevel" -1d0
                                        "metaData" (format nil "~A;" (source-file-name source))))
           "metadata" (j:obj "timeAdded" (source-time-added source)))))

(defun image-clip (clip source)
  "The IMFile JSON for CLIP, a core PlacedClip, showing SOURCE."
  (let ((scale (core:clip-scale clip))
        (x (core:clip-x clip))
        (y (core:clip-y clip)))
    (j:obj "id" (core:clip-id clip)
           "_type" "IMFile"
           "src" (core:clip-source-id clip)
           "trackNumber" 0
           "attributes" (j:obj "ident" (base-name (source-file-name source)))
           "parameters" (j:obj "translation0" (if (zerop x) :omit x)
                               "translation1" (if (zerop y) :omit y)
                               "geometryCrop0" 0d0 "geometryCrop1" 0d0
                               "geometryCrop2" 0d0 "geometryCrop3" 0d0
                               "scale0" scale "scale1" scale)
           "effects" (j:arr)
           "start" (core:clip-start clip)
           "duration" (core:clip-duration clip)
           "mediaStart" 0
           "mediaDuration" 1
           "scalar" 1
           "trimStartSum" 0
           "metadata" (j:obj "clipSpeedAttribute" (j:obj "type" "bool" "value" nil)
                             "colorAttribute" (j:obj "type" "color" "value" (j:arr 0 0 0 0)))
           "animationTracks" (j:obj))))

(defun track-attributes ()
  (j:obj "ident" "" "audioMuted" nil "videoHidden" nil "magnetic" nil "matte" 0 "solo" nil
         "metadata" (j:obj "IsLocked" "False" "WinTrackHeight" "56")))

(defun caption-attributes ()
  (j:obj "enabled" t "fontName" "Arial" "fontSize" 64
         "backgroundColor" (j:arr 0 0 0 191) "foregroundColor" (j:arr 255 255 255 255)
         "lang" "en" "alignment" 0 "defaultFontSize" t "opacity" 0.5d0
         "backgroundEnabled" t "backgroundOnlyAroundText" t))

(defun resolve-scenes (video sources)
  "VIDEO's scenes as core ResolvedScenes: durations in whole frames, each shot's asset as its
1-based sourceBin id with the source's pixel size."
  (let ((fps (ir:canvas-fps (ir:video-canvas video))))
    (flet ((frames (seconds) (tm:seconds->frames seconds fps)))
      (loop :for scene :in (ir:video-scenes video)
            :collect (core:make-scene
                      (boundary:check-elements
                       (loop :for shot :in (ir:scene-shots scene)
                             :collect (let* ((index (source-for video shot sources))
                                             (source (nth index sources))
                                             (framing (ir:shot-framing shot)))
                                        (core:make-shot (1+ index)
                                                        (source-width source)
                                                        (source-height source)
                                                        (frames (ir:shot-duration shot))
                                                        (core-framing framing)
                                                        (d (ir:framing-x framing))
                                                        (d (ir:framing-y framing)))))
                       'core:resolvedshot :function 'core:make-scene :argument 'shots)
                      (if (ir:scene-duration scene) (frames (ir:scene-duration scene)) 0)
                      (frames (ir:scene-gap scene)))))))

(defun layout-clips (video sources first-id)
  "The visual clips of VIDEO as JSON, in timeline order, ids from FIRST-ID."
  (let* ((canvas (ir:video-canvas video))
         (placed (core:layout (core:make-canvas (ir:canvas-width canvas) (ir:canvas-height canvas)
                                                (ir:canvas-fps canvas))
                              (boundary:check-elements (resolve-scenes video sources)
                                                       'core:resolvedscene
                                                       :function 'core:layout :argument 'scenes)
                              first-id)))
    (mapcar (lambda (clip) (image-clip clip (nth (1- (core:clip-source-id clip)) sources)))
            placed)))

(defun compile-project (video sources &key (date "") (title (ir:video-title video)))
  "The .tscproj JSON tree for VIDEO. SOURCES lists the probed files in sourceBin order; DATE is
the metadata timestamp string. Pure: everything it needs from the outside arrives as arguments."
  (let* ((canvas (ir:video-canvas video))
         (fps (ir:canvas-fps canvas))
         (n (length sources))
         (timeline-id (1+ n))
         (clips (layout-clips video sources (+ n 2))))
    (j:obj "title" title
           "description" (ir:video-description video)
           "author" ""
           "targetLoudness" (d (ir:canvas-loudness canvas))
           "shouldApplyLoudnessNormalization" (ir:canvas-normalize canvas)
           "videoFormatFrameRate" fps
           "audioFormatSampleRate" 44100
           "allowSubFrameEditing" nil
           "width" (d (ir:canvas-width canvas))
           "height" (d (ir:canvas-height canvas))
           "version" "9.0"
           "editRate" tm:+edit-rate+
           "authoringClientName" (j:obj "name" "Camtasia" "platform" "Windows"
                                        "version" "2025.0.1")
           "sourceBin" (coerce (loop :for source :in sources :for id :from 1
                                     :collect (image-source-entry id source))
                               'simple-vector)
           "timeline" (j:obj "id" timeline-id
                             "sceneTrack" (j:obj "scenes"
                                                 (j:arr (j:obj "csml"
                                                               (j:obj "tracks"
                                                                      (j:arr (j:obj "trackIndex" 0
                                                                                    "medias" (coerce clips 'simple-vector)))))))
                             "trackAttributes" (j:arr (track-attributes))
                             "captionAttributes" (caption-attributes)
                             "gain" 1d0
                             "legacyAttenuateAudioMix" nil
                             "backgroundColor" (color-array (ir:canvas-background canvas)))
           "metadata" (j:obj "AutoSaveFile" ""
                             "CanvasZoom" (j:obj "type" "int" "value" 60)
                             "Date" date
                             "IsAutoSave" (j:obj "type" "bool" "value" nil)
                             "IsStandalone" (j:obj "type" "bool" "value" t)
                             "Language" "ENU"
                             "ProfileName" ""
                             "RulerGuidesX" (j:arr)
                             "RulerGuidesY" (j:arr)
                             "RulerShowing" (j:obj "type" "bool" "value" nil)
                             "Title" title
                             "audioNarrationNotes" ""
                             "calloutStyle" "Basic"))))
