;;;; tscproj.lisp --- pure compiler: validated IR + probed sources -> .tscproj JSON tree.
;;;;
;;;; Target: Camtasia 2025 (Windows), project format "9.0". The layout and the defaults below are
;;;; copied from projects Camtasia itself wrote (the "safe" key set). Camtasia 2025 accepts a
;;;; smaller set (round 1, 2026-11-17), but writing the full set means a re-save changes less.
;;;;
;;;; Invariants this module keeps:
;;;; - every time is integer ticks at 705,600,000/s, on a frame boundary;
;;;; - ids are dense and sequential: sourceBin 1..n, then the timeline, then clips walking the
;;;;   tracks in order (Camtasia renumbers that way when it saves);
;;;; - a still image clip has mediaDuration 1 (one "frame" of a still source);
;;;; - scale is relative to the source's own pixels; translation is pixels from canvas centre,
;;;;   +y up.
;;;;
;;;; The placement arithmetic (ids, ticks, tracks, scale, anchors, transition edges) is in the
;;;; typed Coalton core, theia/core. This file resolves the IR into the core's types
;;;; (seconds become whole frames, assets become sourceBin ids and pixel sizes), calls
;;;; CORE:PLAN, checks what can only be checked in frames, and turns the plan into Camtasia's
;;;; JSON.
;;;;
;;;; Round trip (round 2, 2026-11-17): the key order and the extra keys below are those Camtasia
;;;; 2025 writes when it re-saves one of our projects, so a re-save changes only the project
;;;; metadata (thumbnail, zoom, title).
;;;;
;;;; Supported: still images back to back on track 0, scene by scene; transitions into, out of
;;;; and between them; text overlays as callouts on the tracks above.

(cl:in-package #:theia/tscproj)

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

(defun d (x)
  "X as a double: Camtasia writes these fields as JSON reals (1920.0, not 1920)."
  (float x 1d0))

(defun target-format (target)
  "TARGET's project format version and authoring client version, as Camtasia writes them."
  (ecase target
    (:camtasia-2025 (values "9.0" "2025.0.1"))
    (:camtasia-2027 (values "10.0" "2027.0.0"))))

(defun when-2027 (target value)
  "VALUE for a Camtasia 2027 (format 10.0) project, :OMIT for 2025. Format 10.0 adds a few
always-empty keys (Bob's Save As of our round-3 project in the Camtasia Editor, 2026-11-18)."
  (if (eq target :camtasia-2027) value :omit))

(defun base-name (file-name)
  "FILE-NAME without its last extension: Camtasia's clip 'ident'."
  (let ((dot (position #\. file-name :from-end t)))
    (if (and dot (plusp dot)) (subseq file-name 0 dot) file-name)))

;;; ---------------------------------------------------------------------------------------------
;;; Resolving the IR into the core's types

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
  "The index in SOURCES of the file SHOT's asset resolved to."
  (let ((src (ir:shot-asset-src video shot)))
    (or (position src sources :key #'source-src :test (lambda (s list) (member s list :test #'string=)))
        (error "No resolved source for ~S; the shell must resolve every shot's asset." src))))

(defun transition-frames (transition fps)
  "TRANSITION's length in whole frames; 0 for NIL, a cut."
  (if transition (tm:seconds->frames (ir:transition-seconds transition) fps) 0))

(defun core-transition (transition fps)
  "TRANSITION, an IR transition or NIL for a cut, as the core's Transition."
  (if transition
      (core:make-transition (ir:transition-name transition) (transition-frames transition fps))
      (core:make-transition "" 0)))

(defun check-shot-transitions (scene scene-path fps)
  "Signal a CVIR-ERROR when a transition is longer than a clip it sits on. The core places
transitions; this checks that they fit, because only the shell knows where in the document
they came from."
  (loop :for (shot next) :on (ir:scene-shots scene)
        :for j :from 0
        :for path := (ir:path-index (ir:path-key scene-path "shots") j)
        :for frames := (tm:seconds->frames (ir:shot-duration shot) fps)
        :do (when (> (+ (transition-frames (ir:shot-transition-in shot) fps)
                        (transition-frames (ir:shot-transition-out shot) fps))
                     frames)
              (ir:fail path "its transitions in and out are longer than the shot"))
            (when (and next
                       (ir:scene-transition scene)
                       (null (ir:shot-transition-out shot))
                       (null (ir:shot-transition-in next))
                       (> (transition-frames (ir:scene-transition scene) fps)
                          (min frames (tm:seconds->frames (ir:shot-duration next) fps))))
              (ir:fail (ir:path-key scene-path "transition")
                        "the transition is longer than shot ~D or shot ~D next to it" j (1+ j)))))

(defun line-count (text)
  "How many lines TEXT shows as a callout. Counted on CALLOUT-TEXT's output, so LF, CR and CRLF
breaks each count once, exactly as they are written into the callout."
  (1+ (count #\Return (callout-text text))))

(defun overlay-box (overlay canvas)
  "OVERLAY's callout box as (width height) in pixels: its style's box, or five sixths of the
canvas width and enough height for its lines of text at the style's size."
  (let ((style (ir:overlay-style overlay)))
    (or (ir:text-style-box style)
        (list (* 5/6 (ir:canvas-width canvas))
              (round (* (ir:text-style-size style)
                        (+ (* 14/10 (line-count (ir:overlay-text overlay))) 6/10)))))))

(defun overlay-offset (overlay canvas box)
  "The (x y) offset from canvas centre of OVERLAY, whose box is BOX."
  (let ((position (ir:overlay-position overlay)))
    (if (consp position)
        (list (d (car position)) (d (cdr position)))
        (let ((anchor (string-downcase (symbol-name position))))
          (list (core:anchor-x anchor (ir:canvas-width canvas) (ir:canvas-height canvas)
                               (d (first box)))
                (core:anchor-y anchor (ir:canvas-height canvas) (d (second box))))))))

(defun resolve-shot (video shot sources fps)
  "SHOT as a core ResolvedShot: its sourceBin id, the source's pixel size, and frames."
  (let* ((index (source-for video shot sources))
         (source (nth index sources))
         (framing (ir:shot-framing shot)))
    (core:make-shot (1+ index)
                    (source-width source)
                    (source-height source)
                    (tm:seconds->frames (ir:shot-duration shot) fps)
                    (core-framing framing)
                    (d (ir:framing-x framing))
                    (d (ir:framing-y framing))
                    (core-transition (ir:shot-transition-in shot) fps)
                    (core-transition (ir:shot-transition-out shot) fps))))

(defun resolve-overlay (overlay tag fps)
  "OVERLAY as a core ResolvedOverlay carrying TAG, so the plan's placement can be matched back to
it. An overlay that lasts to the scene end has frames 0 and until-end true."
  (let ((duration (ir:overlay-duration overlay)))
    (core:make-overlay tag
                       (tm:seconds->frames (ir:overlay-start overlay) fps)
                       (if (eq duration :scene-end) 0 (tm:seconds->frames duration fps))
                       (eq duration :scene-end)
                       (tm:seconds->frames (ir:overlay-fade-in overlay) fps)
                       (tm:seconds->frames (ir:overlay-fade-out overlay) fps))))

(defun resolve-scenes (video sources overlays)
  "VIDEO's scenes as core ResolvedScenes. OVERLAYS is a vector of every IR overlay in document
order; an overlay's index in it is the tag the core hands back."
  (let ((fps (ir:canvas-fps (ir:video-canvas video))))
    (loop :for scene :in (ir:video-scenes video)
          :for i :from 0
          :do (check-shot-transitions scene (ir:path-index "scenes" i) fps)
          :collect (core:make-scene
                    (boundary:check-elements
                     (loop :for shot :in (ir:scene-shots scene)
                           :collect (resolve-shot video shot sources fps))
                     'core:resolvedshot :function 'core:make-scene :argument 'shots)
                    (if (ir:scene-duration scene) (tm:seconds->frames (ir:scene-duration scene) fps) 0)
                    (tm:seconds->frames (ir:scene-gap scene) fps)
                    (core-transition (ir:scene-transition scene) fps)
                    (boundary:check-elements
                     (loop :for overlay :in (ir:scene-overlays scene)
                           :collect (resolve-overlay overlay (position overlay overlays) fps))
                     'core:resolvedoverlay :function 'core:make-scene :argument 'overlays)))))

(defun check-placed-overlay (placed overlay fps)
  "Signal a CVIR-ERROR when OVERLAY, as the core PLACED it, has no time on screen or fades for
longer than it lasts."
  (let ((frames (floor (core:overlay-duration placed) (tm:ticks-per-frame fps)))
        (path (ir:overlay-path overlay)))
    (when (<= frames 0)
      (ir:fail (ir:path-key path "start") "the overlay starts at or after the end of its scene"))
    (when (> (+ (tm:seconds->frames (ir:overlay-fade-in overlay) fps)
                (tm:seconds->frames (ir:overlay-fade-out overlay) fps))
             frames)
      (ir:fail path "its fades in and out are longer than the overlay"))))

(defun plan-video (video sources first-id)
  "The core's plan for VIDEO, after the checks that need it. Returns the plan and the vector of
IR overlays its tags index."
  (let* ((canvas (ir:video-canvas video))
         (overlays (coerce (loop :for scene :in (ir:video-scenes video)
                                 :append (ir:scene-overlays scene))
                           'simple-vector))
         (plan (core:plan (core:make-canvas (ir:canvas-width canvas) (ir:canvas-height canvas)
                                            (ir:canvas-fps canvas))
                          (boundary:check-elements (resolve-scenes video sources overlays)
                                                   'core:resolvedscene
                                                   :function 'core:plan :argument 'scenes)
                          first-id)))
    (dolist (placed (core:plan-overlays plan))
      (check-placed-overlay placed (aref overlays (core:overlay-tag placed))
                            (ir:canvas-fps canvas)))
    (values plan overlays)))

;;; ---------------------------------------------------------------------------------------------
;;; JSON

(defun color-array (rgba)
  "RGBA, a list of four 0-255 integers, as a JSON array."
  (apply #'j:arr rgba))

(defun image-source-entry (id source target)
  "The sourceBin entry for SOURCE, a still image, as Camtasia writes one for TARGET."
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
                                        "tag" (when-2027 target 0)
                                        "metaData" (format nil "~A;" (source-file-name source))
                                        "parameters" (when-2027 target (j:obj))))
           "metadata" (j:obj "timeAdded" (source-time-added source)))))

(defun clip-metadata ()
  "The metadata object every clip carries: no Audiate session, speed not changed, no colour
label."
  (j:obj "audiateLinkedSession" ""
         "clipSpeedAttribute" (j:obj "type" "bool" "value" nil)
         "colorAttribute" (j:obj "type" "color" "value" (j:arr 0 0 0 0))))

(defun image-clip (clip source)
  "The IMFile JSON for CLIP, a core PlacedClip, showing SOURCE."
  (let ((scale (core:clip-scale clip))
        (x (core:clip-x clip))
        (y (core:clip-y clip)))
    (j:obj "id" (core:clip-id clip)
           "_type" "IMFile"
           "src" (core:clip-source-id clip)
           "trackNumber" 0
           "trimStartSum" 0
           "attributes" (j:obj "ident" (base-name (source-file-name source)))
           ;; Camtasia leaves out a parameter at its default: no translation at the centre, no
           ;; scale at 1.
           "parameters" (j:obj "translation0" (if (zerop x) :omit x)
                               "translation1" (if (zerop y) :omit y)
                               "scale0" (if (= scale 1) :omit scale)
                               "scale1" (if (= scale 1) :omit scale)
                               "geometryCrop0" 0d0 "geometryCrop1" 0d0
                               "geometryCrop2" 0d0 "geometryCrop3" 0d0)
           "effects" (j:arr)
           "start" (core:clip-start clip)
           "duration" (core:clip-duration clip)
           "mediaStart" 0
           "mediaDuration" 1
           "scalar" 1
           "metadata" (clip-metadata)
           "animationTracks" (j:obj))))

(defun utf-16-length (string)
  "STRING's length in UTF-16 code units, which is how Camtasia counts text ranges."
  (loop :for c :across string :sum (if (> (char-code c) #xFFFF) 2 1)))

(defun callout-text (text)
  "TEXT with each line break (LF, CR or CRLF) written as one carriage return, as Camtasia
stores them."
  (with-output-to-string (out)
    (let ((i 0) (n (length text)))
      (loop :while (< i n)
            :do (let ((c (char text i)))
                  (cond ((char= c #\Return)
                         (write-char #\Return out)
                         (when (and (< (1+ i) n) (char= (char text (1+ i)) #\Newline))
                           (incf i)))
                        ((char= c #\Newline) (write-char #\Return out))
                        (t (write-char c out)))
                  (incf i))))))

(defun significant-15 (x)
  "X, a rational, rounded to 15 significant decimal digits, as a double. Camtasia prints its
doubles that way, so 74/255 is 0.290196078431373, not the shortest round-trip 0.2901960784313726."
  (if (zerop x)
      0d0
      (let ((exponent (loop :with e := 0
                            :until (and (<= (expt 10 e) (abs x)) (< (abs x) (expt 10 (1+ e))))
                            :do (if (< (abs x) (expt 10 e)) (decf e) (incf e))
                            :finally (return e))))
        (let ((unit (expt 10 (- exponent 14))))
          (d (* (round x unit) unit))))))

(defun channel (rgba index)
  "Channel INDEX (0 red .. 3 alpha) of RGBA as a double from 0 to 1, as callouts store colours."
  (significant-15 (/ (nth index rgba) 255)))

(defun text-run (name end value type)
  "One textAttributes run: attribute NAME set to VALUE (of Camtasia valueType TYPE) for UTF-16
range 0 to END, i.e. the whole text."
  (j:obj "name" name "rangeEnd" end "rangeStart" 0 "value" value "valueType" type))

(defun text-callout (placed overlay canvas)
  "The Callout JSON for OVERLAY, placed by the core as PLACED. The key set and order are those
of the title Camtasia 2025 wrote when it re-saved round-1 test T2."
  (let* ((style (ir:overlay-style overlay))
         (text (callout-text (ir:overlay-text overlay)))
         (end (utf-16-length text))
         (color (ir:text-style-color style))
         (outline (ir:text-style-outline-color style))
         (weight (ir:text-style-weight style))
         (box (overlay-box overlay canvas))
         (offset (overlay-offset overlay canvas box))
         (x (first offset))
         (y (second offset)))
    (j:obj "id" (core:overlay-id placed)
           "_type" "Callout"
           "def" (j:obj "kind" "remix"
                        "shape" "text"
                        "style" "basic"
                        "corner-radius" 8d0
                        "enable-ligatures" 1d0
                        "height" (d (second box))
                        "line-spacing" 0d0
                        "text-stroke-alignment" 2d0
                        "text-stroke-color-alpha" (channel outline 3)
                        "text-stroke-color-blue" (channel outline 2)
                        "text-stroke-color-green" (channel outline 1)
                        "text-stroke-color-red" (channel outline 0)
                        "text-stroke-width" (d (ir:text-style-outline-width style))
                        "width" (d (first box))
                        "word-wrap" 1d0
                        "horizontal-alignment" (ir:text-style-align style)
                        "resize-behavior" "resizeText"
                        "text" text
                        "vertical-alignment" "center"
                        "font" (j:obj "color-blue" (channel color 2)
                                      "color-green" (channel color 1)
                                      "color-red" (channel color 0)
                                      "size" (d (ir:text-style-size style))
                                      "tracking" 0d0
                                      "name" (ir:text-style-font style)
                                      "weight" (if (= weight 700) "Bold" "Regular"))
                        "textAttributes"
                        (j:obj "type" "textAttributeList"
                               "keyframes"
                               (j:arr (j:obj "endTime" 0
                                             "time" 0
                                             "value" (j:arr
                                                      (text-run "fontName" end (ir:text-style-font style) "string")
                                                      (text-run "fontSize" end (d (ir:text-style-size style)) "double")
                                                      (text-run "fgColor" end (format nil "(~{~D~^,~})" color) "color")
                                                      (text-run "fontWeight" end weight "int")
                                                      (text-run "fontItalic" end 0 "int")
                                                      (text-run "underline" end 0 "int")
                                                      (text-run "strikethrough" end 0 "int")
                                                      (text-run "kerning" end 0d0 "double"))
                                             "duration" 0))))
           "attributes" (j:obj "ident" "" "autoRotateText" t)
           "parameters" (j:obj "translation0" (if (zerop x) :omit x)
                               "translation1" (if (zerop y) :omit y)
                               "geometryCrop0" 0d0 "geometryCrop1" 0d0
                               "geometryCrop2" 0d0 "geometryCrop3" 0d0)
           "effects" (j:arr)
           "start" (core:overlay-start placed)
           "duration" (core:overlay-duration placed)
           "mediaStart" 0
           "mediaDuration" (core:overlay-duration placed)
           "scalar" 1
           "metadata" (clip-metadata)
           "animationTracks" (j:obj))))

(defparameter *transition-parameters*
  '(("Dissolve" "Offset.x" 0d0 "Offset.y" 0d0))
  "Per-transition parameters Camtasia 2025 adds to a transition's attributes, before the common
ones, when it saves the project (round 2: Dissolve gains Offset.x/y; Fade, FadeThroughBlack and
Glow gain nothing). A name missing here is written with the common attributes only.")

(defun transition-json (transition)
  "The JSON for TRANSITION, a core PlacedTransition. Only rightMedia is a fade in, only leftMedia a
fade out, both a transition across the cut between them."
  (let ((left (core:transition-left transition))
        (right (core:transition-right transition))
        (name (core:transition-name transition)))
    (j:obj "name" name
           "duration" (core:transition-ticks transition)
           "leftMedia" (if (zerop left) :omit left)
           "rightMedia" (if (zerop right) :omit right)
           "attributes" (apply #'j:obj
                               (append (rest (assoc name *transition-parameters* :test #'string=))
                                       (list "bypass" nil "reverse" nil "trivial" nil
                                             "useAudioPreRoll" t "useVisualPreRoll" t))))))

(defun track-attributes ()
  "One timeline.trackAttributes entry: an unnamed, unlocked, audible, visible track."
  (j:obj "ident" "" "audioMuted" nil "videoHidden" nil "magnetic" nil "matte" 0 "solo" nil
         "metadata" (j:obj "IsLocked" "False" "WinTrackHeight" "56")))

(defun caption-attributes ()
  "Camtasia 2025's default caption settings, as written into every new project."
  (j:obj "enabled" t "fontName" "Arial" "fontSize" 64
         "backgroundColor" (j:arr 0 0 0 191) "foregroundColor" (j:arr 255 255 255 255)
         "lang" "en" "alignment" 0 "defaultFontSize" t "opacity" 0.5d0
         "backgroundEnabled" t "backgroundOnlyAroundText" t))

(defun tracks-json (video sources plan overlays)
  "One JSON track per track of PLAN: the shots on track 0, the overlays above, each track with
its transitions."
  (let ((canvas (ir:video-canvas video)))
    (coerce
     (loop :for track :from 0 :below (core:plan-track-count plan)
           :collect
           (let ((medias (if (zerop track)
                             (mapcar (lambda (clip)
                                       (image-clip clip (nth (1- (core:clip-source-id clip)) sources)))
                                     (core:plan-clips plan))
                             (loop :for placed :in (core:plan-overlays plan)
                                   :when (= track (core:overlay-track placed))
                                     :collect (text-callout placed
                                                            (aref overlays (core:overlay-tag placed))
                                                            canvas))))
                 (transitions (loop :for transition :in (core:plan-transitions plan)
                                    :when (= track (core:transition-track transition))
                                      :collect (transition-json transition))))
             (j:obj "trackIndex" track
                    "medias" (coerce medias 'simple-vector)
                    "transitions" (if transitions (coerce transitions 'simple-vector) :omit)
                    "parameters" (when-2027 (ir:video-target video) (j:obj)))))
     'simple-vector)))

(defun compile-project (video sources &key (date "") (title (ir:video-title video)))
  "The .tscproj JSON tree for VIDEO, in the format of VIDEO's target. SOURCES lists the probed
files in sourceBin order; DATE is the metadata timestamp string. Pure: everything it needs from
the outside arrives as arguments."
  (let* ((target (ir:video-target video))
         (canvas (ir:video-canvas video))
         (fps (ir:canvas-fps canvas))
         (n (length sources))
         (timeline-id (1+ n)))
    (multiple-value-bind (plan overlays) (plan-video video sources (+ n 2))
     (multiple-value-bind (format-version client-version) (target-format target)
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
             "version" format-version
             "editRate" tm:+edit-rate+
             "authoringClientName" (j:obj "name" "Camtasia" "platform" "Windows"
                                          "version" client-version)
             "sourceBin" (coerce (loop :for source :in sources :for id :from 1
                                       :collect (image-source-entry id source target))
                                 'simple-vector)
             "timeline" (j:obj "id" timeline-id
                               "sceneTrack" (j:obj "scenes"
                                                   (j:arr (j:obj "csml"
                                                                 (j:obj "tracks"
                                                                        (tracks-json video sources plan overlays)))))
                               "trackAttributes" (coerce (loop :repeat (core:plan-track-count plan)
                                                               :collect (track-attributes))
                                                         'simple-vector)
                               "parameters" (when-2027 target (j:obj))
                               "captionAttributes" (caption-attributes)
                               "gain" 1d0
                               "legacyAttenuateAudioMix" nil
                               "backgroundColor" (color-array (ir:canvas-background canvas)))
             "metadata" (j:obj "AutoSaveFile" ""
                               "CanvasZoom" (j:obj "type" "int" "value" 60)
                               "Date" date
                               "HardlinkProjectMedia" (when-2027 target (j:obj "type" "bool" "value" nil))
                               "IsAutoSave" (j:obj "type" "bool" "value" nil)
                               "IsStandalone" (j:obj "type" "bool" "value" t)
                               "Language" "ENU"
                               "ProfileName" ""
                               "RulerGuidesX" (j:arr)
                               "RulerGuidesY" (j:arr)
                               "RulerShowing" (j:obj "type" "bool" "value" nil)
                               "Title" title
                               "audioNarrationNotes" ""
                               "calloutStyle" "Basic"))))))
