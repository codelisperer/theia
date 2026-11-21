;;;; build.lisp --- the effectful shell around the compiler.
;;;;
;;;; Reads the cvir file, resolves every media reference to a file on disk (speaking narration
;;;; text through Audiate first), probes it, copies it into the bundle, and writes the compiled
;;;; JSON. Camtasia 2025 keeps a project as a folder named
;;;; NAME.tscproj with the media inside and the JSON in NAME.tscproj/NAME.tscproj, with each
;;;; sourceBin src a bare file name relative to that folder. That is the layout written here.

(cl:in-package #:theia/build)

(defun sanitize-name (name)
  "NAME made safe as a Windows file name: reserved characters become -, and leading or trailing
spaces and dots are dropped."
  (let ((clean (map 'string (lambda (c)
                              (if (or (find c "<>:\"/\\|?*") (< (char-code c) 32)) #\- c))
                    name)))
    (string-trim " ." clean)))

(defun project-name (video ir-pathname)
  "The bundle name: the IR title, else the IR file's name, made file-name safe."
  (let ((name (sanitize-name (if (plusp (length (ir:video-title video)))
                                 (ir:video-title video)
                                 (or (pathname-name ir-pathname) "")))))
    (if (string= name "") "untitled" name)))

(defun native-file (string base)
  "The file named by the native or forward-slash path STRING, relative to directory BASE."
  (uiop:merge-pathnames* (uiop:parse-native-namestring string) base))

(defun asset-root (video ir-pathname)
  "The directory relative asset paths resolve against: asset_root relative to the IR file's
folder, or that folder itself."
  (let ((ir-dir (uiop:pathname-directory-pathname ir-pathname)))
    (if (ir:video-asset-root video)
        (uiop:merge-pathnames* (path:directory-pathname (ir:video-asset-root video)) ir-dir)
        ir-dir)))

(defun stamp (universal-time &key fraction utc)
  "Camtasia's compact timestamp: 20250412T145533[.000000]. Local time unless UTC is true;
a source's lastMod is UTC, as Camtasia 2025 rewrites it on save (round 1, 2026-11-17)."
  (multiple-value-bind (s m h day mon year)
      (if utc (decode-universal-time universal-time 0) (decode-universal-time universal-time))
    (format nil "~4,'0D~2,'0D~2,'0DT~2,'0D~2,'0D~2,'0D~:[~;.000000~]"
            year mon day h m s fraction)))

(defun display-date (universal-time)
  "The metadata Date string Camtasia writes: 2026-11-16 08:33:35 PM."
  (multiple-value-bind (s m h day mon year) (decode-universal-time universal-time)
    (format nil "~4,'0D-~2,'0D-~2,'0D ~2,'0D:~2,'0D:~2,'0D ~A"
            year mon day (let ((h12 (mod h 12))) (if (zerop h12) 12 h12)) m s
            (if (< h 12) "AM" "PM"))))

(defun unique-file-name (name taken)
  "NAME, or NAME with (2), (3), ... before its extension when TAKEN already has it."
  (if (not (member name taken :test #'string-equal))
      name
      (let* ((dot (position #\. name :from-end t))
             (stem (if dot (subseq name 0 dot) name))
             (ext (if dot (subseq name dot) "")))
        (loop :for n :from 2
              :for candidate := (format nil "~A(~D)~A" stem n ext)
              :unless (member candidate taken :test #'string-equal)
                :return candidate))))

(defun probe-source (truename at)
  "The kind of TRUENAME, its pixel size and its media streams, as four values. Signals
CVIR-ERROR at AT for a file the probe cannot read, and CVIR-UNSUPPORTED for a format it does not
know."
  (handler-case
      (cond ((probe:image-file-p truename)
             (multiple-value-bind (w h) (probe:image-dimensions truename)
               (values :image w h '())))
            ((probe:media-file-p truename)
             (let ((info (probe:media-info truename)))
               (multiple-value-bind (w h) (probe:media-size info)
                 (when (and (probe:media-has info :video) (or (zerop w) (zerop h)))
                   (error 'ir:cvir-error :path at :message "the video has no picture size"))
                 (values (if (probe:media-has info :video) :video :audio) w h
                         (probe:media-info-tracks info)))))
            (t (error 'ir:cvir-unsupported
                      :path at
                      :message (format nil "~A media (~A)" (or (pathname-type truename) "extension-less")
                                       "stills: .png .jpg .jpeg; video: .mp4 .mov .m4v; audio: .wav .m4a"))))
    (probe:probe-error (e)
      (error 'ir:cvir-error :path at :message (princ-to-string e)))))

(defun source-references (video)
  "Every media reference in VIDEO, in the order its sources go into the bin: per scene its shots
then the narration it speaks, then the music. Each is (SRC AT NEEDS SEGMENT): SRC the IR src
string (narration:<id> for spoken text), AT the JSON path for errors, NEEDS :PICTURE or :SOUND,
and SEGMENT the narration segment it speaks, if any."
  (let ((narration (ir:video-narration video)))
    (append
     (loop :for scene :in (ir:video-scenes video) :for si :from 0
           :append (loop :for shot :in (ir:scene-shots scene) :for hi :from 0
                         :collect (list (ir:shot-asset-src video shot)
                                        (format nil "scenes[~D].shots[~D].asset" si hi)
                                        :picture nil))
           :append (loop :for id :in (ir:scene-narration scene)
                         :for segment := (find id (ir:narration-segments narration)
                                               :key #'ir:segment-id :test #'string=)
                         :collect (list (tsc:segment-src video segment)
                                        (ir:path-key (ir:segment-path segment)
                                                     (if (ir:segment-audio segment) "audio" "text"))
                                        :sound segment)))
     (loop :for music :in (ir:video-music video)
           :collect (list (ir:asset-src-for video (ir:music-asset music))
                          (ir:path-key (ir:music-path music) "asset")
                          :sound nil)))))

(defun spoken-file (video segment at)
  "The cached WAV of SEGMENT's text, spoken now if it is not cached yet, and as a second value
the pathname of its words file."
  (let ((voice (or (ir:segment-voice segment) (ir:narration-voice (ir:video-narration video)))))
    (handler-case (narrate:speak (ir:segment-text segment) (ir:voice-id voice))
      (narrate:narration-error (e)
        (error 'ir:cvir-error :path at :message (princ-to-string e))))))

(defun read-words (pathname at)
  "The words of an Audiate words file ({duration, text, words: [{word, start, end}]}) as
(text start end) lists, times in seconds rounded to the millisecond."
  (flet ((seconds (x) (/ (round (* (rational x) 1000)) 1000)))
    (handler-case
        (let ((json (with-open-file (in pathname :external-format :utf-8) (jzon:parse in))))
          (loop :for w :across (gethash "words" json)
                :collect (list (gethash "word" w) (seconds (gethash "start" w))
                               (seconds (gethash "end" w)))))
      (error (e)
        (error 'ir:cvir-error :path at
               :message (format nil "unreadable word timings ~A: ~A" (path:native-name pathname) e))))))

(defun resolve-sources (video root now)
  "Resolve every media reference in VIDEO to a probed SOURCE, in first-use order, speaking
narration text through Audiate (or its cache) on the way. Signals CVIR-ERROR, with the JSON path,
for a missing or unreadable file or media of the wrong kind, and CVIR-UNSUPPORTED for a format
not read yet. Returns the sources and, as a second value, a list of (SOURCE . PATHNAME)."
  (let ((by-truename '())   ; (truename-string . source)
        (copies '())
        (narration (ir:video-narration video)))
    (loop :for (src at needs segment) :in (source-references video)
          :for spoken := (and segment (null (ir:segment-audio segment)))
          :for (file words-file) := (if spoken
                                            (multiple-value-list (spoken-file video segment at))
                                            (list (native-file src root) nil))
          :for truename := (probe-file file)
          :do (unless (and truename (pathname-name truename))
                (error 'ir:cvir-error :path at
                       :message (format nil "file not found: ~A" (path:native-name file))))
              (let* ((key (path:native-name truename))
                     (known (cdr (assoc key by-truename :test #'string-equal))))
                (multiple-value-bind (kind w h tracks)
                    (if known
                        (values (tsc:source-kind known) 0 0 (tsc:source-tracks known))
                        (probe-source truename at))
                  (when (and (eq needs :picture) (eq kind :audio))
                    (error 'ir:cvir-error :path at
                           :message "this file is sound only; a shot needs a picture or a video"))
                  (when (and (eq needs :sound)
                             (not (find :audio tracks :key #'probe:media-track-kind)))
                    (error 'ir:cvir-error :path at :message "this file has no sound"))
                  (if known
                      (pushnew src (tsc:source-src known) :test #'string=)
                      (let ((source (tsc:make-source
                                     :src (list src)
                                     :file-name (unique-file-name
                                                 (if spoken
                                                     (format nil "~A.wav"
                                                             (sanitize-name (ir:segment-id segment)))
                                                     (file-namestring truename))
                                                 (mapcar (lambda (c) (tsc:source-file-name (cdr c)))
                                                         by-truename))
                                     :kind kind :width w :height h :tracks tracks
                                     ;; Audiate levels its own speech; Camtasia leaves it alone.
                                     :normalize (if segment (ir:narration-normalize narration) t)
                                     :words (and words-file (read-words words-file at))
                                     :last-mod (stamp (file-write-date truename) :utc t)
                                     :time-added (stamp now :fraction t))))
                        (push (cons key source) by-truename)
                        (push (cons source truename) copies))))))
    (values (nreverse (mapcar #'cdr by-truename)) (nreverse copies))))

(defun build-project (ir-file out-dir &key name force target (now (get-universal-time)))
  "Compile the cvir file IR-FILE into OUT-DIR/NAME.tscproj/ and return the pathname of the project
JSON inside it. NAME defaults to the IR title. TARGET, a keyword from IR:*TARGETS*, overrides the
document's target. An existing bundle is replaced only with FORCE."
  (let* ((ir-pathname (merge-pathnames (uiop:parse-native-namestring (path:native-name ir-file))))
         (video (let ((video (ir:parse-cvir-file ir-pathname)))
                  (when target (setf (ir:video-target video) target))
                  video))
         (name (if name (sanitize-name name) (project-name video ir-pathname)))
         (root (asset-root video ir-pathname))
         (out (uiop:merge-pathnames* (path:directory-pathname (path:native-name out-dir))
                                     (uiop:getcwd)))
         (bundle (uiop:merge-pathnames* (path:directory-pathname (format nil "~A.tscproj" name)) out))
         (project-file (merge-pathnames (make-pathname :name name :type "tscproj") bundle)))
    (multiple-value-bind (sources copies) (resolve-sources video root now)
      (when (uiop:directory-exists-p bundle)
        (unless force
          (error "~A already exists; pass :force (--force) to replace it." (path:native-name bundle)))
        (fs:delete-tree bundle))
      (ensure-directories-exist bundle)
      (loop :for (source . from) :in copies
            :do (uiop:copy-file from (native-file (tsc:source-file-name source) bundle)))
      (j:write-json-file (tsc:compile-project video sources :date (display-date now)) project-file)
      (log:info "wrote Camtasia project" :path (path:native-name project-file)
                :sources (length sources))
      project-file)))

;;; ---------------------------------------------------------------------------------------------
;;; Demo: a self-contained cvir video with generated media, for checking a build in Camtasia.

(defparameter +demo-cvir+
  "{
  \"cvir\": \"0.1\",
  \"title\": \"cvir titles and transitions\",
  \"description\": \"Generated by theia demo: stills, framings, a scene gap, titles, transitions.\",
  \"canvas\": { \"width\": 1920, \"height\": 1080, \"fps\": 30, \"background\": \"#101820\" },
  \"assets\": {
    \"wide\": \"wide.png\",
    \"tall\": \"tall.png\",
    \"square\": \"square.png\"
  },
  \"styles\": {
    \"title\": { \"font\": \"Arial\", \"size\": 110, \"weight\": \"bold\", \"color\": \"#FFFFFF\",
               \"outline\": { \"color\": \"#000000\", \"width\": 4 } },
    \"sub\": { \"extends\": \"title\", \"size\": 60, \"weight\": \"regular\", \"color\": \"#FFD24A\" },
    \"label\": { \"extends\": \"sub\", \"size\": 48, \"box\": [700, 160] }
  },
  \"scenes\": [
    { \"id\": \"intro\", \"gap\": 1, \"transition\": { \"dissolve\": 1 },
      \"shots\": [
        { \"asset\": \"wide\", \"duration\": 3, \"framing\": \"fill\", \"transition_in\": \"fade\",
          \"note\": \"lime card, fills the frame (scale 2), fades in from black over 1 s\" },
        { \"asset\": \"tall\", \"duration\": 3, \"framing\": \"fit\",
          \"note\": \"blue portrait card, pillar-boxed; a 1 s dissolve across the cut at 3 s\" }
      ],
      \"overlays\": [
        { \"kind\": \"text\", \"text\": \"Hello from cvir\", \"style\": \"title\",
          \"position\": \"upper-third\", \"start\": 0.5, \"duration\": 2 },
        { \"kind\": \"text\", \"text\": \"slice 3: titles and transitions\", \"style\": \"sub\",
          \"position\": \"lower-third\", \"start\": 1, \"fade_in\": 0.5, \"fade_out\": 0.5,
          \"note\": \"overlaps the title, so it goes on its own track; lasts until the scene ends\" }
      ] },
    { \"id\": \"positions\", \"transition\": { \"type\": \"Glow\", \"duration\": 0.5 },
      \"shots\": [
        { \"asset\": \"square\", \"duration\": 2, \"framing\": { \"scale\": 1, \"x\": -500, \"y\": 200 },
          \"note\": \"orange square, left of centre and ABOVE it (+y is up)\" },
        { \"asset\": \"wide\", \"duration\": 2, \"framing\": \"native\", \"transition_out\": \"fade\",
          \"note\": \"the lime card at its own size, centred; Glow across the cut, fades to black\" }
      ],
      \"overlays\": [
        { \"kind\": \"text\", \"text\": \"+y is up\", \"style\": \"label\", \"position\": \"top-right\",
          \"duration\": 2 },
        { \"kind\": \"text\", \"text\": \"Two lines\\nof text\", \"style\": \"label\",
          \"position\": \"bottom-left\", \"start\": 2 }
      ] }
  ]
}
"
  "The demo video. Expected timeline:
track 1 (photos): lime fill 0-3 s fading in from black over 0-1 s; a 1 s Dissolve across the cut
  at 3 s; blue fit 3-6 s; background 6-7 s; orange square 7-9 s; a 0.5 s Glow across the cut at
  9 s; lime native 9-11 s fading out to black over 10-11 s.
track 2: \"Hello from cvir\" 0.5-2.5 s, upper third, bold white with a black outline;
  \"+y is up\" 7-9 s top right; \"Two lines / of text\" 9-11 s bottom left, on two lines.
track 3: \"slice 3: titles and transitions\" 1-6 s, lower third, gold, fading in and out over 0.5 s.
(Camtasia numbers tracks from 1 in its window; the file numbers them from 0.)")

(defun write-demo (out-dir &key force target)
  "Write the demo media and cvir file to OUT-DIR/demo-input/, build it into OUT-DIR, and return
the project JSON's pathname."
  (let* ((out (uiop:merge-pathnames* (path:directory-pathname (path:native-name out-dir))
                                     (uiop:getcwd)))
         (input (uiop:merge-pathnames* (path:directory-pathname "demo-input") out))
         (cvir (merge-pathnames "demo.cvir.json" input)))
    (ensure-directories-exist input)
    (png:write-png (merge-pathnames "wide.png" input) 960 540
                   (png:framed-card 960 540 '(122 201 67) '(20 20 20)))
    (png:write-png (merge-pathnames "tall.png" input) 540 960
                   (png:framed-card 540 960 '(52 120 220) '(255 255 255)))
    (png:write-png (merge-pathnames "square.png" input) 400 400
                   (png:framed-card 400 400 '(240 140 30) '(255 255 255)))
    (with-open-file (s cvir :direction :output :if-exists :supersede :external-format :utf-8)
      (write-string +demo-cvir+ s))
    (build-project cvir out :force force :target target)))
