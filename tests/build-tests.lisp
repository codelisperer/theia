;;;; build-tests.lisp --- the shell end to end: files in, bundle out.

(cl:in-package #:theia/tests)

(def-suite build-suite :in theia)
(in-suite build-suite)

(defun write-text (pathname text)
  (with-open-file (out pathname :direction :output :if-exists :supersede :external-format :utf-8)
    (write-string text out))
  pathname)

(test builds-a-bundle-with-copied-media
  (with-temp-dir (dir)
    (let ((media (merge-pathnames "media/" dir)))
      (ensure-directories-exist media)
      (write-test-png media "a.png" 96 54)
      (write-test-png media "b.png" 30 40)
      (let* ((ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                                  "{\"cvir\":\"0.1\",\"title\":\"My: Video?\",\"asset_root\":\"media\",
                                    \"canvas\":{},\"assets\":{\"a\":\"a.png\",\"b\":\"b.png\"},
                                    \"scenes\":[{\"shots\":[{\"asset\":\"a\",\"duration\":1},
                                                            {\"asset\":\"b\",\"duration\":1,\"framing\":\"fit\"},
                                                            {\"asset\":\"a\",\"duration\":1}]}]}"))
             (project (build:build-project ir-file (merge-pathnames "out/" dir)))
             (bundle (uiop:pathname-directory-pathname project)))
        (is (string= "My- Video-" (pathname-name project)) "title made file-name safe")
        (is (string= "My- Video-.tscproj" (car (last (pathname-directory bundle)))))
        (is (probe-file (merge-pathnames "a.png" bundle)))
        (is (probe-file (merge-pathnames "b.png" bundle)))
        (let ((p (read-json project)))
          (is (= 2 (length (jpath p "sourceBin"))) "a is used twice but stored once")
          (is (equalp #(0 0 96 54) (jpath p "sourceBin" 0 "rect")) "probed from the file")
          (is (= 3 (length (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias"))))
          (is (= 27d0 (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks" 0 "medias" 1
                             "parameters" "scale0"))
              "30x40 fit into 1920x1080 is 27x"))))))

(test missing-files-name-the-shot
  (with-temp-dir (dir)
    (let ((ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                               "{\"cvir\":\"0.1\",\"title\":\"V\",\"canvas\":{},
                                 \"scenes\":[{\"shots\":[{\"asset\":\"nope.png\",\"duration\":1}]}]}")))
      (is (signals-at (lambda () (build:build-project ir-file (merge-pathnames "out/" dir)))
                      'ir:cvir-error "scenes[0].shots[0].asset")))))

(test unreadable-or-unknown-media-names-the-shot
  (with-temp-dir (dir)
    (write-text (merge-pathnames "clip.mov" dir) "not really a movie")
    (write-text (merge-pathnames "song.mp3" dir) "not read yet")
    (flet ((build-with (asset)
             (let ((ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                                        (format nil "{\"cvir\":\"0.1\",\"title\":\"V\",\"canvas\":{},\"scenes\":[{\"shots\":[{\"asset\":\"~A\",\"duration\":1}]}]}" asset))))
               (lambda () (build:build-project ir-file (merge-pathnames "out/" dir) :force t)))))
      (is (signals-at (build-with "clip.mov") 'ir:cvir-error "scenes[0].shots[0].asset")
          "a .mov that is not a QuickTime file")
      (is (signals-at (build-with "song.mp3") 'ir:cvir-unsupported "scenes[0].shots[0].asset")
          "MP3 is not read yet"))))

(test existing-bundles-need-force
  (with-temp-dir (dir)
    (write-test-png dir "a.png" 8 8)
    (let ((ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                               "{\"cvir\":\"0.1\",\"title\":\"V\",\"canvas\":{},
                                 \"scenes\":[{\"shots\":[{\"asset\":\"a.png\",\"duration\":1}]}]}"))
          (out (merge-pathnames "out/" dir)))
      (build:build-project ir-file out)
      (signals error (build:build-project ir-file out))
      (is (probe-file (build:build-project ir-file out :force t))))))

(test same-name-different-files-get-distinct-names
  (with-temp-dir (dir)
    (ensure-directories-exist (merge-pathnames "x/" dir))
    (ensure-directories-exist (merge-pathnames "y/" dir))
    (write-test-png (merge-pathnames "x/" dir) "pic.png" 10 10)
    (write-test-png (merge-pathnames "y/" dir) "pic.png" 20 20)
    (let* ((ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                                "{\"cvir\":\"0.1\",\"title\":\"V\",\"canvas\":{},
                                  \"scenes\":[{\"shots\":[{\"asset\":\"x/pic.png\",\"duration\":1},
                                                          {\"asset\":\"y/pic.png\",\"duration\":1}]}]}"))
           (p (read-json (build:build-project ir-file (merge-pathnames "out/" dir)))))
      (is (equalp '("pic.png" "pic(2).png")
                  (map 'list (lambda (s) (gethash "src" s)) (jpath p "sourceBin")))))))

(test demo-builds
  (with-temp-dir (dir)
    (let* ((project (build:write-demo dir))
           (p (read-json project))
           (tracks (jpath p "timeline" "sceneTrack" "scenes" 0 "csml" "tracks"))
           (medias (jpath tracks 0 "medias"))
           (texts (lambda (track) (map 'list (lambda (m) (jpath m "def" "text"))
                                       (jpath tracks track "medias")))))
      (is (string= "cvir titles and transitions" (pathname-name project)))
      (is (= 3 (length (jpath p "sourceBin"))))
      (is (= 3 (length tracks)) "photos, then two tracks of titles")
      (is (= 4 (length medias)))
      (is (= (* 9 705600000) (gethash "start" (aref medias 3)))
          "the last clip starts at 9 s: 3 + 3 + 1 s gap + 2")
      (is (equal (list "Hello from cvir" "+y is up" (format nil "Two lines~Cof text" #\Return))
                 (funcall texts 1)))
      (is (equal '("slice 3: titles and transitions") (funcall texts 2)))
      (is (equal '("Fade" "Dissolve" "Glow" "Fade")
                 (map 'list (lambda (tr) (gethash "name" tr)) (jpath tracks 0 "transitions"))))
      (is (equal '(5 6 7 8 9 10 11 12)
                 (loop :for track :across tracks
                       :append (map 'list (lambda (m) (gethash "id" m)) (gethash "medias" track))))
          "ids walk the tracks in order after sourceBin 1-3 and the timeline 4"))))

(test cli-exit-codes
  (with-temp-dir (dir)
    (let ((*standard-output* (make-broadcast-stream))
          (*error-output* (make-broadcast-stream))
          (bad (write-text (merge-pathnames "bad.cvir.json" dir) "{\"cvir\":\"0.1\"}")))
      (is (= 1 (theia:run-cli (list "validate" (namestring bad)))))
      (is (= 2 (theia:run-cli (list "validate"))))
      (is (= 0 (theia:run-cli (list "demo" (namestring dir))))))))

(test last-mod-is-the-file-time-in-utc
  ;; Camtasia 2025 rewrites sourceBin lastMod as the file's modification time in UTC (round 1).
  (with-temp-dir (dir)
    (let* ((png (write-test-png dir "a.png" 8 8))
           (ir-file (write-text (merge-pathnames "v.cvir.json" dir)
                                (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1}]}")))
           (project (build:build-project ir-file (merge-pathnames "out/" dir))))
      (multiple-value-bind (s m h day mon year) (decode-universal-time (file-write-date png) 0)
        (is (string= (format nil "~4,'0D~2,'0D~2,'0DT~2,'0D~2,'0D~2,'0D" year mon day h m s)
                     (jpath (read-json project) "sourceBin" 0 "lastMod")))))))
