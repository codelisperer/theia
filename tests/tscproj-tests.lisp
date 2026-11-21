;;;; tscproj-tests.lisp --- the pure compiler.

(cl:in-package #:theia/tests)

(def-suite tscproj-suite :in theia)
(in-suite tscproj-suite)

(defun compile-json (cvir-string sources)
  "Compile CVIR-STRING with SOURCES and read the result back as parsed JSON."
  (jzon:parse (j:to-json-string (tsc:compile-project (ir:parse-cvir cvir-string) sources
                                                     :date "D"))))

(defun src (file w h &rest refs)
  (tsc:make-source :src refs :file-name file :width w :height h :last-mod "L" :time-added "A"))

(test framing-scale-factors
  ;; The core divides in doubles. Each expected value is the exact fraction rounded once to a
  ;; double, which is what slice 1 wrote: it divided exactly and then converted.
  (flet ((s (kind w h &optional (scale 1))
           (tsc:framing-scale-factor (ir:make-framing :kind kind :scale scale) w h 1920 1080))
         (dbl (x) (float x 1d0)))
    (is (eql (dbl 27/100) (s :fit 6000 4000)) "FF's frustrated.jpeg: fit 0.27")
    (is (eql 2d0 (s :fill 960 540)))
    (is (eql (dbl 6/5) (s :fill 1600 1200)) "4:3 fill matches the width, crops top and bottom")
    (is (eql (dbl 9/10) (s :fit 1600 1200)) "4:3 fit pillar-boxes")
    (is (eql 1d0 (s :native 853 480)))
    (is (eql (dbl 1920/853) (s :width 853 480)))
    (is (eql (dbl 1080/480) (s :height 853 480)))
    (is (eql 0.5d0 (s :custom 10 10 1/2)))))

(test top-level-shape
  (let ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2}]}")
                         (list (src "a.png" 960 540 "a.png")))))
    (is (string= "9.0" (jpath p "version")))
    (is (= 705600000 (jpath p "editRate")))
    (is (= 30 (jpath p "videoFormatFrameRate")))
    (is (= 1920 (jpath p "width")))
    (is (string= "Camtasia" (jpath p "authoringClientName" "name")))
    (is (string= "T" (jpath p "metadata" "Title")))
    (is (equalp #(0 0 0 255) (jpath p "timeline" "backgroundColor")))))

(test ids-are-dense-and-sequential
  ;; sourceBin 1..n, timeline n+1, clips n+2.. in timeline order.
  (let* ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1},{\"asset\":\"b\",\"duration\":1},{\"asset\":\"a\",\"duration\":1}]}")
                          (list (src "a.png" 960 540 "a.png") (src "b.png" 100 100 "b.png"))))
         (medias (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias")))
    (is (equalp '(1 2) (map 'list (lambda (s) (gethash "id" s)) (jpath p "sourceBin"))))
    (is (= 3 (jpath p "timeline" "id")))
    (is (equalp '(4 5 6) (map 'list (lambda (m) (gethash "id" m)) medias)))
    (is (equalp '(1 2 1) (map 'list (lambda (m) (gethash "src" m)) medias))
        "clips point at their sourceBin entry; a reused asset shares one entry")))

(test clips-are-back-to-back-on-the-frame-grid
  (let* ((p (compile-json (cvir "{\"gap\":1,\"shots\":[{\"asset\":\"a\",\"duration\":3.1},{\"asset\":\"a\",\"duration\":2}]}"
                                "{\"duration\":5,\"shots\":[{\"asset\":\"a\",\"duration\":1}]}"
                                "{\"shots\":[{\"asset\":\"a\",\"duration\":1}]}")
                          (list (src "a.png" 960 540 "a.png"))))
         (medias (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias"))
         (f 23520000))
    (is (equalp (list 0 (* 93 f) (* 183 f) (* 333 f))
                (map 'list (lambda (m) (gethash "start" m)) medias))
        "3.1 s = 93 frames; +2 s; +1 s gap; scene 2 lasts its 5 s duration though its shot is 1 s")
    (is (equalp (list (* 93 f) (* 60 f) (* 30 f) (* 30 f))
                (map 'list (lambda (m) (gethash "duration" m)) medias)))))

(test image-clip-fields
  (let* ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"framing\":{\"scale\":0.5,\"x\":-368,\"y\":20}}]}")
                          (list (src "a.png" 960 540 "a.png"))))
         (clip (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias" 0)))
    (is (string= "IMFile" (gethash "_type" clip)))
    (is (= 1 (gethash "mediaDuration" clip)) "a still is one frame of its source")
    (is (string= "a" (jpath clip "attributes" "ident")))
    (is (= 0.5d0 (jpath clip "parameters" "scale0")))
    (is (= -368 (jpath clip "parameters" "translation0")))
    (is (= 20 (jpath clip "parameters" "translation1")))))

(test zero-translation-is-omitted
  (let* ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1}]}")
                          (list (src "a.png" 960 540 "a.png"))))
         (params (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias" 0 "parameters")))
    (is (null (nth-value 1 (gethash "translation0" params))))
    (is (= 2 (gethash "scale0" params)))))

(test source-bin-entry
  (let* ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1}]}")
                          (list (src "a.png" 960 540 "a.png"))))
         (entry (jpath p "sourceBin" 0))
         (track (jpath entry "sourceTracks" 0)))
    (is (string= "a.png" (gethash "src" entry)))
    (is (equalp #(0 0 960 540) (gethash "rect" entry)))
    (is (= 1 (gethash "type" track)) "type 1 = still image")
    (is (= 10000000 (gethash "editRate" track)))
    (is (equalp #(0 1) (gethash "range" track)))))

(test key-order-follows-camtasia
  (let ((text (j:to-json-string (tsc:compile-project (ir:parse-cvir (cvir "{\"duration\":1}")) '()))))
    ;; No media here, so no sourceBin: Camtasia leaves an empty one out (round 6).
    (is (< (search "\"title\"" text) (search "\"editRate\"" text)
           (search "\"timeline\"" text) (search "\"metadata\"" text)))))

(defun keys-in-order (object)
  "OBJECT's keys in the order they appear in the JSON text (SBCL hash tables iterate in insertion
order, and jzon inserts in document order)."
  (loop :for key :being :the :hash-keys :of object :collect key))

(test written-the-way-camtasia-saves-it
  ;; Round 2 (2026-11-17): what Camtasia 2025 changed when it re-saved our demo, now written by us.
  (let* ((p (compile-json (cvir "{\"transition\":{\"dissolve\":0.5},
                                  \"shots\":[{\"asset\":\"a\",\"duration\":1,\"framing\":\"native\"},
                                             {\"asset\":\"a\",\"duration\":1}]}")
                          (list (src "a.png" 960 540 "a.png"))))
         (track (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0))
         (native (jpath track "medias" 0))
         (filled (jpath track "medias" 1)))
    (is (null (nth-value 1 (gethash "scale0" (gethash "parameters" native))))
        "a scale of 1 is left out")
    (is (= 2d0 (jpath filled "parameters" "scale0")))
    (is (equal "scale0" (first (keys-in-order (gethash "parameters" filled))))
        "scale comes before the crop keys")
    (is (equal "trimStartSum" (nth 4 (keys-in-order native)))
        "trimStartSum follows trackNumber")
    (is (equal "" (jpath native "metadata" "audiateLinkedSession")))
    (is (= 0d0 (jpath track "transitions" 0 "attributes" "Offset.x")))
    (is (equal '("Offset.x" "Offset.y" "bypass")
               (subseq (keys-in-order (jpath track "transitions" 0 "attributes")) 0 3))
        "a Dissolve's Offset comes before the common attributes")))

(test the-target-picks-the-project-format
  (flet ((version (target)
           (let ((p (compile-json (format nil "{\"cvir\":\"0.1\",\"title\":\"T\",~@[\"target\":\"~A\",~]\"canvas\":{},\"scenes\":[{\"duration\":1}]}"
                                          target)
                                  '())))
             (list (gethash "version" p) (jpath p "authoringClientName" "version")
                   (nth-value 1 (gethash "parameters" (gethash "timeline" p)))))))
    (is (equal '("9.0" "2025.0.1" nil) (version nil)) "Camtasia 2025 by default")
    (is (equal '("9.0" "2025.0.1" nil) (version "camtasia-2025")))
    (is (equal '("10.0" "2027.0.0" t) (version "camtasia-2027")))
    (is (equal '("10.0" "2027.0.0" t) (version "camtasia-editor")) "the Editor is Camtasia 2027"))
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"target\":\"camtasia-9\",\"canvas\":{},\"scenes\":[{\"duration\":1}]}"))
                  'ir:cvir-error "target")))
