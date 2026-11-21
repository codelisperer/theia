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
;;;; Supported: still images and videos back to back, scene by scene, a video with or without
;;;; its own sound; transitions into, out of and between them; text overlays as callouts on the
;;;; tracks above; narration on track 0 below the pictures (spoken by Audiate or recorded); music
;;;; beds with fades on the top track.

(cl:in-package #:theia/tscproj)

(defstruct source
  "One sourceBin entry, as the shell resolved and probed it.
SRC is the IR src string(s) that resolve to this file (spoken narration uses narration:<id>);
FILE-NAME is its bare name inside the bundle. KIND is :IMAGE, :VIDEO or :AUDIO; TRACKS holds a
video's or audio file's streams (PROBE:MEDIA-TRACK). NORMALIZE is the source's
loudnessNormalization: false for narration Audiate has already levelled. WORDS, for speech
Audiate spoke from text, lists its words as (text start end), times in seconds."
  (src '() :type list)
  (file-name "" :type string)
  (kind :image :type (member :image :video :audio))
  (width 0 :type (integer 0))
  (height 0 :type (integer 0))
  (tracks '() :type list)
  (normalize t :type boolean)
  (words '() :type list)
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

(defun decibels->gain (db)
  "DB as Camtasia's linear gain: 0 dB is 1.0, -6 dB about 0.5. Camtasia keeps a gain in single
precision and prints it to 15 digits (-12 dB is 0.251188635826111, round 5), so it is worked
out in single precision here too."
  (expt 10 (/ db 20)))

(defun gain-json (gain)
  "GAIN as a JSON double printed the way Camtasia prints it, to 15 significant digits."
  (significant-15 (rational gain)))

;;; ---------------------------------------------------------------------------------------------
;;; Sources

(defun segment-src (video segment)
  "The src key of SEGMENT's audio: its recording's src, or narration:<id> for spoken text,
which the shell resolves to the cached speech."
  (if (ir:segment-audio segment)
      (ir:asset-src-for video (ir:segment-audio segment))
      (format nil "narration:~A" (ir:segment-id segment))))

(defun source-index (src sources)
  "The index in SOURCES of the file SRC resolved to."
  (or (position src sources :key #'source-src :test (lambda (s list) (member s list :test #'string=)))
      (error "No resolved source for ~S; the shell must resolve every asset." src)))

(defun track-index (source kind)
  "The index in SOURCE's sourceTracks of its first stream of KIND (:video or :audio), or NIL."
  (position kind (source-tracks source) :key #'probe:media-track-kind))

(defun source-seconds (source kind)
  "How long SOURCE's first stream of KIND lasts, in seconds (a rational); 0 without one."
  (let ((track (find kind (source-tracks source) :key #'probe:media-track-kind)))
    (if track (/ (probe:media-track-range track) (probe:media-track-edit-rate track)) 0)))

(defun media-frames (seconds fps)
  "SECONDS of media as whole frames, rounded down: Camtasia trims a clip to the last whole frame
its media fills (round 1: a 4.752 s narration became 142 frames, not 142.56)."
  (floor (* (rational seconds) fps)))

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

(defun transition-frames (transition fps)
  "TRANSITION's length in whole frames; 0 for NIL, a cut."
  (if transition (tm:seconds->frames (ir:transition-seconds transition) fps) 0))

(defun core-transition (transition fps)
  "TRANSITION, an IR transition or NIL for a cut, as the core's Transition."
  (if transition
      (core:make-transition (ir:transition-name transition) (transition-frames transition fps))
      (core:make-transition "" 0)))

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

(defun video-frames-left (shot source fps)
  "How many whole frames of SOURCE's video remain after SHOT's in point."
  (- (media-frames (source-seconds source :video) fps) (tm:seconds->frames (ir:shot-in shot) fps)))

(defun resolve-shot (video shot tag sources fps)
  "SHOT as a core ResolvedShot carrying TAG: its sourceBin id, the source's pixel size, its
length, and for a video its in point and whether its sound is kept. Signals CVIR-ERROR for what
the shot asks of media that cannot give it."
  (let* ((path (ir:shot-path shot))
         (index (source-index (ir:shot-asset-src video shot) sources))
         (source (nth index sources))
         (framing (ir:shot-framing shot))
         (duration (ir:shot-duration shot))
         (video-p (eq (source-kind source) :video))
         (keep (eq (ir:shot-audio shot) :keep)))
    (if video-p
        (let ((left (video-frames-left shot source fps)))
          (when (<= left 0)
            (ir:fail (ir:path-key path "in") "the video is only ~,3F s long"
                     (source-seconds source :video)))
          (when (and (realp duration) (> (tm:seconds->frames duration fps) left))
            (ir:fail (ir:path-key path "duration") "the video has only ~,3F s after its in point"
                     (/ left fps)))
          (when (and keep (null (track-index source :audio)))
            (ir:fail (ir:path-key path "audio") "the video has no sound to keep")))
        (progn
          (when (plusp (ir:shot-in shot))
            (ir:fail (ir:path-key path "in") "only a video shot can start partway into its media"))
          (when (eq duration :media-end)
            (ir:fail (ir:path-key path "duration") "only a video has a media end; give the seconds"))
          (when keep
            (ir:fail (ir:path-key path "audio") "a still picture has no sound to keep"))))
    (core:make-shot tag (1+ index)
                    (source-width source)
                    (source-height source)
                    (cond ((realp duration) (core:make-fixed-length (tm:seconds->frames duration fps)))
                          ((eq duration :media-end)
                           (core:make-fixed-length (video-frames-left shot source fps)))
                          (t (core:make-auto-length (d (ir:shot-weight shot)))))
                    (core-framing framing)
                    (d (ir:framing-x framing))
                    (d (ir:framing-y framing))
                    (core-transition (ir:shot-transition-in shot) fps)
                    (core-transition (ir:shot-transition-out shot) fps)
                    (if video-p (tm:seconds->frames (ir:shot-in shot) fps) 0)
                    (and video-p keep))))

(defun overlay-ids (overlay)
  "How many clip ids OVERLAY takes. Text, a line or a shape without text is one callout. A
shape with text is a Group of the shape and its label (3 ids). A tree of n nodes is a Group of
n - 1 edges, n circles and n labels (3n ids)."
  (ecase (ir:overlay-kind overlay)
    ((:text :line) 1)
    (:shape (if (string= (ir:overlay-text overlay) "") 1 3))
    (:tree (* 3 (length (ir:tree-spec-nodes (ir:overlay-spec overlay)))))))

(defun resolve-overlay (overlay tag start fps)
  "OVERLAY as a core ResolvedOverlay carrying TAG, so the plan's placement can be matched back to
it, starting START frames into its scene. An overlay that lasts to the scene end has frames 0
and until-end true."
  (let ((duration (ir:overlay-duration overlay)))
    (core:make-overlay tag
                       start
                       (if (eq duration :scene-end) 0 (tm:seconds->frames duration fps))
                       (eq duration :scene-end)
                       (tm:seconds->frames (ir:overlay-fade-in overlay) fps)
                       (tm:seconds->frames (ir:overlay-fade-out overlay) fps)
                       (overlay-ids overlay))))

(defun segment-named (video id)
  (find id (ir:narration-segments (ir:video-narration video)) :key #'ir:segment-id :test #'string=))

;;; Word anchors. A scene speaks its segments back to back after its lead-in (the core's
;;; voices-from), so a word's frame in its scene is the lead-in, plus the segments before its
;;; own, plus the word's time in its segment from Audiate's word timings.

(defun segment-source (video segment sources)
  (nth (source-index (segment-src video segment) sources) sources))

(defun word-tokens (text)
  "TEXT as lower-case words with everything but letters and digits removed."
  (remove "" (mapcar (lambda (w) (string-downcase (remove-if-not #'alphanumericp w)))
                     (uiop:split-string text :separator '(#\Space #\Tab #\Newline #\Return)))
          :test #'string=))

(defun find-words (words tokens n)
  "The (start end) seconds of the Nth (from 1) run of TOKENS in WORDS, a source's (text start
end) list; or NIL, with how many runs there are as a second value."
  (let ((found 0))
    (loop :for tail :on words
          :when (and (>= (length tail) (length tokens))
                     (every (lambda (token word) (equal token (first (word-tokens (first word)))))
                            tokens tail))
            :do (incf found)
                (when (= found n)
                  (return-from find-words
                    (list (second (first tail)) (third (nth (1- (length tokens)) tail))))))
    (values nil found)))

(defun anchor-frames (anchor scene video sources fps)
  "The frame, counted from SCENE's start, of the word ANCHOR names in SCENE's narration."
  (let* ((path (ir:word-anchor-path anchor))
         (ids (ir:scene-narration scene))
         (wanted (ir:word-anchor-segment anchor))
         (tokens (word-tokens (ir:word-anchor-word anchor)))
         (left (ir:word-anchor-occurrence anchor))
         (at (tm:seconds->frames (ir:scene-lead-in scene) fps)))
    (when (null ids) (ir:fail path "a word anchor needs narration spoken in its scene"))
    (when (and wanted (not (member wanted ids :test #'string=)))
      (ir:fail (ir:path-key path "segment")
               "segment ~S is not spoken in this scene, which speaks ~{~A~^, ~}" wanted ids))
    (dolist (id ids)
      (let* ((segment (segment-named video id))
             (source (segment-source video segment sources)))
        (when (or (null wanted) (string= wanted id))
          (when (null (source-words source))
            (ir:fail path "segment ~A is a recording; only narration spoken from text has word timings"
                     id))
          (multiple-value-bind (times count) (find-words (source-words source) tokens left)
            (if times
                (let ((frames (+ at (tm:seconds->frames
                                     (+ (if (eq (ir:word-anchor-edge anchor) :end)
                                            (second times)
                                            (first times))
                                        (ir:word-anchor-offset anchor))
                                     fps))))
                  (when (minusp frames)
                    (ir:fail (ir:path-key path "offset") "the offset moves it before the scene starts"))
                  (return-from anchor-frames frames))
                (decf left count))))
        (incf at (media-frames (source-seconds source :audio) fps))))
    (let ((said (- (ir:word-anchor-occurrence anchor) left)))
      (ir:fail (ir:path-key path "at_word") "~S is said ~A in ~A"
               (ir:word-anchor-word anchor)
               (if (zerop said) "nowhere" (format nil "only ~D time~:P" said))
               (if wanted (format nil "segment ~A" wanted) "this scene's narration")))))

(defun moment-frames (moment scene video sources fps)
  "MOMENT, seconds or a word anchor, as frames from SCENE's start."
  (if (ir:word-anchor-p moment)
      (anchor-frames moment scene video sources fps)
      (tm:seconds->frames moment fps)))

(defun overlay-timing (overlay scene video sources fps)
  "When OVERLAY starts, in frames from SCENE's start, and for a tree, as a second value, the
frame (from the tree's start) at which each node appears: its own \"at\" (seconds after the
tree appears, or a word in the narration), or its place in the list times the tree's EVERY."
  (let ((start (moment-frames (ir:overlay-start overlay) scene video sources fps)))
    (values start
            (when (eq (ir:overlay-kind overlay) :tree)
              (let ((spec (ir:overlay-spec overlay)))
                (loop :for node :in (ir:tree-spec-nodes spec)
                      :for i :from 0
                      :for at := (ir:tree-node-at node)
                      :collect (cond ((null at)
                                      (tm:seconds->frames (* i (ir:tree-spec-every spec)) fps))
                                     ((realp at) (tm:seconds->frames at fps))
                                     (t (let ((frames (- (anchor-frames at scene video sources fps)
                                                         start)))
                                          (when (minusp frames)
                                            (ir:fail (ir:word-anchor-path at)
                                                     "the word is said ~,2F s before the tree appears"
                                                     (/ (- frames) fps)))
                                          frames)))))))))

(defun overlay-timings (video sources fps)
  "A table from each overlay of VIDEO to (start-frame . node-frames), see OVERLAY-TIMING."
  (let ((table (make-hash-table :test 'eq)))
    (dolist (scene (ir:video-scenes video) table)
      (dolist (overlay (ir:scene-overlays scene))
        (multiple-value-bind (start nodes) (overlay-timing overlay scene video sources fps)
          (setf (gethash overlay table) (cons start nodes)))))))

(defun resolve-voice (video segment sources fps)
  "SEGMENT as a core ResolvedVoice: its tag (its index among the narration's segments) and its
audio's length in whole frames."
  (let ((source (nth (source-index (segment-src video segment) sources) sources)))
    (core:make-voice (position segment (ir:narration-segments (ir:video-narration video)))
                     (media-frames (source-seconds source :audio) fps))))

(defun resolve-music (video music tag sources fps)
  "MUSIC as a core ResolvedMusic carrying TAG."
  (let* ((source (nth (source-index (ir:asset-src-for video (ir:music-asset music)) sources) sources))
         (in (tm:seconds->frames (ir:music-in music) fps))
         (available (- (media-frames (source-seconds source :audio) fps) in))
         (end (ir:music-end music)))
    (when (<= available 0)
      (ir:fail (ir:path-key (ir:music-path music) "in") "the music is only ~,3F s long"
               (source-seconds source :audio)))
    (core:make-music tag
                     (tm:seconds->frames (ir:music-start music) fps)
                     (if (eq end :video-end) -1 (tm:seconds->frames end fps))
                     in
                     available)))

(defstruct layout
  "What the JSON writer needs: the core's PLAN and the IR items its tags index, each as a vector
in document order: SHOTS (across all scenes), OVERLAYS, SEGMENTS (the narration's) and MUSIC."
  plan shots overlays segments music (target :camtasia-2025) (timings (make-hash-table)))

(defun node-frames (layout overlay)
  "The frame, from its tree's start, at which each node of the tree OVERLAY appears."
  (cdr (gethash overlay (layout-timings layout))))

(defun resolve-scenes (video sources shots overlays timings)
  "VIDEO's scenes as core ResolvedScenes. SHOTS and OVERLAYS are vectors of every IR shot and
overlay in document order; an item's index in its vector is the tag the core hands back.
TIMINGS is the table of OVERLAY-TIMINGS."
  (let ((fps (ir:canvas-fps (ir:video-canvas video))))
    (loop :for scene :in (ir:video-scenes video)
          :collect (core:make-scene
                    (boundary:check-elements
                     (loop :for shot :in (ir:scene-shots scene)
                           :collect (resolve-shot video shot (position shot shots) sources fps))
                     'core:resolvedshot :function 'core:make-scene :argument 'shots)
                    (if (ir:scene-duration scene) (tm:seconds->frames (ir:scene-duration scene) fps) 0)
                    (tm:seconds->frames (ir:scene-gap scene) fps)
                    (core-transition (ir:scene-transition scene) fps)
                    (boundary:check-elements
                     (loop :for overlay :in (ir:scene-overlays scene)
                           :collect (resolve-overlay overlay (position overlay overlays)
                                                     (car (gethash overlay timings)) fps))
                     'core:resolvedoverlay :function 'core:make-scene :argument 'overlays)
                    (boundary:check-elements
                     (loop :for id :in (ir:scene-narration scene)
                           :collect (resolve-voice video (segment-named video id) sources fps))
                     'core:resolvedvoice :function 'core:make-scene :argument 'voices)
                    (tm:seconds->frames (ir:scene-lead-in scene) fps)
                    (tm:seconds->frames (ir:scene-pad scene) fps)))))

(defun scene-of (video shot)
  "The index of the scene SHOT belongs to, and SHOT's index within it."
  (loop :for scene :in (ir:video-scenes video) :for i :from 0
        :for j := (position shot (ir:scene-shots scene))
        :when j :return (values i j)))

(defun check-placed-clips (video layout sources fps)
  "Signal a CVIR-ERROR for what only shows once the core has placed the shots: an automatic shot
left with no time, an automatic video shot longer than its video, or a transition longer than
a clip it sits on. The core places; this checks, because only the shell knows where in the
document each item came from."
  (let ((tpf (tm:ticks-per-frame fps))
        (clips (core:plan-clips (layout-plan layout))))
    (loop :for (clip next) :on clips
          :for shot := (aref (layout-shots layout) (core:clip-tag clip))
          :for path := (ir:shot-path shot)
          :for frames := (floor (core:clip-duration clip) tpf)
          :for source := (nth (1- (core:clip-source-id clip)) sources)
          :do (when (<= frames 0)
                (ir:fail (ir:path-key path "duration")
                         "the scene has no time left for this automatic shot"))
              (when (and (eq (source-kind source) :video)
                         (> frames (video-frames-left shot source fps)))
                (ir:fail (ir:path-key path "duration")
                         "its automatic length, ~,3F s, is longer than the ~,3F s the video has left"
                         (/ frames fps) (/ (video-frames-left shot source fps) fps)))
              (when (> (+ (transition-frames (ir:shot-transition-in shot) fps)
                          (transition-frames (ir:shot-transition-out shot) fps))
                       frames)
                (ir:fail path "its transitions in and out are longer than the shot"))
              (when next
                (let ((following (aref (layout-shots layout) (core:clip-tag next))))
                  (multiple-value-bind (si j) (scene-of video shot)
                    (let ((scene (nth si (ir:video-scenes video))))
                      (when (and (eql si (scene-of video following))
                                 (ir:scene-transition scene)
                                 (null (ir:shot-transition-out shot))
                                 (null (ir:shot-transition-in following))
                                 (> (transition-frames (ir:scene-transition scene) fps)
                                    (min frames (floor (core:clip-duration next) tpf))))
                        (ir:fail (ir:path-key (ir:path-index "scenes" si) "transition")
                                 "the transition is longer than shot ~D or shot ~D next to it"
                                 j (1+ j))))))))))

(defun check-placed-overlay (placed overlay nodes fps)
  "Signal a CVIR-ERROR when OVERLAY, as the core PLACED it, has no time on screen or fades for
longer than it lasts."
  (let ((frames (floor (core:overlay-duration placed) (tm:ticks-per-frame fps)))
        (path (ir:overlay-path overlay)))
    (when (<= frames 0)
      (ir:fail (ir:path-key path "start") "the overlay starts at or after the end of its scene"))
    (when (> (+ (tm:seconds->frames (ir:overlay-fade-in overlay) fps)
                (tm:seconds->frames (ir:overlay-fade-out overlay) fps))
             frames)
      (ir:fail path "its fades in and out are longer than the overlay"))
    (when (eq (ir:overlay-kind overlay) :tree)
      (loop :for node :in (ir:tree-spec-nodes (ir:overlay-spec overlay))
            :for at :in nodes
            :when (>= at frames)
              :do (ir:fail (ir:tree-node-path node)
                           "the node appears ~,2F s into the tree, but the tree is on screen for only ~,2F s"
                           (/ at fps) (/ frames fps))))))

(defun check-placed-music (layout fps)
  "Signal a CVIR-ERROR for a music bed with no time in the video, fades longer than the bed, or
beds that overlap (they share one track)."
  (let ((tpf (tm:ticks-per-frame fps))
        (beds (remove "music" (core:plan-audio (layout-plan layout))
                      :key #'core:audio-kind :test-not #'string=)))
    (loop :for (bed next) :on beds
          :for music := (aref (layout-music layout) (core:audio-tag bed))
          :for frames := (floor (core:audio-duration bed) tpf)
          :do (when (<= frames 0)
                (ir:fail (ir:path-key (ir:music-path music) "start")
                         "the music starts at or after the end of the video"))
              (when (> (+ (tm:seconds->frames (ir:music-fade-in music) fps)
                          (tm:seconds->frames (ir:music-fade-out music) fps))
                       frames)
                (ir:fail (ir:music-path music) "its fades in and out are longer than the music plays"))
              (when (and next (> (+ (core:audio-start bed) (core:audio-duration bed))
                                 (core:audio-start next)))
                (ir:fail (ir:music-path (aref (layout-music layout) (core:audio-tag next)))
                         "it overlaps ~A; music beds play one at a time" (ir:music-path music))))))

(defun plan-video (video sources first-id)
  "The core's LAYOUT for VIDEO, after the checks that need it."
  (let* ((canvas (ir:video-canvas video))
         (fps (ir:canvas-fps canvas))
         (scenes (ir:video-scenes video))
         (shots (coerce (loop :for scene :in scenes :append (ir:scene-shots scene)) 'simple-vector))
         (overlays (coerce (loop :for scene :in scenes :append (ir:scene-overlays scene))
                           'simple-vector))
         (segments (coerce (and (ir:video-narration video)
                                (ir:narration-segments (ir:video-narration video)))
                           'simple-vector))
         (music (coerce (ir:video-music video) 'simple-vector))
         (timings (overlay-timings video sources fps))
         (plan (core:plan (core:make-canvas (ir:canvas-width canvas) (ir:canvas-height canvas) fps)
                          (boundary:check-elements (resolve-scenes video sources shots overlays timings)
                                                   'core:resolvedscene
                                                   :function 'core:plan :argument 'scenes)
                          (boundary:check-elements
                           (loop :for m :across music :for tag :from 0
                                 :collect (resolve-music video m tag sources fps))
                           'core:resolvedmusic :function 'core:plan :argument 'music)
                          first-id))
         (layout (make-layout :plan plan :shots shots :overlays overlays :segments segments
                              :music music :target (ir:video-target video) :timings timings)))
    (check-placed-clips video layout sources fps)
    (dolist (placed (core:plan-overlays plan))
      (let ((overlay (aref overlays (core:overlay-tag placed))))
        (check-placed-overlay placed overlay (node-frames layout overlay) fps)))
    (check-placed-music layout fps)
    layout))

;;; ---------------------------------------------------------------------------------------------
;;; JSON

(defun color-array (rgba)
  "RGBA, a list of four 0-255 integers, as a JSON array."
  (apply #'j:arr rgba))

(defun sample-rate-json (rate)
  "A video frame rate or audio sample rate as Camtasia writes it: an integer, or a reduced
\"num/den\" string for a fractional frame rate (\"2997/100\")."
  (if (integerp rate) rate (format nil "~D/~D" (numerator rate) (denominator rate))))

(defun source-track-json (source target &key (range 1) (type 1) (edit-rate 10000000)
                                             (width 0) (height 0) (sample-rate 0) (bit-depth 24)
                                             (channels 0))
  (j:obj "range" (j:arr 0 range)
         "type" type
         "editRate" edit-rate
         "trackRect" (j:arr 0 0 width height)
         "sampleRate" (sample-rate-json sample-rate)
         "bitDepth" bit-depth
         "numChannels" channels
         ;; "Not measured" sentinels; Camtasia measures the audio itself (round 1).
         "integratedLUFS" 100d0
         "peakLevel" -1d0
         "tag" (when-2027 target 0)
         "metaData" (format nil "~A;" (source-file-name source))
         "parameters" (when-2027 target (j:obj))))

(defun source-entry (id source target)
  "The sourceBin entry for SOURCE, as Camtasia writes one for TARGET: one sourceTracks entry for
a still, one per stream for audio and video."
  (j:obj "id" id
         "src" (source-file-name source)
         "rect" (j:arr 0 0 (source-width source) (source-height source))
         "lastMod" (source-last-mod source)
         "loudnessNormalization" (source-normalize source)
         "sourceTracks"
         (if (eq (source-kind source) :image)
             (j:arr (source-track-json source target :width (source-width source)
                                                     :height (source-height source)))
             (coerce (loop :for track :in (source-tracks source)
                           :collect (source-track-json
                                     source target
                                     :range (probe:media-track-range track)
                                     :type (if (eq (probe:media-track-kind track) :video) 0 2)
                                     :edit-rate (probe:media-track-edit-rate track)
                                     :width (probe:media-track-width track)
                                     :height (probe:media-track-height track)
                                     :sample-rate (probe:media-track-sample-rate track)
                                     :bit-depth (probe:media-track-bit-depth track)
                                     :channels (probe:media-track-channels track)))
                     'simple-vector))
         "metadata" (j:obj "timeAdded" (source-time-added source))))

(defun clip-metadata ()
  "The metadata object every clip carries: no Audiate session, speed not changed, no colour
label."
  (j:obj "audiateLinkedSession" ""
         "clipSpeedAttribute" (j:obj "type" "bool" "value" nil)
         "colorAttribute" (j:obj "type" "color" "value" (j:arr 0 0 0 0))))

(defun visual-parameters (clip)
  "The parameters of a picture clip. Camtasia leaves out a parameter at its default: no
translation at the centre, no scale at 1."
  (let ((scale (core:clip-scale clip))
        (x (core:clip-x clip))
        (y (core:clip-y clip)))
    (j:obj "translation0" (if (zerop x) :omit x)
           "translation1" (if (zerop y) :omit y)
           "scale0" (if (= scale 1) :omit scale)
           "scale1" (if (= scale 1) :omit scale)
           "geometryCrop0" 0d0 "geometryCrop1" 0d0
           "geometryCrop2" 0d0 "geometryCrop3" 0d0)))

(defun image-clip (clip source)
  "The IMFile JSON for CLIP, a core PlacedClip, showing SOURCE."
  (j:obj "id" (core:clip-id clip)
         "_type" "IMFile"
         "src" (core:clip-source-id clip)
         "trackNumber" 0
         "trimStartSum" 0
         "attributes" (j:obj "ident" (base-name (source-file-name source)))
         "parameters" (visual-parameters clip)
         "effects" (j:arr)
         "start" (core:clip-start clip)
         "duration" (core:clip-duration clip)
         "mediaStart" 0
         "mediaDuration" 1
         "scalar" 1
         "metadata" (clip-metadata)
         "animationTracks" (j:obj)))

(defun video-clip (id clip source &key (metadata t))
  "The VMFile JSON for CLIP showing SOURCE's video stream, with id ID. Inside a UnifiedMedia it
has no METADATA. Key order from Camtasia's re-save of round-1 test T2."
  (j:obj "id" id
         "_type" "VMFile"
         "src" (core:clip-source-id clip)
         "trackNumber" (track-index source :video)
         "attributes" (j:obj "ident" (base-name (source-file-name source)))
         "parameters" (visual-parameters clip)
         "effects" (j:arr)
         "start" (core:clip-start clip)
         "duration" (core:clip-duration clip)
         "mediaStart" (core:clip-media-start clip)
         "mediaDuration" (core:clip-duration clip)
         "scalar" 1
         "metadata" (if metadata (clip-metadata) :omit)
         "animationTracks" (j:obj)))

(defun channel-list (source)
  "The channels an audio clip of SOURCE uses, as Camtasia writes them: \"0,1\" for stereo."
  (let* ((track (find :audio (source-tracks source) :key #'probe:media-track-kind))
         (n (max 1 (if track (probe:media-track-channels track) 1))))
    (format nil "~{~D~^,~}" (loop :for i :below n :collect i))))

(defun audio-clip (id source-id source &key start duration (media-start 0) (ident "") (gain 1d0)
                                          (normalize t) (volume :omit) (metadata t)
                                          (target :camtasia-2025))
  "The AMFile JSON for SOURCE's audio stream (sourceBin id SOURCE-ID), with id ID. VOLUME is the
parameters object of volume points, or :OMIT; a 2027 project writes empty parameters instead
(round 5 re-saved in the Editor). Key order from Bob's FF project (music with volume points) and
round-1 test T2."
  (j:obj "id" id
         "_type" "AMFile"
         "src" source-id
         "trackNumber" (track-index source :audio)
         "attributes" (j:obj "ident" ident "gain" (gain-json gain) "mixToMono" nil
                             "loudnessNormalization" normalize "sourceFileOffset" 0)
         "channelNumber" (channel-list source)
         "parameters" (if (eq volume :omit) (when-2027 target (j:obj)) volume)
         "effects" (j:arr)
         "start" start
         "duration" duration
         "mediaStart" media-start
         "mediaDuration" duration
         "scalar" 1
         "metadata" (if metadata (clip-metadata) :omit)
         "animationTracks" (j:obj)))

(defun unified-clip (clip source shot target)
  "The UnifiedMedia JSON for CLIP: SOURCE's video with its own sound. The wrapper takes the clip's
id and its video and audio clips the next two; both repeat the wrapper's times, and only the
wrapper has metadata (Bob's FF project). A 2027 wrapper also has empty effects (round 5)."
  (let ((id (core:clip-id clip)))
    (j:obj "id" id
           "_type" "UnifiedMedia"
           "video" (video-clip (+ id 1) clip source :metadata nil)
           "audio" (audio-clip (+ id 2) (core:clip-source-id clip) source
                               :start (core:clip-start clip) :duration (core:clip-duration clip)
                               :media-start (core:clip-media-start clip)
                               :gain (decibels->gain (ir:shot-gain-db shot))
                               :metadata nil :target target)
           "effects" (when-2027 target (j:arr))
           "start" (core:clip-start clip)
           "duration" (core:clip-duration clip)
           "mediaStart" (core:clip-media-start clip)
           "mediaDuration" (core:clip-duration clip)
           "scalar" 1
           "metadata" (clip-metadata))))

(defun shot-clip (clip layout sources)
  "The JSON for CLIP, a placed shot: a still, a silent video, or a video with its sound."
  (let ((source (nth (1- (core:clip-source-id clip)) sources)))
    (cond ((eq (source-kind source) :image) (image-clip clip source))
          ((core:clip-linked clip)
           (unified-clip clip source (aref (layout-shots layout) (core:clip-tag clip))
                         (layout-target layout)))
          (t (video-clip (core:clip-id clip) clip source)))))

(defun volume-points (duration fade-in fade-out frame)
  "The volume parameter that fades a clip of DURATION ticks in over FADE-IN and out over
FADE-OUT ticks, or :OMIT without fades. Camtasia's pattern (FF's music bed): zero-length points,
linear between them, with guard points a FRAME before the clip and after it."
  (let ((points (append (when (plusp fade-in)
                          (list (list (- frame) 1d0) (list 0 0d0) (list fade-in 1d0)))
                        (when (plusp fade-out)
                          (list (list (- duration fade-out) 1d0) (list duration 0d0)
                                (list (+ duration frame) 1d0))))))
    (if points
        (j:obj "volume"
               (j:obj "type" "double"
                      "keyframes" (coerce (loop :for (time value) :in points
                                                :collect (j:obj "endTime" time "time" time
                                                                "value" value "duration" 0))
                                          'simple-vector)))
        :omit)))

(defun placed-audio-clip (placed video layout sources)
  "The AMFile JSON for PLACED, a narration segment or a music bed."
  (let* ((fps (ir:canvas-fps (ir:video-canvas video)))
         (tpf (tm:ticks-per-frame fps))
         (music-p (string= (core:audio-kind placed) "music"))
         (item (if music-p
                   (aref (layout-music layout) (core:audio-tag placed))
                   (aref (layout-segments layout) (core:audio-tag placed))))
         (index (source-index (if music-p
                                  (ir:asset-src-for video (ir:music-asset item))
                                  (segment-src video item))
                              sources))
         (source (nth index sources)))
    (audio-clip (core:audio-id placed) (1+ index) source
                :start (core:audio-start placed)
                :duration (core:audio-duration placed)
                :media-start (core:audio-media-start placed)
                :ident (base-name (source-file-name source))
                :gain (if music-p (decibels->gain (ir:music-gain-db item)) (ir:segment-gain item))
                :normalize (if music-p t (source-normalize source))
                :volume (if music-p
                            (volume-points (core:audio-duration placed)
                                           (* tpf (tm:seconds->frames (ir:music-fade-in item) fps))
                                           (* tpf (tm:seconds->frames (ir:music-fade-out item) fps))
                                           tpf)
                            :omit)
                :target (ir:video-target video))))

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

(defun pixels (x)
  "X pixels as a JSON double printed the way Camtasia prints it, to 15 significant digits
(round 7: -493.3333333333333 became -493.333333333333)."
  (significant-15 (rational x)))

(defun callout-json (id definition x y start duration)
  "A Callout clip drawing DEFINITION (its \"def\") centred X, Y pixels from canvas centre (+y
up), from START for DURATION ticks. The key set and order are those of the title Camtasia 2025
wrote when it re-saved round-1 test T2; shapes share them."
  (let ((x (pixels x)) (y (pixels y)))
    (j:obj "id" id
           "_type" "Callout"
           "def" definition
           "attributes" (j:obj "ident" "" "autoRotateText" t)
           "parameters" (j:obj "translation0" (if (zerop x) :omit x)
                               "translation1" (if (zerop y) :omit y)
                               "geometryCrop0" 0d0 "geometryCrop1" 0d0
                               "geometryCrop2" 0d0 "geometryCrop3" 0d0)
           "effects" (j:arr)
           "start" start
           "duration" duration
           "mediaStart" 0
           "mediaDuration" duration
           "scalar" 1
           "metadata" (clip-metadata)
           "animationTracks" (j:obj))))

(defun text-callout (placed overlay canvas)
  "The Callout JSON for the text OVERLAY, placed by the core as PLACED."
  (let* ((box (overlay-box overlay canvas))
         (offset (overlay-offset overlay canvas box)))
    (callout-json (core:overlay-id placed)
                  (text-def (ir:overlay-text overlay) (ir:overlay-style overlay) box)
                  (first offset) (second offset)
                  (core:overlay-start placed) (core:overlay-duration placed))))

(defun text-def (text style box)
  "The \"def\" of a text callout showing TEXT in STYLE, in a BOX of (width height) pixels."
  (let* ((text (callout-text text))
         (end (utf-16-length text))
         (color (ir:text-style-color style))
         (outline (ir:text-style-outline-color style))
         (weight (ir:text-style-weight style)))
    (j:obj "kind" "remix"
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
                                "duration" 0))))))

;;; ---------------------------------------------------------------------------------------------
;;; Shapes, lines and trees
;;;
;;; Shapes and lines are "remix" callouts like the titles, with the def keys Camtasia's own
;;; templates use (_analysis/shape-callouts.md). A line is an arrow with no head and no tail,
;;; drawn from the callout's position to (tail-x, tail-y) relative to it. Pieces that are on
;;; screen together cannot share a track, so a shape with a label, and a tree, is a Group clip
;;; with one inner track per piece, as the templates package shapes; inner times count from the
;;; group's start.

(defun shape-def (shape width height fill outline-color outline-width)
  "The \"def\" of a SHAPE (:ELLIPSE, :RECTANGLE or :TRIANGLE) callout WIDTH by HEIGHT pixels,
filled with the RGBA FILL and outlined OUTLINE-WIDTH pixels wide in OUTLINE-COLOR."
  (j:obj "kind" "remix"
         "shape" (ecase shape
                   (:ellipse "shape-ellipse")
                   (:rectangle "shape-rectangle")
                   (:triangle "shape-triangle"))
         "style" "basic"
         "corner-radius" 8d0
         "fill-color-blue" (channel fill 2)
         "fill-color-green" (channel fill 1)
         "fill-color-opacity" (channel fill 3)
         "fill-color-red" (channel fill 0)
         "height" (d height)
         "stroke-color-blue" (channel outline-color 2)
         "stroke-color-green" (channel outline-color 1)
         "stroke-color-opacity" (channel outline-color 3)
         "stroke-color-red" (channel outline-color 0)
         "stroke-width" (d outline-width)
         "width" (d width)
         "fill-style" "solid"
         "stroke-style" "solid"))

(defun line-def (dx dy color thickness target)
  "The \"def\" of a line from its callout's position to DX, DY pixels from there (+y up), in the
RGBA COLOR, THICKNESS pixels wide. Camtasia 2025 writes each end coordinate as a parameter
object, the Camtasia Editor as a plain number (round 7)."
  (flet ((tail (value)
           (if (eq target :camtasia-2027)
               (pixels value)
               (j:obj "type" "double" "defaultValue" (pixels value) "interp" "eioe"))))
    (j:obj "kind" "remix"
           "shape" "arrow"
           "style" "basic"
           "corner-radius" 8d0
           "stroke-color-blue" (channel color 2)
           "stroke-color-green" (channel color 1)
           "stroke-color-opacity" (channel color 3)
           "stroke-color-red" (channel color 0)
           "stroke-width" (d thickness)
           "tail-x" (tail dx)
           "tail-y" (tail dy)
           "shape-anchor" "none"
           "shape-tail" "none"
           "stroke-style" "solid")))

(defun line-callout (id from to color thickness start duration target)
  "A line callout FROM a point TO another, each (X . Y) from canvas centre."
  (callout-json id (line-def (- (car to) (car from)) (- (cdr to) (cdr from)) color thickness target)
                (car from) (cdr from) start duration))

(defun group-track (index medias target)
  "One inner track of a Group: its clips MEDIAS, and the fields of a timeline track's
attributes, which a group's tracks carry inline."
  (j:obj "trackIndex" index
         "medias" (coerce medias 'simple-vector)
         "parameters" (when-2027 target (j:obj))
         "ident" ""
         "audioMuted" nil
         "videoHidden" nil
         "magnetic" nil
         "matte" 0
         "solo" nil
         "metadata" (j:obj "IsLocked" "False" "WinTrackHeight" "56" "trackHeight" "54")))

(defun group-clip (id ident layers canvas start duration target)
  "A Group clip IDENT on the canvas from START for DURATION ticks. LAYERS lists the clips of each
inner track, bottom first; the group sits at the canvas centre and is the canvas's size, so
positions inside it are canvas positions."
  (j:obj "id" id
         "_type" "Group"
         "parameters" (j:obj "geometryCrop0" 0d0 "geometryCrop1" 0d0
                             "geometryCrop2" 0d0 "geometryCrop3" 0d0 "volume" 1d0)
         "tracks" (coerce (loop :for layer :in layers :for i :from 0
                                :collect (group-track i layer target))
                          'simple-vector)
         "attributes" (j:obj "ident" ident
                             "widthAttr" (d (ir:canvas-width canvas))
                             "heightAttr" (d (ir:canvas-height canvas))
                             "maxDurationAttr" 0
                             "gain" 1d0
                             "mixToMono" nil
                             "assetProperties" (j:arr))
         "effects" (j:arr)
         "start" start
         "duration" duration
         "mediaStart" 0d0
         "mediaDuration" (d duration)
         "scalar" 1
         ;; Round 6 re-save: a group carries the clip metadata of every clip, then its own keys.
         "metadata" (j:obj "audiateLinkedSession" ""
                           "clipSpeedAttribute" (j:obj "type" "bool" "value" nil)
                           "colorAttribute" (j:obj "type" "color" "value" (j:arr 0 0 0 0))
                           "effectApplied" "none"
                           "isOpen" (j:obj "type" "bool" "value" nil)
                           "lockAspectRatio" (j:obj "type" "bool" "value" t))
         "animationTracks" (j:obj)))

(defun label-style (style height)
  "STYLE, or when it is NIL the default text style sized to a shape HEIGHT pixels tall, with no
outline."
  (or style
      (ir:merge-styles (ir:make-text-style :size (max 8 (min 64 (round (* 45/100 height))))
                                           :outline-width 0)
                       ir:*default-text-style*)))

(defun shape-overlay (placed overlay canvas target)
  "The clip for a shape OVERLAY: one callout, or a Group of the shape and its label."
  (let* ((spec (ir:overlay-spec overlay))
         (id (core:overlay-id placed))
         (duration (core:overlay-duration placed))
         (text (ir:overlay-text overlay)))
    (destructuring-bind (x y width height) (ir:shape-spec-rect spec)
      (flet ((shape (id start)
               (callout-json id (shape-def (ir:shape-spec-shape spec) width height
                                           (ir:shape-spec-fill spec)
                                           (ir:shape-spec-outline-color spec)
                                           (ir:shape-spec-outline-width spec))
                             x y start duration)))
        (if (string= text "")
            (shape id (core:overlay-start placed))
            (group-clip id "Shape" (list (list (shape (+ id 1) 0))
                                         (list (callout-json (+ id 2)
                                                             (text-def text
                                                                       (label-style (ir:shape-spec-label-style spec) height)
                                                                       (list width height))
                                                             x y 0 duration)))
                        canvas (core:overlay-start placed) duration target))))))

(defun line-overlay (placed overlay target)
  (let ((spec (ir:overlay-spec overlay)))
    (line-callout (core:overlay-id placed) (ir:line-spec-from spec) (ir:line-spec-to spec)
                  (ir:line-spec-color spec) (ir:line-spec-thickness spec)
                  (core:overlay-start placed) (core:overlay-duration placed) target)))

(defun tree-rect (spec canvas)
  "The area a tree fills, (x y width height): its own, or five sixths of the canvas width and two
thirds of its height, centred."
  (or (ir:tree-spec-rect spec)
      (list 0 0 (* 5/6 (ir:canvas-width canvas)) (* 2/3 (ir:canvas-height canvas)))))

(defun tree-shape (spec)
  "The tree of SPEC as the core takes it: each node's parent index (-1 for the root) and side
(0 left, 1 right)."
  (let ((nodes (ir:tree-spec-nodes spec)))
    (values (loop :for node :in nodes
                  :collect (let ((parent (ir:tree-node-parent node)))
                             (if parent
                                 (position parent nodes :key #'ir:tree-node-id :test #'string=)
                                 -1)))
            (loop :for node :in nodes :collect (if (eq (ir:tree-node-side node) :right) 1 0)))))

(defun tree-layout (spec canvas)
  "Where SPEC's nodes go: the circles' diameter, and each node's centre as (x y) from canvas
centre. The core spreads the columns and rows over the tree's area less one diameter, so the
circles stay inside it."
  (multiple-value-bind (parents sides) (tree-shape spec)
    (destructuring-bind (cx cy width height) (tree-rect spec canvas)
      (let* ((cells (core:tree-columns parents sides))
             (columns (length parents))
             (rows (1+ (loop :for (nil row) :on cells :by #'cddr :maximize row)))
             (size (or (ir:tree-spec-node-size spec)
                       (round (min 120 (* 7/10 (/ width columns)) (* 55/100 (/ height rows))))))
             (centres (core:tree-positions parents sides
                                           (d (max 0 (- width size))) (d (max 0 (- height size))))))
        (values size
                (loop :for (x y) :on centres :by #'cddr
                      :collect (list (+ x cx) (+ y cy))))))))

(defun tree-overlay (placed overlay canvas target fps node-frames)
  "The Group clip for a tree OVERLAY: its edges on the bottom tracks, then the circles, then
their labels, each piece on its own track from the moment its node appears until the tree ends."
  (let* ((spec (ir:overlay-spec overlay))
         (nodes (ir:tree-spec-nodes spec))
         (id (core:overlay-id placed))
         (duration (core:overlay-duration placed))
         (tpf (tm:ticks-per-frame fps))
         (starts (mapcar (lambda (frames) (* frames tpf)) node-frames))
         (n (length nodes)))
    (multiple-value-bind (size centres) (tree-layout spec canvas)
      (let* ((style (label-style (ir:tree-spec-label-style spec) size))
             (edges (loop :for node :in (rest nodes)
                          :for centre :in (rest centres)
                          :for start :in (rest starts)
                          :for i :from 1
                          :collect (let ((from (nth (position (ir:tree-node-parent node) nodes
                                                              :key #'ir:tree-node-id :test #'string=)
                                                    centres)))
                                     (line-callout (+ id i)
                                                   (cons (first from) (second from))
                                                   (cons (first centre) (second centre))
                                                   (ir:tree-spec-edge-color spec)
                                                   (ir:tree-spec-edge-thickness spec)
                                                   start (- duration start) target))))
             (circles (loop :for centre :in centres
                            :for start :in starts
                            :for i :from n
                            :collect (callout-json (+ id i)
                                                   (shape-def :ellipse size size
                                                              (ir:tree-spec-node-fill spec)
                                                              (ir:tree-spec-node-outline-color spec)
                                                              (ir:tree-spec-node-outline-width spec))
                                                   (first centre) (second centre)
                                                   start (- duration start))))
             (numbers (loop :for node :in nodes
                           :for centre :in centres
                           :for start :in starts
                           :for i :from (* 2 n)
                           :collect (callout-json (+ id i)
                                                  (text-def (ir:tree-node-label node) style (list size size))
                                                  (first centre) (second centre)
                                                  start (- duration start)))))
        (group-clip id "Tree" (mapcar #'list (append edges circles numbers))
                    canvas (core:overlay-start placed) duration target)))))

(defun overlay-clip (placed overlay canvas target fps node-frames)
  "The clip JSON for OVERLAY, placed by the core as PLACED."
  (ecase (ir:overlay-kind overlay)
    (:text (text-callout placed overlay canvas))
    (:shape (shape-overlay placed overlay canvas target))
    (:line (line-overlay placed overlay target))
    (:tree (tree-overlay placed overlay canvas target fps node-frames))))

(defparameter *transition-parameters*
  '(("Dissolve" "Offset.x" 0d0 "Offset.y" 0d0)
    ("FadeThroughBlack" "Color-blue" 0d0 "Color-green" 0d0 "Color-red" 0d0))
  "Per-transition parameters Camtasia 2025 adds to a transition's attributes, before the common
ones, when it saves the project (round 2: Dissolve gains Offset.x/y, Fade and Glow nothing;
round 5: FadeThroughBlack gains its colour, black). A name missing here is written with the
common attributes only.")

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

(defun tracks-json (video sources layout)
  "One JSON track per track of the plan in LAYOUT, each holding its clips (shots, overlays or
audio; a track holds one kind) in time order, and its transitions."
  (let ((canvas (ir:video-canvas video))
        (plan (layout-plan layout)))
    (coerce
     (loop :for track :from 0 :below (core:plan-track-count plan)
           :collect
           (let ((medias (append
                          (loop :for clip :in (core:plan-clips plan)
                                :when (= track (core:clip-track clip))
                                  :collect (shot-clip clip layout sources))
                          (loop :for placed :in (core:plan-overlays plan)
                                :when (= track (core:overlay-track placed))
                                  :collect (let ((overlay (aref (layout-overlays layout)
                                                                (core:overlay-tag placed))))
                                             (overlay-clip placed overlay canvas (ir:video-target video)
                                                           (ir:canvas-fps canvas)
                                                           (node-frames layout overlay))))
                          (loop :for placed :in (core:plan-audio plan)
                                :when (= track (core:audio-track placed))
                                  :collect (placed-audio-clip placed video layout sources))))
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
    (let* ((layout (plan-video video sources (+ n 2)))
           (plan (layout-plan layout)))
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
             ;; Camtasia leaves out an empty sourceBin when it saves (round 6).
             "sourceBin" (if sources
                             (coerce (loop :for source :in sources :for id :from 1
                                           :collect (source-entry id source target))
                                     'simple-vector)
                             :omit)
             "timeline" (j:obj "id" timeline-id
                               "sceneTrack" (j:obj "scenes"
                                                   (j:arr (j:obj "csml"
                                                                 (j:obj "tracks"
                                                                        (tracks-json video sources layout)))))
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
