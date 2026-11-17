;;;; ir.lisp --- the cvir authoring IR: parse and validate.
;;;;
;;;; cvir is the JSON a person or an agent writes to describe a video: canvas, assets, scenes,
;;;; shots (see docs/cvir.schema.json). This module turns parsed JSON (jzon hash tables and
;;;; vectors) into structs, and refuses anything it cannot vouch for:
;;;;
;;;; - CVIR-ERROR       the document is wrong (missing key, wrong type, unknown key, bad value).
;;;; - CVIR-UNSUPPORTED the document is valid cvir 0.1, but uses a feature this compiler does not
;;;;                    handle yet (narration, overlays, transitions, ...). Silently dropping it
;;;;                    would produce a video that quietly differs from what was asked for.
;;;;
;;;; Both carry the JSON path of the offending value, e.g. scenes[1].shots[0].duration.

(cl:in-package #:camtasia-toolkit/ir)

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
             (format stream "cvir~@[ ~A~]: not supported by camtasia-toolkit yet: ~A"
                     (cvir-error-path c) (cvir-error-message c))))
  (:documentation "Valid cvir 0.1 that this version of the compiler cannot honour."))

(defun fail (path control &rest args)
  (error 'cvir-error :path path :message (apply #'format nil control args)))

(defun unsupported (path control &rest args)
  (error 'cvir-unsupported :path path :message (apply #'format nil control args)))

(defun sub (path key)
  (if (or (null path) (string= path "")) key (format nil "~A.~A" path key)))

(defun idx (path index)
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
    (cond (present (check-shape value type (sub path key)))
          (required (fail path "missing required key ~S" key))
          (t default))))

(defun check-keys (object path &key allowed supported)
  "Every key of OBJECT must be in ALLOWED (cvir 0.1) and in SUPPORTED (this compiler).
Keys are checked in sorted order so the reported key does not depend on hash order."
  (let ((keys (sort (loop :for k :being :the :hash-keys :of object :collect k) #'string<)))
    (dolist (key keys)
      (cond ((not (member key allowed :test #'string=))
             (fail (sub path key) "unknown key; cvir 0.1 allows ~{~A~^, ~}" allowed))
            ((not (member key supported :test #'string=))
             (unsupported (sub path key) "the ~S key" key))))))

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

(defstruct shot
  "One base-layer visual. ASSET is an asset key or an inline path; DURATION is seconds."
  (asset "" :type string)
  (duration 0 :type real)
  (framing (make-framing) :type framing))

(defstruct scene
  "An ordered run of shots. DURATION, when given, is the scene's minimum length; GAP is empty
time after it."
  (id nil :type (or null string))
  (shots '() :type list)
  (gap 0 :type real)
  (duration nil :type (or null real)))

(defstruct video
  "A whole cvir document."
  (title "" :type string)
  (description "" :type string)
  (asset-root nil :type (or null string))
  (canvas (make-canvas) :type canvas)
  (assets '() :type list)
  (scenes '() :type list))

(defun shot-asset-src (video shot)
  "The src string SHOT refers to: its asset's src when ASSET names a declared asset, otherwise
ASSET itself, taken as an inline path."
  (let ((asset (find (shot-asset shot) (video-assets video) :key #'asset-key :test #'string=)))
    (if asset (asset-src asset) (shot-asset shot))))

(defun shots-length (scene)
  "Sum of SCENE's shot durations, in seconds."
  (reduce #'+ (scene-shots scene) :key #'shot-duration :initial-value 0))

(defun scene-length (scene)
  "SCENE's length in seconds, gap excluded: its DURATION when given, else the sum of its shots."
  (or (scene-duration scene) (shots-length scene)))

;;; ---------------------------------------------------------------------------------------------
;;; Parsers, one per cvir object

(defparameter *top-level-keys*
  '("cvir" "title" "description" "asset_root" "canvas" "assets" "styles" "narration" "music"
    "captions" "scenes" "markers" "export"))
(defparameter *top-level-supported*
  '("cvir" "title" "description" "asset_root" "canvas" "assets" "styles" "scenes"))

(defparameter *canvas-keys* '("width" "height" "fps" "background" "loudness" "normalize"))

(defparameter *scene-keys*
  '("id" "narration" "lead_in" "pad" "gap" "duration" "transition" "shots" "overlays" "marker"
    "note"))
(defparameter *scene-supported* '("id" "gap" "duration" "shots" "note"))

(defparameter *shot-keys*
  '("id" "asset" "in" "duration" "weight" "speed" "framing" "motion" "transition_in"
    "transition_out" "audio" "gain_db" "effects" "hotspot" "note"))
(defparameter *shot-supported* '("id" "asset" "in" "duration" "framing" "note"))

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
    (unless (plusp width) (fail (sub path "width") "must be positive"))
    (unless (plusp height) (fail (sub path "height") "must be positive"))
    (unless (tm:supported-fps-p fps)
      (fail (sub path "fps") "must be one of 24, 25, 30, 50, 60; got ~A" fps))
    (make-canvas :width width :height height :fps fps
                 :background (if background
                                 (parse-color background (sub path "background"))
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
          :for at := (sub path key)
          :collect (make-asset
                    :key key
                    :src (cond ((stringp value) (check-src value at))
                               ((hash-table-p value)
                                (check-keys value at :allowed '("src" "in" "note")
                                                     :supported '("src" "in" "note"))
                                (when (gethash "in" value)
                                  (non-negative-number (gethash "in" value) (sub at "in")))
                                (check-src (field value "src" at :type :string :required t)
                                           (sub at "src")))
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
           (positive-number scale (sub path "scale"))
           (make-framing :kind :custom :scale scale
                         :x (field value "x" path :type :number :default 0)
                         :y (field value "y" path :type :number :default 0))))
        (t (fail path "expected a framing name or object, got ~A" (describe-json value)))))

(defun parse-shot (object path fps)
  (check-shape object :object path)
  (check-keys object path :allowed *shot-keys* :supported *shot-supported*)
  (let ((asset (field object "asset" path :type :string :required t)))
    (when (string= asset "") (fail (sub path "asset") "must not be empty"))
    (check-src asset (sub path "asset"))
    (multiple-value-bind (duration present) (gethash "duration" object)
      (cond ((not present)
             (unsupported (sub path "duration") "automatic shot length; give the seconds"))
            ((or (stringp duration) (hash-table-p duration))
             (unsupported (sub path "duration") "~A; give the seconds" (describe-json duration)))
            (t (positive-number duration (sub path "duration"))))
      (when (< (tm:seconds->frames duration fps) 1)
        (fail (sub path "duration") "~A s is shorter than one frame at ~D fps" duration fps))
      (make-shot :asset asset :duration duration
                 :framing (parse-framing (gethash "framing" object) (sub path "framing"))))))

(defun parse-scene (object path fps)
  (check-shape object :object path)
  (check-keys object path :allowed *scene-keys* :supported *scene-supported*)
  (let* ((shots-json (field object "shots" path :type :array :default #()))
         (shots (loop :for shot :across shots-json
                      :for i :from 0
                      :collect (parse-shot shot (idx (sub path "shots") i) fps)))
         (duration (let ((d (gethash "duration" object)))
                     (and d (positive-number d (sub path "duration")))))
         (gap (non-negative-number (field object "gap" path :type :number :default 0)
                                   (sub path "gap")))
         (scene (make-scene :id (field object "id" path :type :string)
                            :shots shots :gap gap :duration duration)))
    (when (and (null shots) (null duration))
      (fail path "a scene needs shots or a duration"))
    (when (and duration
               (> (reduce #'+ shots :key (lambda (s) (tm:seconds->frames (shot-duration s) fps))
                                    :initial-value 0)
                  (tm:seconds->frames duration fps)))
      (fail (sub path "duration") "the shots run ~,3F s, longer than the scene's ~A s"
            (shots-length scene) duration))
    scene))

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
         (scenes-json (field document "scenes" "" :type :array :required t))
         (scenes (loop :for scene :across scenes-json
                       :for i :from 0
                       :collect (parse-scene scene (idx "scenes" i) (canvas-fps canvas)))))
    (field document "styles" "" :type :object)
    (when (null scenes) (fail "scenes" "needs at least one scene"))
    (let ((seen '()))
      (loop :for scene :in scenes :for i :from 0
            :for id := (scene-id scene)
            :when id
              :do (when (member id seen :test #'string=)
                    (fail (sub (idx "scenes" i) "id") "duplicate scene id ~S" id))
                  (push id seen)))
    (make-video :title (field document "title" "" :type :string :required t)
                :description (field document "description" "" :type :string :default "")
                :asset-root (field document "asset_root" "" :type :string)
                :canvas canvas :assets assets :scenes scenes)))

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
