;;;; build.lisp --- the effectful shell around the compiler.
;;;;
;;;; Reads the cvir file, resolves every shot's asset to a file on disk, probes it, copies it into
;;;; the bundle, and writes the compiled JSON. Camtasia 2025 keeps a project as a folder named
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

(defun resolve-sources (video root now)
  "Resolve every shot's asset to a probed SOURCE, in first-use order. Signals CVIR-ERROR, with
the shot's JSON path, for a missing or unreadable file, and CVIR-UNSUPPORTED for media other than
still images. Returns the sources and, as a second value, a list of (SOURCE . PATHNAME)."
  (let ((by-truename '())   ; (truename-string . source)
        (copies '()))
    (loop :for scene :in (ir:video-scenes video) :for si :from 0
          :do (loop :for shot :in (ir:scene-shots scene) :for hi :from 0
                    :for at := (format nil "scenes[~D].shots[~D].asset" si hi)
                    :for src := (ir:shot-asset-src video shot)
                    :for file := (native-file src root)
                    :for truename := (probe-file file)
                    :do (unless (and truename (pathname-name truename))
                          (error 'ir:cvir-error :path at
                                 :message (format nil "file not found: ~A" (path:native-name file))))
                        (unless (probe:image-file-p truename)
                          (error 'ir:cvir-unsupported :path at
                                 :message (format nil "~A media (only .png, .jpg and .jpeg stills so far)"
                                                  (or (pathname-type truename) "extension-less"))))
                        (let* ((key (path:native-name truename))
                               (known (cdr (assoc key by-truename :test #'string-equal))))
                          (if known
                              (pushnew src (tsc:source-src known) :test #'string=)
                              (multiple-value-bind (w h)
                                  (handler-case (probe:image-dimensions truename)
                                    (probe:probe-error (e)
                                      (error 'ir:cvir-error :path at :message (princ-to-string e))))
                                (let ((source (tsc:make-source
                                               :src (list src)
                                               :file-name (unique-file-name
                                                           (file-namestring truename)
                                                           (mapcar (lambda (c) (tsc:source-file-name (cdr c)))
                                                                   by-truename))
                                               :width w :height h
                                               :last-mod (stamp (file-write-date truename) :utc t)
                                               :time-added (stamp now :fraction t))))
                                  (push (cons key source) by-truename)
                                  (push (cons source truename) copies)))))))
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
