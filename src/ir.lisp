;;;; ir.lisp --- the cvir authoring IR: parse and validate.
;;;;
;;;; cvir is the JSON a person or an agent writes to describe a video: canvas, assets, scenes,
;;;; shots (see docs/cvir.schema.json). This module turns parsed JSON (jzon hash tables and
;;;; vectors) into structs, and refuses anything it cannot vouch for:
;;;;
;;;; - CVIR-ERROR       the document is wrong (missing key, wrong type, unknown key, bad value).
;;;; - CVIR-UNSUPPORTED the document is valid cvir 0.1, but uses a feature this compiler does not
;;;;                    handle yet (narration, music, image overlays, ...). Silently dropping it
;;;;                    would produce a video that quietly differs from what was asked for.
;;;;
;;;; Both carry the JSON path of the offending value, e.g. scenes[1].shots[0].duration.

(cl:in-package #:theia/ir)

;;; ---------------------------------------------------------------------------------------------
;;; Conditions

(define-condition cvir-error (error)
  ((path :initarg :path :initform nil :reader cvir-error-path
         :documentation "JSON path of the offending value, or NIL for the whole document.")
   (message :initarg :message :reader cvir-error-message))
  (:report (lambda (c stream)
             (format stream "cvir~@[ ~A~]: ~A" (cvir-error-path c) (cvir-error-message c))))
  (:documentation "The cvir document is invalid."))

(define-condition cvir-unsupported (cvir-error) ()
  (:report (lambda (c stream)
             (format stream "cvir~@[ ~A~]: not supported by theia yet: ~A"
                     (cvir-error-path c) (cvir-error-message c))))
  (:documentation "Valid cvir 0.1 that this version of the compiler cannot honour."))

(defun fail (path control &rest args)
  "Signal a CVIR-ERROR at the JSON PATH, with a message made by FORMAT from CONTROL and ARGS.
Exported so that later stages (the compiler) can report a problem they find in the document
with the same condition and path syntax as the parser."
  (error 'cvir-error :path path :message (apply #'format nil control args)))

(defun unsupported (path control &rest args)
  "Signal a CVIR-UNSUPPORTED at the JSON PATH, like FAIL."
  (error 'cvir-unsupported :path path :message (apply #'format nil control args)))

(defun path-key (path key)
  "The JSON path of KEY inside the object at PATH: scenes[0] and \"gap\" give scenes[0].gap."
  (if (or (null path) (string= path "")) key (format nil "~A.~A" path key)))

(defun path-index (path index)
  "The JSON path of element INDEX of the array at PATH: scenes and 2 give scenes[2]."
  (format nil "~A[~D]" path index))

;;; ---------------------------------------------------------------------------------------------
;;; JSON shape checks (jzon: object = hash-table, array = vector, true = T, false = NIL,
;;; null = CL:NULL)

(defun json-array-p (x) (and (vectorp x) (not (stringp x))))

(defun describe-json (x)
  (cond ((stringp x) (format nil "the string ~S" x))
        ((eq x t) "true")
        ((null x) "false")
        ((eq x 'null) "null")
        ((realp x) (format nil "the number ~A" x))
        ((hash-table-p x) "an object")
        ((json-array-p x) "an array")
        (t (prin1-to-string x))))

(defun check-shape (value type path)
  (unless (ecase type
            (:any t)
            (:string (stringp value))
            (:number (realp value))
            (:integer (integerp value))
            (:boolean (or (eq value t) (null value)))
            (:object (hash-table-p value))
            (:array (json-array-p value)))
    (fail path "expected ~(~A~), got ~A" type (describe-json value)))
  value)

(defun field (object key path &key (type :any) required (default nil))
  "The value of KEY in the JSON OBJECT at PATH, checked to be of TYPE. A missing key is an error
when REQUIRED, otherwise DEFAULT."
  (multiple-value-bind (value present) (gethash key object)
    (cond (present (check-shape value type (path-key path key)))
          (required (fail path "missing required key ~S" key))
          (t default))))

(defun check-keys (object path &key allowed supported)
  "Every key of OBJECT must be in ALLOWED (cvir 0.1) and in SUPPORTED (this compiler).
Keys are checked in sorted order so the reported key does not depend on hash order."
  (let ((keys (sort (loop :for k :being :the :hash-keys :of object :collect k) #'string<)))
    (dolist (key keys)
      (cond ((not (member key allowed :test #'string=))
             (fail (path-key path key) "unknown key; cvir 0.1 allows ~{~A~^, ~}" allowed))
            ((not (member key supported :test #'string=))
             (unsupported (path-key path key) "the ~S key" key))))))

(defun positive-number (value path)
  (unless (and (realp value) (plusp value))
    (fail path "expected a positive number of seconds, got ~A" (describe-json value)))
  value)

(defun non-negative-number (value path)
  (unless (and (realp value) (not (minusp value)))
    (fail path "expected a number >= 0, got ~A" (describe-json value)))
  value)

;;; ---------------------------------------------------------------------------------------------
;;; Structs

(defstruct canvas
  "Project canvas: pixel size, frame rate, background RGBA, loudness target."
  (width 1920 :type (integer 1))
  (height 1080 :type (integer 1))
  (fps 30 :type (integer 1))
  (background '(0 0 0 255) :type list)
  (loudness -18 :type real)
  (normalize t :type boolean))

(defstruct asset
  "A named piece of media. SRC is the string as written: a path relative to the asset root."
  (key "" :type string)
  (src "" :type string))

(defstruct framing
  "How a visual sits on the canvas. KIND is :FIT :FILL :NATIVE :WIDTH :HEIGHT or :CUSTOM; SCALE
is used only by :CUSTOM. X and Y are pixels from canvas centre, +Y up (Camtasia's convention)."
  (kind :fill :type keyword)
  (scale 1 :type real)
  (x 0 :type real)
  (y 0 :type real))

(defstruct transition
  "A Camtasia transition. NAME is Camtasia's internal name (one of *TRANSITION-NAMES*); SECONDS
is its length. A cut is represented by NIL, not by a transition."
  (name "" :type string)
  (seconds 1 :type real))

(defstruct shot
  "One base-layer visual. ASSET is an asset key or an inline path. DURATION is seconds, :AUTO
(a share of the scene's spare time, in proportion to WEIGHT) or :MEDIA-END (until the video
runs out). IN is seconds into a video where the shot starts. AUDIO is :MUTE or :KEEP, for a
video's own sound, at GAIN-DB. TRANSITION-IN and TRANSITION-OUT are one-sided transitions at
the shot's start and end, or NIL. PATH is where it sits in the document."
  (asset "" :type string)
  (duration 0 :type (or real (member :auto :media-end)))
  (in 0 :type real)
  (weight 1 :type real)
  (audio :mute :type (member :mute :keep))
  (gain-db 0 :type real)
  (framing (make-framing) :type framing)
  (transition-in nil :type (or null transition))
  (transition-out nil :type (or null transition))
  (path "" :type string))

(defstruct text-style
  "How text looks. Every slot is NIL until a style (or the style it extends) sets it;
RESOLVE-STYLE fills the gaps with *DEFAULT-TEXT-STYLE*. COLOR and OUTLINE-COLOR are RGBA lists;
WEIGHT is 400 or 700; ALIGN is \"left\", \"center\" or \"right\"; BOX is (width height) in pixels."
  (font nil) (size nil) (color nil) (weight nil) (outline-color nil) (outline-width nil)
  (align nil) (box nil))

(defstruct shape-spec
  "What a shape overlay draws. SHAPE is :ELLIPSE, :RECTANGLE or :TRIANGLE. RECT is (x y width
height) in pixels, x and y the shape's centre from canvas centre, +y up. FILL is RGBA;
OUTLINE-COLOR is RGBA and OUTLINE-WIDTH pixels, 0 for no outline. LABEL-STYLE is the style of
the overlay's text, or NIL to size the text to the shape."
  (shape :ellipse :type (member :ellipse :rectangle :triangle))
  (rect '(0 0 100 100) :type list)
  (fill '(52 120 220 255) :type list)
  (outline-color '(255 255 255 255) :type list)
  (outline-width 0 :type real)
  (label-style nil :type (or null text-style)))

(defstruct line-spec
  "A straight line FROM a point TO another, each (X . Y) in pixels from canvas centre, +y up,
THICKNESS pixels wide."
  (from '(0 . 0) :type cons)
  (to '(0 . 0) :type cons)
  (color '(255 255 255 255) :type list)
  (thickness 6 :type real))

(defstruct word-anchor
  "A moment in the narration: where WORD (one or more words, matched without case or
punctuation) is said for the OCCURRENCE-th time, at its :START or :END EDGE, plus OFFSET
seconds. SEGMENT is the narration segment id to look in, or NIL for any segment spoken in the
scene, in order. PATH is where it sits in the document."
  (word "" :type string)
  (segment nil :type (or null string))
  (occurrence 1 :type (integer 1))
  (edge :start :type (member :start :end))
  (offset 0 :type real)
  (path "" :type string))

(defstruct tree-node
  "One node of a tree overlay. PARENT is the parent's id, or NIL for the root; SIDE is :LEFT or
:RIGHT of its parent. AT is when it appears: seconds after the tree appears, a WORD-ANCHOR, or
NIL to follow the tree's rhythm. PATH is where it sits in the document."
  (id "" :type string)
  (label "" :type string)
  (parent nil :type (or null string))
  (side nil :type (member nil :left :right))
  (at nil :type (or null real word-anchor))
  (path "" :type string))

(defstruct tree-spec
  "A binary tree that Theia lays out. NODES are TREE-NODEs in the order they appear, each after
its parent. RECT is (x y width height), the area the tree fills, its centre from canvas centre,
or NIL for most of the canvas. NODE-SIZE is the circles' diameter in pixels, or NIL to fit them to RECT. EVERY is the seconds
between one node appearing and the next (0: all at once). LABEL-STYLE is the style of the node
labels, or NIL to size them to the circles."
  (nodes '() :type list)
  (rect nil :type list)
  (node-size nil :type (or null real))
  (node-fill '(52 120 220 255) :type list)
  (node-outline-color '(255 255 255 255) :type list)
  (node-outline-width 4 :type real)
  (edge-color '(217 217 217 255) :type list)
  (edge-thickness 6 :type real)
  (every 1 :type real)
  (label-style nil :type (or null text-style)))

(defstruct overlay
  "An overlay. KIND is :TEXT, :SHAPE, :LINE or :TREE, and SPEC holds what a shape, line or tree
draws (a SHAPE-SPEC, LINE-SPEC or TREE-SPEC; NIL for text). TEXT is a text overlay's text or a
shape's label (\"\" for none). START is seconds after its scene starts. DURATION is seconds, or
:SCENE-END to last until the scene ends. POSITION is a named anchor keyword or a (X . Y) pair of
pixels from canvas centre, +Y up. FADE-IN and FADE-OUT are seconds, 0 for none. PATH is where
it sits in the document, for error messages about it that can only be found after layout."
  (kind :text :type (member :text :shape :line :tree))
  (spec nil)
  (text "" :type string)
  (style (make-text-style) :type text-style)
  (position :center)
  (start 0 :type (or real word-anchor))
  (duration :scene-end)
  (fade-in 0 :type real)
  (fade-out 0 :type real)
  (path "" :type string))

(defstruct scene
  "An ordered run of shots. DURATION, when given, is the scene's minimum length; GAP is empty
time after it. TRANSITION is used between consecutive shots that do not set their own (NIL for
a cut). OVERLAYS are drawn above the shots."
  (id nil :type (or null string))
  (shots '() :type list)
  (gap 0 :type real)
  (duration nil :type (or null real))
  (transition nil :type (or null transition))
  (overlays '() :type list)
  (narration '() :type list)
  (lead-in 0 :type real)
  (pad 0 :type real))

(defstruct voice
  "Who speaks narration. ENGINE is :AUDIATE (text to speech through the Audiate CLI) or :FILE
(recordings only); ID is the Audiate voice id."
  (engine :audiate :type (member :audiate :file))
  (id nil :type (or null string)))

(defstruct segment
  "One narration segment: spoken TEXT, or an existing recording at AUDIO (an asset key or
path). VOICE overrides the narration's voice. GAIN is linear. PATH is where it sits in the
document."
  (id "" :type string)
  (text nil :type (or null string))
  (audio nil :type (or null string))
  (voice nil :type (or null voice))
  (gain 1 :type real)
  (path "" :type string))

(defstruct narration
  "The video's narration: a default VOICE, whether Camtasia should loudness-normalise it
(NORMALIZE; Audiate output already is), and its SEGMENTS, which scenes speak by id."
  (voice (make-voice) :type voice)
  (normalize nil :type boolean)
  (segments '() :type list))

(defstruct music
  "A music bed. ASSET is an asset key or path. START and END are timeline seconds; END is
:VIDEO-END to run to the end of the video. IN is seconds into the media. FADE-IN and FADE-OUT
are seconds. PATH is where it sits in the document."
  (asset "" :type string)
  (start 0 :type real)
  (end :video-end :type (or real (member :video-end)))
  (in 0 :type real)
  (gain-db 0 :type real)
  (fade-in 0 :type real)
  (fade-out 0 :type real)
  (path "" :type string))

(defstruct video
  "A whole cvir document."
  (title "" :type string)
  (description "" :type string)
  (target :camtasia-2025 :type keyword)
  (asset-root nil :type (or null string))
  (canvas (make-canvas) :type canvas)
  (assets '() :type list)
  (styles '() :type list)
  (scenes '() :type list)
  (narration nil :type (or null narration))
  (music '() :type list))

(defun asset-src-for (video reference)
  "The src string REFERENCE stands for: the src of the asset it names when it names a declared
asset, otherwise REFERENCE itself, taken as an inline path."
  (let ((asset (find reference (video-assets video) :key #'asset-key :test #'string=)))
    (if asset (asset-src asset) reference)))

(defun shot-asset-src (video shot)
  "The src string SHOT's asset refers to (see ASSET-SRC-FOR)."
  (asset-src-for video (shot-asset shot)))

(defun shots-length (scene)
  "Sum of SCENE's fixed shot durations, in seconds; automatic shots count 0."
  (reduce #'+ (scene-shots scene) :key (lambda (s) (if (realp (shot-duration s)) (shot-duration s) 0))
                                  :initial-value 0))

(defun scene-length (scene)
  "SCENE's length in seconds, gap excluded: its DURATION when given, else the sum of its shots."
  (or (scene-duration scene) (shots-length scene)))

;;; ---------------------------------------------------------------------------------------------
;;; Parsers, one per cvir object

(defparameter *top-level-keys*
  '("cvir" "title" "description" "target" "asset_root" "canvas" "assets" "styles" "narration"
    "music" "captions" "scenes" "markers" "export"))
(defparameter *top-level-supported*
  '("cvir" "title" "description" "target" "asset_root" "canvas" "assets" "styles" "narration"
    "music" "scenes"))

(defparameter *narration-keys* '("voice" "normalize" "segments"))
(defparameter *segment-keys* '("id" "text" "audio" "voice" "gain" "words"))
(defparameter *segment-supported* '("id" "text" "audio" "voice" "gain"))
(defparameter *voice-keys* '("engine" "id" "speed" "pitch" "style"))
(defparameter *voice-supported* '("engine" "id"))
(defparameter *music-keys*
  '("asset" "start" "end" "in" "gain_db" "fade_in" "fade_out" "duck_under_narration_db" "loop"))
(defparameter *music-supported* '("asset" "start" "end" "in" "gain_db" "fade_in" "fade_out"))

(defparameter *targets*
  '(("camtasia-2025" . :camtasia-2025)
    ("camtasia-2027" . :camtasia-2027)
    ("camtasia-editor" . :camtasia-2027))
  "The Camtasia versions a project can be written for, by the names cvir and the CLI accept.
camtasia-editor is the product name of Camtasia 2027 (version 27).")

(defun parse-target (name path)
  "The target keyword for NAME, or a CVIR-ERROR at PATH naming the accepted values."
  (or (cdr (assoc name *targets* :test #'string-equal))
      (fail path "unknown target ~S; use one of ~{~S~^, ~}" name (mapcar #'car *targets*))))

(defparameter *canvas-keys* '("width" "height" "fps" "background" "loudness" "normalize"))

(defparameter *scene-keys*
  '("id" "narration" "lead_in" "pad" "gap" "duration" "transition" "shots" "overlays" "marker"
    "note"))
(defparameter *scene-supported*
  '("id" "narration" "lead_in" "pad" "gap" "duration" "transition" "shots" "overlays" "note"))

(defparameter *shot-keys*
  '("id" "asset" "in" "duration" "weight" "speed" "framing" "motion" "transition_in"
    "transition_out" "audio" "gain_db" "effects" "hotspot" "note"))
(defparameter *shot-supported*
  '("id" "asset" "in" "duration" "weight" "framing" "transition_in" "transition_out" "audio"
    "gain_db" "note"))

(defparameter *overlay-keys*
  '("kind" "text" "style" "asset" "library" "fields" "shape" "from" "to" "color" "thickness"
    "rect" "position" "framing" "start" "duration" "behavior" "fade_in" "fade_out" "effects"
    "hotspot" "note"
    ;; Theia additions to cvir 0.1, for shape, line and tree overlays.
    "outline" "nodes" "node" "edge" "every"))
(defparameter *overlay-supported*
  '(("text" "kind" "text" "style" "position" "start" "duration" "fade_in" "fade_out" "note")
    ("shape" "kind" "shape" "rect" "color" "outline" "text" "style" "start" "duration" "fade_in"
     "fade_out" "note")
    ("line" "kind" "from" "to" "color" "thickness" "start" "duration" "fade_in" "fade_out" "note")
    ("tree" "kind" "nodes" "rect" "node" "edge" "every" "style" "start" "duration" "fade_in"
     "fade_out" "note"))
  "For each overlay kind this compiler draws, the keys it supports.")

(defparameter *style-keys*
  '("extends" "font" "weight" "size" "color" "outline" "fill" "shadow" "align" "box" "highlight"
    "behavior"))
(defparameter *style-supported*
  '("extends" "font" "weight" "size" "color" "outline" "align" "box"))

(defparameter *anchors*
  '(("center" . :center) ("upper-third" . :upper-third) ("lower-third" . :lower-third)
    ("top" . :top) ("bottom" . :bottom) ("left" . :left) ("right" . :right)
    ("top-left" . :top-left) ("top-right" . :top-right) ("bottom-left" . :bottom-left)
    ("bottom-right" . :bottom-right)))

(defparameter *default-text-style*
  (make-text-style :font "Arial" :size 64 :color '(255 255 255 255) :weight 400
                   :outline-color '(0 0 0 255) :outline-width 0 :align "center" :box nil)
  "What text looks like when no style says otherwise.")

(defparameter *transition-names*
  '("Accordion" "ActionWipe" "AngledLineWipe" "AngledSliders" "AnimatedMosaic" "ArrowSlice"
    "Arrows" "ArrowsSolid" "BarWipe" "BarnDoor" "Bars" "Blinds" "Blob" "Blob2" "BlurOffset"
    "BlurSlide" "BlurSpin" "BlurStretch" "BlurStretch2" "BlurZoom" "Bounce" "BoxIris" "Bubbles"
    "Bubbles2" "Burn" "BurnThroughFade" "BurstingHeart" "CardFlip" "CardFlipSwap" "CardSlide"
    "CardSwap" "CascadingSquares" "CellZoom" "CenterSlice" "CheckerBoard" "Chevrons"
    "CircleBloom" "CircleCrop" "CircleOffset" "CircleReveal" "CircleSlice2" "CircleStretch"
    "Circles" "ColorBurn" "ColorDistance" "ColorSpinDoor" "ColorWipe" "ConcentricRings"
    "CrossZoom" "Cube" "CubeRotate" "DiagonalMove" "DiagonalSlice" "DialWipe" "Diamonds"
    "Digital" "Dissolve" "DistortedFall" "Doorway" "Drawbridge" "Drop" "Drops"
    "ExpandingSquares" "Fade" "FadeThroughBlack" "Fall" "FallingHearts" "Fan" "Flare" "Flare2"
    "Flashback" "Flip" "Fold" "FoldShut" "FourColorIris" "FourColorWipe" "FourSquares"
    "GeometricSlice1" "Glitch" "Glitch2" "Glitch3" "Glow" "GradientDoor" "GradientWipe"
    "GridFlip" "GrowingSquares" "HeartFlips" "HeartOffset" "HeartPops" "HexMagnify"
    "HexSpinCascade" "Hexagonalize" "Hexagons" "HitchPush" "ImplodingHexagons"
    "ImplodingSquares" "Inset" "Interference" "InvertedPageCurl" "InwardSlice" "Iris"
    "JaggedWipe" "LikesNLoves" "LineWipe" "LinearBlur" "LuminanceFadeIn" "LuminanceFadeOut"
    "Morph" "MultiplyBlend" "Noise" "OpacitySquares" "PageRoll" "PageTurn" "PaintArcs"
    "PaintDrip" "PaintStrokes" "PaintSwipe" "PerlinBlobs" "Pixelate" "Portal" "PrismWipe"
    "PurpleTriangles" "Push" "Puzzle" "QuarterSplit" "RadialBlur" "RadialWipe" "RandomBars"
    "RandomDissolve" "RandomSquares" "RhombusDots" "Ripple" "RollingSquares" "RoundedSquares"
    "Shatter" "ShiftingHearts" "Shockwave" "ShuffleSlice" "ShutterSnap" "Shutters" "SimpleZoom"
    "SlamShut" "SlantShutters" "SlideLeft" "SlideRight" "SlidingBars" "SlidingTriangles"
    "Smileys" "SmoothSlide" "SnapShot" "SphericalSpin" "Spin" "SpinFlip" "SpinView" "SpinView2"
    "SpinningBlinds" "SpinningColorWipe" "Spiral" "SquareDrops" "SquarePops" "SquaresRotateAway"
    "Static" "Stretch" "Strips" "Swap" "Swing" "SwirlSpin" "Tile" "Transmission" "Unfold"
    "Vortex" "WalkingWipe" "Waves" "Waves2" "Wheel" "ZigZag" "ZoomBlur" "ZoomFade" "ZoomIn")
  "Camtasia 2025's internal transition names: the file names of the 179 thumbnails in
%LOCALAPPDATA%/TechSmith/Camtasia Studio/25.0/Features/Transitions/Thumbnails. A name
outside this list is a typo, and Camtasia would not know it.")

(defparameter *framing-keys* '("scale" "x" "y" "rotation" "crop"))
(defparameter *framing-supported* '("scale" "x" "y"))

(defparameter *reference-prefixes* '("library:" "template:" "stock:" "color:")
  "Asset references that need the resolve stage, which this slice does not have yet.")

(defun parse-color (value path)
  "#rrggbb or #rrggbbaa as a list of four 0-255 integers."
  (let ((ok (and (stringp value) (member (length value) '(7 9)) (char= (char value 0) #\#)
                 (every (lambda (c) (digit-char-p c 16)) (subseq value 1)))))
    (unless ok (fail path "expected a colour #rrggbb or #rrggbbaa, got ~A" (describe-json value)))
    (let ((bytes (loop :for i :from 1 :below (length value) :by 2
                       :collect (parse-integer value :start i :end (+ i 2) :radix 16))))
      (if (= (length bytes) 3) (append bytes '(255)) bytes))))

(defun parse-canvas (object path)
  (check-shape object :object path)
  (check-keys object path :allowed *canvas-keys* :supported *canvas-keys*)
  (let ((width (field object "width" path :type :integer :default 1920))
        (height (field object "height" path :type :integer :default 1080))
        (fps (field object "fps" path :type :integer :default 30))
        (background (gethash "background" object)))
    (unless (plusp width) (fail (path-key path "width") "must be positive"))
    (unless (plusp height) (fail (path-key path "height") "must be positive"))
    (unless (tm:supported-fps-p fps)
      (fail (path-key path "fps") "must be one of 24, 25, 30, 50, 60; got ~A" fps))
    (make-canvas :width width :height height :fps fps
                 :background (if background
                                 (parse-color background (path-key path "background"))
                                 '(0 0 0 255))
                 :loudness (field object "loudness" path :type :number :default -18)
                 :normalize (field object "normalize" path :type :boolean :default t))))

(defun reference-prefix (src)
  (find-if (lambda (prefix) (and (>= (length src) (length prefix))
                                 (string-equal prefix src :end2 (length prefix))))
           *reference-prefixes*))

(defun check-src (src path)
  (when (string= src "") (fail path "an asset path must not be empty"))
  (let ((prefix (reference-prefix src)))
    (when prefix
      (unsupported path "~A references (only files are supported so far)" prefix)))
  src)

(defun parse-assets (object path)
  (check-shape object :object path)
  (let ((keys (sort (loop :for k :being :the :hash-keys :of object :collect k) #'string<)))
    (loop :for key :in keys
          :for value := (gethash key object)
          :for at := (path-key path key)
          :collect (make-asset
                    :key key
                    :src (cond ((stringp value) (check-src value at))
                               ((hash-table-p value)
                                (check-keys value at :allowed '("src" "in" "note")
                                                     :supported '("src" "in" "note"))
                                (when (gethash "in" value)
                                  (non-negative-number (gethash "in" value) (path-key at "in")))
                                (check-src (field value "src" at :type :string :required t)
                                           (path-key at "src")))
                               (t (fail at "expected a path string or an object with \"src\", got ~A"
                                        (describe-json value))))))))

(defun parse-framing (value path)
  (cond ((null value) (make-framing :kind :fill))
        ((stringp value)
         (let ((kind (cdr (assoc value '(("fit" . :fit) ("fill" . :fill) ("native" . :native)
                                         ("width" . :width) ("height" . :height))
                                 :test #'string=))))
           (unless kind
             (fail path "expected fit, fill, native, width, height or an object; got ~S" value))
           (make-framing :kind kind)))
        ((hash-table-p value)
         (check-keys value path :allowed *framing-keys* :supported *framing-supported*)
         (let ((scale (field value "scale" path :type :number :default 1)))
           (positive-number scale (path-key path "scale"))
           (make-framing :kind :custom :scale scale
                         :x (field value "x" path :type :number :default 0)
                         :y (field value "y" path :type :number :default 0))))
        (t (fail path "expected a framing name or object, got ~A" (describe-json value)))))

(defun frames-at-least-one (seconds path fps)
  (when (< (tm:seconds->frames seconds fps) 1)
    (fail path "~A s is shorter than one frame at ~D fps" seconds fps))
  seconds)

(defun parse-transition (value path fps &key between)
  "A cvir transition as a TRANSITION, or NIL for a cut. \"fade\" is a fade from or to black at a
shot's edge (Camtasia's Fade), and a dip through black when BETWEEN two shots (FadeThroughBlack)."
  (flet ((make (name seconds at)
           (positive-number seconds at)
           (frames-at-least-one seconds at fps)
           (make-transition :name name :seconds seconds)))
    (cond ((null value) nil)
          ((equal value "cut") nil)
          ((equal value "fade") (make (if between "FadeThroughBlack" "Fade") 1 path))
          ((stringp value) (fail path "expected \"cut\", \"fade\" or an object, got ~S" value))
          ((hash-table-p value)
           (cond ((nth-value 1 (gethash "dissolve" value))
                  (check-keys value path :allowed '("dissolve") :supported '("dissolve"))
                  (make "Dissolve" (gethash "dissolve" value) (path-key path "dissolve")))
                 (t
                  (check-keys value path :allowed '("type" "duration" "params")
                                         :supported '("type" "duration"))
                  (let ((name (field value "type" path :type :string :required t)))
                    (unless (member name *transition-names* :test #'string=)
                      (fail (path-key path "type") "~S is not a Camtasia 2025 transition name" name))
                    (make name (field value "duration" path :type :number :default 1)
                          (path-key path "duration"))))))
          (t (fail path "expected a transition, got ~A" (describe-json value))))))

(defun parse-weight (value path)
  (let ((weight (cdr (assoc value '(("regular" . 400) ("normal" . 400) ("bold" . 700))
                            :test #'string-equal))))
    (or weight (fail path "expected regular or bold, got ~S" value))))

(defun parse-style (object path)
  "One textStyle object as a TEXT-STYLE whose unset slots are NIL. The \"extends\" name is
returned as the second value."
  (check-shape object :object path)
  (check-keys object path :allowed *style-keys* :supported *style-supported*)
  (let ((outline (field object "outline" path :type :object))
        (box (field object "box" path :type :array))
        (align (field object "align" path :type :string)))
    (when outline
      (check-keys outline (path-key path "outline") :allowed '("color" "width")
                                               :supported '("color" "width")))
    (when (and align (not (member align '("left" "center" "right") :test #'string=)))
      (fail (path-key path "align") "expected left, center or right, got ~S" align))
    (when box
      (unless (and (= (length box) 2) (every (lambda (n) (and (realp n) (plusp n))) box))
        (fail (path-key path "box") "expected [width, height] in pixels, both positive")))
    (values
     (make-text-style
      :font (let ((font (field object "font" path :type :string)))
              (when (equal font "") (fail (path-key path "font") "must not be empty"))
              font)
      :size (let ((size (field object "size" path :type :number)))
              (and size (positive-number size (path-key path "size"))))
      :color (let ((c (gethash "color" object))) (and c (parse-color c (path-key path "color"))))
      :weight (let ((w (field object "weight" path :type :string)))
                (and w (parse-weight w (path-key path "weight"))))
      :outline-color (let ((c (and outline (gethash "color" outline))))
                       (and c (parse-color c (path-key (path-key path "outline") "color"))))
      :outline-width (let ((w (and outline (field outline "width" (path-key path "outline")
                                                  :type :number))))
                       (and w (non-negative-number w (path-key (path-key path "outline") "width"))))
      :align align
      :box (and box (coerce box 'list)))
     (field object "extends" path :type :string))))

(defun merge-styles (over under)
  "OVER with each unset slot taken from UNDER."
  (make-text-style
   :font (or (text-style-font over) (text-style-font under))
   :size (or (text-style-size over) (text-style-size under))
   :color (or (text-style-color over) (text-style-color under))
   :weight (or (text-style-weight over) (text-style-weight under))
   :outline-color (or (text-style-outline-color over) (text-style-outline-color under))
   :outline-width (or (text-style-outline-width over) (text-style-outline-width under))
   :align (or (text-style-align over) (text-style-align under))
   :box (or (text-style-box over) (text-style-box under))))

(defun parse-styles (object path)
  "The top-level styles object as an alist of (name . TEXT-STYLE), each with \"extends\"
followed and the defaults filled in."
  (if (null object)
      '()
      (let ((raw (make-hash-table :test 'equal))
            (names (sort (loop :for k :being :the :hash-keys :of object :collect k) #'string<)))
        (dolist (name names)
          (multiple-value-bind (style extends) (parse-style (gethash name object) (path-key path name))
            (setf (gethash name raw) (cons style extends))))
        (labels ((resolve (name chain)
                   (when (member name chain :test #'string=)
                     (fail (path-key (path-key path name) "extends")
                           "styles extend each other in a loop: ~{~A~^ -> ~}"
                           (reverse (cons name chain))))
                   (destructuring-bind (style . extends) (gethash name raw)
                     (if extends
                         (if (nth-value 1 (gethash extends raw))
                             (merge-styles style (resolve extends (cons name chain)))
                             (fail (path-key (path-key path name) "extends") "no style named ~S" extends))
                         (merge-styles style *default-text-style*)))))
          (loop :for name :in names :collect (cons name (resolve name '())))))))

(defun parse-position (value path)
  (cond ((null value) :center)
        ((stringp value)
         (or (cdr (assoc value *anchors* :test #'string=))
             (fail path "expected one of ~{~A~^, ~} or {x, y}; got ~S" (mapcar #'car *anchors*)
                   value)))
        ((hash-table-p value)
         (check-keys value path :allowed '("x" "y" "units") :supported '("x" "y" "units"))
         (let ((units (field value "units" path :type :string :default "px-from-center")))
           (cond ((string= units "fraction") (unsupported (path-key path "units") "fraction units"))
                 ((string/= units "px-from-center")
                  (fail (path-key path "units") "expected px-from-center or fraction, got ~S" units))))
         (cons (field value "x" path :type :number :default 0)
               (field value "y" path :type :number :default 0)))
        (t (fail path "expected a position, got ~A" (describe-json value)))))

(defun parse-overlay-duration (duration path fps)
  (cond ((null duration) :scene-end)
        ((realp duration)
         (positive-number duration path)
         (frames-at-least-one duration path fps))
        ((and (hash-table-p duration)
              (equal (gethash "until" duration) "scene_end")
              (= 1 (hash-table-count duration)))
         :scene-end)
        (t (unsupported path "~A; give the seconds or {\"until\": \"scene_end\"}"
                        (describe-json duration)))))

(defun parse-moment (value path)
  "A time within a scene: seconds (>= 0), or a word anchor {\"at_word\": ...} as a WORD-ANCHOR."
  (cond ((realp value) (non-negative-number value path))
        ((and (hash-table-p value) (nth-value 1 (gethash "absolute" value)))
         (unsupported path "absolute times"))
        ((hash-table-p value)
         (check-keys value path :allowed '("at_word" "segment" "occurrence" "edge" "offset")
                                :supported '("at_word" "segment" "occurrence" "edge" "offset"))
         (let ((word (field value "at_word" path :type :string :required t))
               (occurrence (field value "occurrence" path :type :integer :default 1))
               (edge (field value "edge" path :type :string :default "start")))
           (when (zerop (length (remove-if-not #'alphanumericp word)))
             (fail (path-key path "at_word") "expected a word, got ~S" word))
           (unless (plusp occurrence) (fail (path-key path "occurrence") "expected 1 or more"))
           (make-word-anchor
            :word word
            :segment (field value "segment" path :type :string)
            :occurrence occurrence
            :edge (cond ((string= edge "start") :start)
                        ((string= edge "end") :end)
                        (t (fail (path-key path "edge") "expected start or end, got ~S" edge)))
            :offset (field value "offset" path :type :number :default 0)
            :path path)))
        (t (fail path "expected seconds or {\"at_word\": ...}, got ~A" (describe-json value)))))

(defun style-named (name styles path)
  "The resolved style called NAME, or a CVIR-ERROR at PATH."
  (or (cdr (assoc name styles :test #'string=))
      (fail path "no style named ~S" name)))

(defun parse-point (value path)
  "[x, y] in pixels from canvas centre, +y up, as (X . Y)."
  (unless (and (json-array-p value) (= (length value) 2) (every #'realp value))
    (fail path "expected [x, y] in pixels from canvas centre, got ~A" (describe-json value)))
  (cons (aref value 0) (aref value 1)))

(defun parse-rect (value path)
  "[x, y, width, height] as a list: a centre from canvas centre (+y up), then a positive size."
  (unless (and (json-array-p value) (= (length value) 4) (every #'realp value)
               (plusp (aref value 2)) (plusp (aref value 3)))
    (fail path "expected [x, y, width, height] in pixels: the centre from canvas centre, then a positive size; got ~A"
          (describe-json value)))
  (coerce value 'list))

(defun parse-outline (value path)
  "An {\"color\", \"width\"} outline as two values, the RGBA colour and the width, each NIL when
missing."
  (check-shape value :object path)
  (check-keys value path :allowed '("color" "width") :supported '("color" "width"))
  (values (let ((c (gethash "color" value))) (and c (parse-color c (path-key path "color"))))
          (let ((w (field value "width" path :type :number)))
            (and w (non-negative-number w (path-key path "width"))))))

(defun parse-pixels (object key path default)
  "The positive number of pixels at KEY of OBJECT, or DEFAULT when it is missing."
  (let ((value (field object key path :type :number :default default)))
    (unless (plusp value) (fail (path-key path key) "expected a positive number of pixels"))
    value))

(defun parse-overlay-text (object path &key required)
  "The overlay's text: a non-empty string, or \"\" when it has none and none is REQUIRED."
  (multiple-value-bind (text present) (gethash "text" object)
    (cond ((not present) (if required (fail path "missing required key ~S" "text") ""))
          ((json-array-p text) (unsupported (path-key path "text") "text runs with their own styles"))
          ((not (stringp text)) (fail (path-key path "text") "expected a string, got ~A"
                                      (describe-json text)))
          ((string= text "") (fail (path-key path "text") "must not be empty"))
          (t text))))

(defun parse-shape (object path styles)
  (let ((shape (field object "shape" path :type :string :required t))
        (style (field object "style" path :type :string)))
    (unless (member shape '("rectangle" "rounded-rectangle" "ellipse" "highlight" "triangle")
                    :test #'string=)
      (fail (path-key path "shape") "unknown shape ~S; use ellipse, rectangle or triangle" shape))
    (unless (member shape '("rectangle" "ellipse" "triangle") :test #'string=)
      (unsupported (path-key path "shape") "~A shapes" shape))
    (multiple-value-bind (outline-color outline-width)
        (if (gethash "outline" object)
            (parse-outline (gethash "outline" object) (path-key path "outline"))
            (values nil nil))
      (make-shape-spec
       :shape (intern (string-upcase shape) :keyword)
       :rect (parse-rect (field object "rect" path :required t) (path-key path "rect"))
       :fill (parse-color (field object "color" path :default "#3478dc") (path-key path "color"))
       :outline-color (or outline-color '(255 255 255 255))
       :outline-width (or outline-width (if outline-color 4 0))
       :label-style (and style (style-named style styles (path-key path "style")))))))

(defun parse-line (object path)
  (make-line-spec :from (parse-point (field object "from" path :required t) (path-key path "from"))
                  :to (parse-point (field object "to" path :required t) (path-key path "to"))
                  :color (parse-color (field object "color" path :default "#ffffff")
                                      (path-key path "color"))
                  :thickness (parse-pixels object "thickness" path 6)))

(defun node-id-string (value path what)
  "A node id written as a string or a whole number, as a string."
  (cond ((and (stringp value) (string/= value "")) value)
        ((integerp value) (princ-to-string value))
        (t (fail path "expected ~A (a non-empty string or a whole number), got ~A" what
                 (describe-json value)))))

(defun parse-tree-node (object path earlier)
  "One tree node. EARLIER holds the nodes listed before it: its parent must be one of them, and
that parent must not already have a child on the same side."
  (check-shape object :object path)
  (check-keys object path :allowed '("id" "label" "parent" "side" "at" "note")
                          :supported '("id" "label" "parent" "side" "at" "note"))
  (let* ((id (node-id-string (field object "id" path :required t) (path-key path "id") "a node id"))
         (raw-parent (gethash "parent" object 'null))
         (parent (if (eq raw-parent 'null)
                     nil
                     (node-id-string raw-parent (path-key path "parent") "a node id or null")))
         (side-name (field object "side" path :type :string))
         (side (cond ((null side-name) nil)
                     ((string= side-name "left") :left)
                     ((string= side-name "right") :right)
                     (t (fail (path-key path "side") "expected left or right, got ~S" side-name))))
         (at (multiple-value-bind (value present) (gethash "at" object)
               (and present (parse-moment value (path-key path "at"))))))
    (when (find id earlier :key #'tree-node-id :test #'string=)
      (fail (path-key path "id") "a second node with id ~S" id))
    (cond ((null parent)
           (when side (fail (path-key path "side") "the root has no side"))
           (when earlier (fail (path-key path "parent") "only the first node is the root; give this one a parent")))
          ((null earlier) (fail (path-key path "parent") "the first node is the root; it has no parent"))
          ((not (find parent earlier :key #'tree-node-id :test #'string=))
           (fail (path-key path "parent") "no earlier node with id ~S; list each parent before its children"
                 parent))
          ((null side) (fail path "a node with a parent needs \"side\": \"left\" or \"right\""))
          ((find-if (lambda (node) (and (equal (tree-node-parent node) parent)
                                        (eq (tree-node-side node) side)))
                    earlier)
           (fail (path-key path "side") "node ~S already has a ~(~A~) child" parent side)))
    (make-tree-node :id id
                    :label (let ((label (field object "label" path :type :string :default id)))
                             (when (string= label "") (fail (path-key path "label") "must not be empty"))
                             label)
                    :parent parent :side side :at at :path path)))

(defun parse-tree (object path styles)
  (let* ((nodes-path (path-key path "nodes"))
         (nodes (let ((earlier '()))
                  (loop :for value :across (field object "nodes" path :type :array :required t)
                        :for i :from 0
                        :do (push (parse-tree-node value (path-index nodes-path i) (reverse earlier))
                                  earlier)
                        :finally (return (reverse earlier)))))
         (node-path (path-key path "node"))
         (edge-path (path-key path "edge"))
         (node (field object "node" path :type :object))
         (edge (field object "edge" path :type :object))
         (style (field object "style" path :type :string)))
    (when (null nodes) (fail nodes-path "a tree needs at least one node"))
    (when node
      (check-keys node node-path :allowed '("size" "color" "outline") :supported '("size" "color" "outline")))
    (when edge
      (check-keys edge edge-path :allowed '("color" "thickness") :supported '("color" "thickness")))
    (multiple-value-bind (outline-color outline-width)
        (if (and node (gethash "outline" node))
            (parse-outline (gethash "outline" node) (path-key node-path "outline"))
            (values nil nil))
      (make-tree-spec
       :nodes nodes
       :rect (let ((rect (gethash "rect" object))) (and rect (parse-rect rect (path-key path "rect"))))
       :node-size (and node (gethash "size" node) (parse-pixels node "size" node-path 1))
       :node-fill (parse-color (or (and node (gethash "color" node)) "#3478dc") (path-key node-path "color"))
       :node-outline-color (or outline-color '(255 255 255 255))
       :node-outline-width (or outline-width 4)
       :edge-color (parse-color (or (and edge (gethash "color" edge)) "#d9d9d9") (path-key edge-path "color"))
       :edge-thickness (if edge (parse-pixels edge "thickness" edge-path 6) 6)
       :every (non-negative-number (field object "every" path :type :number :default 1)
                                   (path-key path "every"))
       :label-style (and style (style-named style styles (path-key path "style")))))))

(defun parse-overlay (object path styles fps)
  (check-shape object :object path)
  (let* ((name (field object "kind" path :type :string :required t))
         (supported (rest (assoc name *overlay-supported* :test #'string=))))
    (unless (member name '("text" "image" "video" "pip" "arrow" "shape" "blur" "library" "line" "tree")
                    :test #'string=)
      (fail (path-key path "kind") "unknown overlay kind ~S" name))
    (unless supported (unsupported (path-key path "kind") "~A overlays" name))
    (check-keys object path :allowed *overlay-keys* :supported supported))
  (let* ((kind (intern (string-upcase (gethash "kind" object)) :keyword))
         (style-name (field object "style" path :type :string))
         (start (parse-moment (gethash "start" object 0) (path-key path "start"))))
    (make-overlay
     :kind kind
     :spec (ecase kind
             (:text nil)
             (:shape (parse-shape object path styles))
             (:line (parse-line object path))
             (:tree (parse-tree object path styles)))
     :text (if (member kind '(:text :shape))
               (parse-overlay-text object path :required (eq kind :text))
               "")
     :style (if (and style-name (eq kind :text))
                (style-named style-name styles (path-key path "style"))
                *default-text-style*)
     :position (parse-position (gethash "position" object) (path-key path "position"))
     :start start
     :duration (parse-overlay-duration (gethash "duration" object) (path-key path "duration") fps)
     :fade-in (non-negative-number (field object "fade_in" path :type :number :default 0)
                                   (path-key path "fade_in"))
     :fade-out (non-negative-number (field object "fade_out" path :type :number :default 0)
                                    (path-key path "fade_out"))
     :path path)))

(defun positive-weight (value path)
  (unless (and (realp value) (plusp value))
    (fail path "expected a positive number, got ~A" (describe-json value)))
  value)

(defun parse-shot-duration (object path fps)
  "A shot's duration: seconds, :AUTO (also when it is missing) or :MEDIA-END."
  (multiple-value-bind (duration present) (gethash "duration" object)
    (cond ((or (not present) (equal duration "auto")) :auto)
          ((stringp duration) (fail path "expected seconds, \"auto\" or {\"until\": ...}, got ~S"
                                    duration))
          ((hash-table-p duration)
           (check-keys duration path :allowed '("until" "until_word" "edge" "offset")
                                     :supported '("until"))
           (let ((until (field duration "until" path :type :string :required t)))
             (cond ((string= until "media_end") :media-end)
                   ((member until '("scene_end" "narration_end") :test #'string=)
                    (unsupported (path-key path "until") "until ~S" until))
                   (t (fail (path-key path "until") "unknown end ~S" until)))))
          (t (positive-number duration path)
             (frames-at-least-one duration path fps)
             duration))))

(defun parse-shot (object path fps)
  (check-shape object :object path)
  (check-keys object path :allowed *shot-keys* :supported *shot-supported*)
  (let ((asset (field object "asset" path :type :string :required t)))
    (when (string= asset "") (fail (path-key path "asset") "must not be empty"))
    (check-src asset (path-key path "asset"))
    (let ((duration (parse-shot-duration object (path-key path "duration") fps))
          (audio (field object "audio" path :type :string :default "mute")))
      (unless (member audio '("mute" "keep") :test #'string=)
        (fail (path-key path "audio") "expected \"mute\" or \"keep\", got ~S" audio))
      (make-shot :asset asset :duration duration :path path
                 :in (non-negative-number (field object "in" path :type :number :default 0)
                                          (path-key path "in"))
                 :weight (positive-weight (field object "weight" path :type :number :default 1)
                                          (path-key path "weight"))
                 :audio (if (string= audio "keep") :keep :mute)
                 :gain-db (field object "gain_db" path :type :number :default 0)
                 :framing (parse-framing (gethash "framing" object) (path-key path "framing"))
                 :transition-in (parse-transition (gethash "transition_in" object)
                                                  (path-key path "transition_in") fps)
                 :transition-out (parse-transition (gethash "transition_out" object)
                                                   (path-key path "transition_out") fps)))))

(defun parse-scene (object path fps styles)
  (check-shape object :object path)
  (check-keys object path :allowed *scene-keys* :supported *scene-supported*)
  (let* ((shots-json (field object "shots" path :type :array :default #()))
         (shots (loop :for shot :across shots-json
                      :for i :from 0
                      :collect (parse-shot shot (path-index (path-key path "shots") i) fps)))
         (duration (let ((d (gethash "duration" object)))
                     (and d (positive-number d (path-key path "duration")))))
         (gap (non-negative-number (field object "gap" path :type :number :default 0)
                                   (path-key path "gap")))
         (overlays (loop :for overlay :across (field object "overlays" path :type :array
                                                                         :default #())
                         :for i :from 0
                         :collect (parse-overlay overlay (path-index (path-key path "overlays") i) styles fps)))
         (narration (let ((n (gethash "narration" object)))
                      (cond ((null n) '())
                            ((stringp n) (list n))
                            ((and (vectorp n) (every #'stringp n)) (coerce n 'list))
                            (t (fail (path-key path "narration")
                                     "expected a segment id or a list of them, got ~A"
                                     (describe-json n))))))
         (scene (make-scene :id (field object "id" path :type :string)
                            :shots shots :gap gap :duration duration
                            :narration narration
                            :lead-in (non-negative-number
                                      (field object "lead_in" path :type :number :default 0)
                                      (path-key path "lead_in"))
                            :pad (non-negative-number (field object "pad" path :type :number :default 0)
                                                      (path-key path "pad"))
                            :transition (parse-transition (gethash "transition" object)
                                                          (path-key path "transition") fps :between t)
                            :overlays overlays)))
    (when (and (null shots) (null duration) (null narration))
      (fail path "a scene needs shots, narration or a duration"))
    (when (and duration
               (> (reduce #'+ shots :key (lambda (s) (if (realp (shot-duration s))
                                                         (tm:seconds->frames (shot-duration s) fps)
                                                         0))
                                    :initial-value 0)
                  (tm:seconds->frames duration fps)))
      (fail (path-key path "duration") "the shots run ~,3F s, longer than the scene's ~A s"
            (shots-length scene) duration))
    (let ((auto (position :auto shots :key #'shot-duration)))
      (when (and auto (null duration) (null narration))
        (fail (path-key (path-index (path-key path "shots") auto) "duration")
              "an automatic shot length needs its scene to have a duration or narration")))
    scene))

;;; Narration and music

(defun parse-voice (object path)
  (check-shape object :object path)
  (check-keys object path :allowed *voice-keys* :supported *voice-supported*)
  (let ((engine (field object "engine" path :type :string :default "audiate")))
    (make-voice :engine (cond ((string= engine "audiate") :audiate)
                              ((string= engine "file") :file)
                              ((member engine '("azure" "elevenlabs" "local") :test #'string=)
                               (unsupported (path-key path "engine") "the ~S engine" engine))
                              (t (fail (path-key path "engine") "unknown engine ~S" engine)))
                :id (field object "id" path :type :string))))

(defun parse-segment (object path default-voice)
  (check-shape object :object path)
  (check-keys object path :allowed *segment-keys* :supported *segment-supported*)
  (let* ((id (field object "id" path :type :string :required t))
         (text (field object "text" path :type :string))
         (audio (field object "audio" path :type :string))
         (voice (let ((v (gethash "voice" object)))
                  (and v (parse-voice v (path-key path "voice")))))
         (speaker (or voice default-voice)))
    (cond ((and text audio) (fail path "give either text or audio, not both"))
          ((and (null text) (null audio)) (fail path "needs text to speak or an audio recording"))
          ((and text (string= text "")) (fail (path-key path "text") "must not be empty")))
    (when audio (check-src audio (path-key path "audio")))
    (when text
      (case (voice-engine speaker)
        (:file (fail (path-key path "text") "the file engine only plays recordings; give audio"))
        (:audiate (unless (voice-id speaker)
                    (fail path "an Audiate voice needs an id (see Audiate's --list-voices)")))))
    (make-segment :id id :text text :audio audio :voice voice :path path
                  :gain (non-negative-number (field object "gain" path :type :number :default 1)
                                             (path-key path "gain")))))

(defun parse-narration (object path)
  (check-shape object :object path)
  (check-keys object path :allowed *narration-keys* :supported *narration-keys*)
  (let* ((voice (let ((v (gethash "voice" object)))
                  (if v (parse-voice v (path-key path "voice")) (make-voice))))
         (segments (loop :for s :across (field object "segments" path :type :array :required t)
                         :for i :from 0
                         :collect (parse-segment s (path-index (path-key path "segments") i) voice))))
    (loop :for (s . rest) :on segments
          :when (find (segment-id s) rest :key #'segment-id :test #'string=)
            :do (fail (path-key (segment-path (find (segment-id s) rest :key #'segment-id
                                                                        :test #'string=))
                                "id")
                      "duplicate segment id ~S" (segment-id s)))
    (make-narration :voice voice :segments segments
                    :normalize (field object "normalize" path :type :boolean :default nil))))

(defun parse-music (object path)
  (check-shape object :object path)
  (check-keys object path :allowed *music-keys* :supported *music-supported*)
  (let ((asset (field object "asset" path :type :string :required t))
        (start (gethash "start" object 0))
        (end (gethash "end" object "video_end")))
    (check-src asset (path-key path "asset"))
    (when (hash-table-p start) (unsupported (path-key path "start") "word anchors"))
    (non-negative-number start (path-key path "start"))
    (cond ((equal end "video_end") (setf end :video-end))
          ((hash-table-p end) (unsupported (path-key path "end") "word anchors"))
          ((and (realp end) (> end start)))
          (t (fail (path-key path "end") "expected \"video_end\" or seconds after the start, got ~A"
                   (describe-json end))))
    (make-music :asset asset :start start :end end :path path
                :in (non-negative-number (field object "in" path :type :number :default 0)
                                         (path-key path "in"))
                :gain-db (field object "gain_db" path :type :number :default 0)
                :fade-in (non-negative-number (field object "fade_in" path :type :number :default 0)
                                              (path-key path "fade_in"))
                :fade-out (non-negative-number (field object "fade_out" path :type :number :default 0)
                                               (path-key path "fade_out")))))

(defun check-narration-ids (narration scenes)
  "Every id a scene speaks names a segment, no segment is spoken twice, and every segment is
spoken somewhere."
  (let ((spoken '()))
    (loop :for scene :in scenes :for i :from 0
          :do (dolist (id (scene-narration scene))
                (let ((path (path-key (path-index "scenes" i) "narration")))
                  (unless (and narration
                               (find id (narration-segments narration) :key #'segment-id
                                                                       :test #'string=))
                    (fail path "no narration segment ~S" id))
                  (when (member id spoken :test #'string=)
                    (fail path "segment ~S is already spoken in an earlier scene" id))
                  (push id spoken))))
    (when narration
      (dolist (segment (narration-segments narration))
        (unless (member (segment-id segment) spoken :test #'string=)
          (fail (segment-path segment) "segment ~S is not spoken in any scene"
                (segment-id segment)))))))

(defun parse-video (document)
  "Validate the parsed JSON DOCUMENT (a jzon hash table) into a VIDEO."
  (check-shape document :object "")
  (check-keys document "" :allowed *top-level-keys* :supported *top-level-supported*)
  (let ((version (field document "cvir" "" :type :string :required t)))
    (unless (string= version "0.1")
      (fail "cvir" "this compiler reads cvir 0.1; the document says ~S" version)))
  (let* ((canvas (parse-canvas (field document "canvas" "" :type :object :required t) "canvas"))
         (assets (parse-assets (field document "assets" "" :type :object
                                                         :default (make-hash-table :test 'equal))
                               "assets"))
         (styles (parse-styles (field document "styles" "" :type :object) "styles"))
         (narration (let ((n (gethash "narration" document)))
                      (and n (parse-narration n "narration"))))
         (music (loop :for m :across (field document "music" "" :type :array :default #())
                      :for i :from 0
                      :collect (parse-music m (path-index "music" i))))
         (scenes-json (field document "scenes" "" :type :array :required t))
         (scenes (loop :for scene :across scenes-json
                       :for i :from 0
                       :collect (parse-scene scene (path-index "scenes" i) (canvas-fps canvas) styles))))
    (when (null scenes) (fail "scenes" "needs at least one scene"))
    (check-narration-ids narration scenes)
    (let ((seen '()))
      (loop :for scene :in scenes :for i :from 0
            :for id := (scene-id scene)
            :when id
              :do (when (member id seen :test #'string=)
                    (fail (path-key (path-index "scenes" i) "id") "duplicate scene id ~S" id))
                  (push id seen)))
    (make-video :title (field document "title" "" :type :string :required t)
                :description (field document "description" "" :type :string :default "")
                :target (parse-target (field document "target" "" :type :string
                                                                  :default "camtasia-2025")
                                      "target")
                :asset-root (field document "asset_root" "" :type :string)
                :canvas canvas :assets assets :styles styles :scenes scenes
                :narration narration :music music)))

(defun parse-cvir (input)
  "Parse and validate cvir JSON from INPUT (a string or a character stream)."
  (let ((document (handler-case (jzon:parse input)
                    (jzon:json-parse-error (e)
                      (fail nil "not valid JSON: ~A" e)))))
    (parse-video document)))

(defun parse-cvir-file (pathname)
  "Parse and validate the cvir file at PATHNAME (UTF-8)."
  (with-open-file (in pathname :external-format :utf-8)
    (parse-cvir in)))
