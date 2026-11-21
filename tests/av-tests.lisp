;;;; av-tests.lisp --- video, sound, narration and music (slice 4).

(cl:in-package #:theia/tests)

(def-suite av-suite :in theia)
(in-suite av-suite)

;;; Probing

(test wav-streams
  (with-temp-dir (dir)
    (let ((track (first (probe:media-info-tracks
                         (probe:media-info (write-test-wav dir "a.wav" 3/2 :rate 44100 :channels 1))))))
      (is (eq :audio (probe:media-track-kind track)))
      (is (= 66150 (probe:media-track-range track)) "samples")
      (is (= 44100 (probe:media-track-edit-rate track)) "a WAV counts in samples, as Camtasia does")
      (is (= 1 (probe:media-track-channels track)))
      (is (= 16 (probe:media-track-bit-depth track))))))

(test mp4-streams
  (with-temp-dir (dir)
    (let* ((info (probe:media-info (write-test-mp4 dir "v.mp4" :seconds 4 :width 640 :height 360 :fps 25)))
           (tracks (probe:media-info-tracks info)))
      (is (equal '(:video :audio) (mapcar #'probe:media-track-kind tracks)))
      (is (equal '(100000 192000) (mapcar #'probe:media-track-range tracks))
          "no edit list: each track's own duration ...")
      (is (equal '(25000 48000) (mapcar #'probe:media-track-edit-rate tracks)) "... at its own timescale")
      (is (= 25 (probe:media-track-sample-rate (first tracks))) "frames per second")
      (is (= 48000 (probe:media-track-sample-rate (second tracks))))
      (is (= 2 (probe:media-track-channels (second tracks))))
      (is (equal '(640 360) (multiple-value-list (probe:media-size info))))
      (is (= 4 (probe:media-seconds info :video))))))

(test mp4-edit-lists-set-the-length
  ;; What Camtasia records, checked on 35 videos in Bob's projects (round 5, 2026-11-21): a
  ;; track with an edit list is as long as the list, counted in the movie's timescale.
  (with-temp-dir (dir)
    (let ((tracks (probe:media-info-tracks
                   (probe:media-info (write-test-mp4 dir "e.mp4" :seconds 4 :edits '(3000 960))))))
      (is (equal '(3960 3960) (mapcar #'probe:media-track-range tracks)))
      (is (equal '(1000 1000) (mapcar #'probe:media-track-edit-rate tracks))))))

(test video-width-follows-the-pixel-aspect-ratio
  ;; Round 1: Camtasia showed a .mov coded 852 wide as 853 (its pasp stretches it slightly).
  (with-temp-dir (dir)
    (let ((info (probe:media-info (write-test-mp4 dir "v.mov" :width 852 :height 480
                                                              :aspect '(640 . 639) :sound nil))))
      (is (= 853 (probe:media-size info)))
      (is (not (probe:media-has info :audio))))))

;;; The IR

(defun narrated (scenes &key (segments "{\"id\":\"N1\",\"text\":\"one two three four\"}")
                             (voice "{\"id\":\"voice-x\"}") music)
  "A cvir document with a narration block and SCENES (already-JSON strings)."
  (format nil (concatenate 'string
                           "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{},"
                           "\"assets\":{\"a\":\"a.png\"},"
                           "\"narration\":{\"voice\":~A,\"segments\":[~A]},"
                           "~@[\"music\":[~A],~]"
                           "\"scenes\":[~{~A~^,~}]}")
          voice segments music scenes))

(test narration-parses
  (let* ((video (ir:parse-cvir (narrated (list "{\"narration\":\"N1\",\"lead_in\":0.5,\"pad\":1,\"shots\":[{\"asset\":\"a\"}]}"))))
         (scene (first (ir:video-scenes video)))
         (segment (first (ir:narration-segments (ir:video-narration video)))))
    (is (equal '("N1") (ir:scene-narration scene)))
    (is (= 0.5 (ir:scene-lead-in scene)))
    (is (= 1 (ir:scene-pad scene)))
    (is (eq :auto (ir:shot-duration (first (ir:scene-shots scene)))) "a missing duration is automatic")
    (is (string= "one two three four" (ir:segment-text segment)))
    (is (eq :audiate (ir:voice-engine (ir:narration-voice (ir:video-narration video)))))))

(test narration-errors-name-their-path
  (flet ((fails-at (path doc) (signals-at (lambda () (ir:parse-cvir doc)) 'ir:cvir-error path)))
    (is (fails-at "scenes[0].narration" (narrated (list "{\"narration\":\"N9\",\"duration\":1}")))
        "an unknown segment")
    (is (fails-at "narration.segments[0]" (narrated (list "{\"duration\":1}")))
        "a segment no scene speaks")
    (is (fails-at "scenes[1].narration" (narrated (list "{\"narration\":\"N1\"}" "{\"narration\":\"N1\"}")))
        "a segment spoken twice")
    (is (fails-at "narration.segments[0]" (narrated (list "{\"narration\":\"N1\"}") :voice "{}"))
        "Audiate needs a voice id")
    (is (fails-at "narration.segments[0]"
                  (narrated (list "{\"narration\":\"N1\"}")
                            :segments "{\"id\":\"N1\",\"text\":\"hi\",\"audio\":\"n.wav\"}"))
        "text and audio both")
    (is (fails-at "narration.segments[1].id"
                  (narrated (list "{\"narration\":[\"N1\"]}")
                            :segments "{\"id\":\"N1\",\"text\":\"a\"},{\"id\":\"N1\",\"text\":\"b\"}"))
        "a duplicate id")
    (is (fails-at "scenes[0].shots[0].duration" (cvir "{\"gap\":1,\"shots\":[{\"asset\":\"a\"}]}"))
        "an automatic shot in a scene with nothing to set its length")))

;;; Building

(defun build-json (dir cvir-json &rest options)
  "Write CVIR-JSON to DIR, build it into DIR/out/ and return the parsed project and its bundle."
  (let* ((project (apply #'build:build-project
                         (write-text (merge-pathnames "v.cvir.json" dir) cvir-json)
                         (merge-pathnames "out/" dir) :force t options)))
    (values (read-json project) (uiop:pathname-directory-pathname project))))

(defun tracks (project) (jpath project "timeline" "sceneTrack" "scenes" 0 "csml" "tracks"))

(defun doc (scenes-json &key narration music)
  (format nil "{\"cvir\":\"0.1\",\"title\":\"V\",\"canvas\":{\"fps\":30},~@[\"narration\":~A,~]~@[\"music\":~A,~]\"scenes\":[~A]}"
          narration music scenes-json))

(test a-video-with-its-sound-is-a-unified-media
  (with-temp-dir (dir)
    (write-test-mp4 dir "v.mp4" :seconds 4 :width 960 :height 540 :fps 25)
    (let* ((p (build-json dir (doc "{\"shots\":[{\"asset\":\"v.mp4\",\"in\":1,\"duration\":2,\"audio\":\"keep\",\"gain_db\":-6}]}")))
           (clip (jpath (tracks p) 0 "medias" 0))
           (source (jpath p "sourceBin" 0)))
      (is (equal '("id" "_type" "video" "audio" "start" "duration" "mediaStart" "mediaDuration"
                   "scalar" "metadata")
                 (keys-in-order clip))
          "the wrapper's keys, in Camtasia's order")
      (is (string= "UnifiedMedia" (gethash "_type" clip)))
      (is (equal '(3 4 5) (list (gethash "id" clip) (jpath clip "video" "id") (jpath clip "audio" "id")))
          "wrapper, video, audio: ids after sourceBin 1 and the timeline 2")
      (is (equal '(0 1) (list (jpath clip "video" "trackNumber") (jpath clip "audio" "trackNumber"))))
      (is (= (* 30 23520000) (gethash "mediaStart" clip)) "1 s in")
      (is (= (* 30 23520000) (jpath clip "audio" "mediaStart")) "the children repeat the wrapper's times")
      (is (= (* 60 23520000) (jpath clip "video" "duration")))
      (is (null (nth-value 1 (gethash "metadata" (gethash "video" clip)))) "children have no metadata")
      (is (< 0.49 (jpath clip "audio" "attributes" "gain") 0.51) "-6 dB")
      (is (string= "0,1" (jpath clip "audio" "channelNumber")))
      (is (= 2 (jpath clip "video" "parameters" "scale0")) "960x540 filling 1920x1080")
      (is (equalp #(0 0 960 540) (gethash "rect" source)))
      (is (equal '(0 2) (map 'list (lambda (tr) (gethash "type" tr)) (gethash "sourceTracks" source))))
      (is (equalp #(0 100000) (jpath source "sourceTracks" 0 "range")))
      (is (= 25000 (jpath source "sourceTracks" 0 "editRate")))
      (is (= 25 (jpath source "sourceTracks" 0 "sampleRate"))))))

(test a-muted-video-is-a-vmfile
  (with-temp-dir (dir)
    (write-test-mp4 dir "v.mp4" :seconds 3)
    (let ((clip (jpath (tracks (build-json dir (doc "{\"shots\":[{\"asset\":\"v.mp4\",\"duration\":{\"until\":\"media_end\"}}]}")))
                       0 "medias" 0)))
      (is (equal '("id" "_type" "src" "trackNumber" "attributes" "parameters" "effects" "start"
                   "duration" "mediaStart" "mediaDuration" "scalar" "metadata" "animationTracks")
                 (keys-in-order clip))
          "no trimStartSum, unlike a still (round-1 T2 re-save)")
      (is (string= "VMFile" (gethash "_type" clip)))
      (is (= (* 90 23520000) (gethash "duration" clip)) "until media_end: all 3 s"))))

(test a-video-shot-cannot-outrun-its-video
  (with-temp-dir (dir)
    (write-test-mp4 dir "v.mp4" :seconds 3)
    (write-test-mp4 dir "silent.mp4" :seconds 3 :sound nil)
    (write-test-png dir "a.png" 8 8)
    (flet ((fails-at (path scene)
             (signals-at (lambda () (build-json dir (doc scene))) 'ir:cvir-error path)))
      (is (fails-at "scenes[0].shots[0].duration" "{\"shots\":[{\"asset\":\"v.mp4\",\"in\":2,\"duration\":2}]}"))
      (is (fails-at "scenes[0].shots[0].in" "{\"shots\":[{\"asset\":\"v.mp4\",\"in\":3,\"duration\":1}]}"))
      (is (fails-at "scenes[0].shots[0].audio" "{\"shots\":[{\"asset\":\"silent.mp4\",\"duration\":1,\"audio\":\"keep\"}]}"))
      (is (fails-at "scenes[0].shots[0].in" "{\"shots\":[{\"asset\":\"a.png\",\"in\":1,\"duration\":1}]}")
          "a still has no in point")
      (is (fails-at "scenes[0].shots[0].duration"
                    "{\"duration\":5,\"shots\":[{\"asset\":\"silent.mp4\"}]}")
          "an automatic length longer than the video"))))

(test narration-is-spoken-cached-and-placed-on-track-0
  (with-temp-dir (dir)
    (write-test-png dir "a.png" 8 8)
    (with-fake-narration (dir)
      (let* ((calls 0)
             (narrate:*synthesizer* (let ((fake narrate:*synthesizer*))
                                      (lambda (&rest args) (incf calls) (apply fake args))))
             (cvir (doc "{\"narration\":\"N1\",\"lead_in\":1,\"pad\":1,\"shots\":[{\"asset\":\"a.png\"},{\"asset\":\"a.png\",\"weight\":3}]}"
                        :narration "{\"voice\":{\"id\":\"voice-x\"},\"segments\":[{\"id\":\"N1\",\"text\":\"one two three four\"}]}")))
        (multiple-value-bind (p bundle) (build-json dir cvir)
          (let ((voice (jpath (tracks p) 0 "medias" 0))
                (shots (jpath (tracks p) 1 "medias"))
                (source (find "N1.wav" (gethash "sourceBin" p) :key (lambda (s) (gethash "src" s))
                                                               :test #'string=)))
            (is (string= "AMFile" (gethash "_type" voice)))
            (is (equal '("id" "_type" "src" "trackNumber" "attributes" "channelNumber" "effects"
                         "start" "duration" "mediaStart" "mediaDuration" "scalar" "metadata"
                         "animationTracks")
                       (keys-in-order voice)))
            (is (= (* 30 23520000) (gethash "start" voice)) "after the 1 s lead-in")
            (is (= (* 60 23520000) (gethash "duration" voice)) "four words at half a second")
            (is (eq nil (jpath voice "attributes" "loudnessNormalization")) "Audiate levels it")
            (is (eq nil (gethash "loudnessNormalization" source)))
            (is (string= "N1" (jpath voice "attributes" "ident")))
            (is (probe-file (merge-pathnames "N1.wav" bundle)) "the speech is in the bundle")
            (is (equal (list (* 30 23520000) (* 90 23520000))
                       (map 'list (lambda (m) (gethash "duration" m)) shots))
                "4 s of scene (1 + 2 + 1) split 1:3 between the automatic shots")))
          (build-json dir cvir)
          (is (= 1 calls) "the second build is spoken from the cache")))))

(test narration-can-be-a-recording
  (with-temp-dir (dir)
    (write-test-wav dir "take1.wav" 5/2)
    (let* ((p (build-json dir (doc "{\"narration\":\"N1\",\"duration\":3}"
                                   :narration "{\"voice\":{\"engine\":\"file\"},\"segments\":[{\"id\":\"N1\",\"audio\":\"take1.wav\",\"gain\":0.8}]}")))
           (voice (jpath (tracks p) 0 "medias" 0)))
      (is (string= "take1" (jpath voice "attributes" "ident")))
      (is (= (* 75 23520000) (gethash "duration" voice)))
      (is (= 0.8d0 (jpath voice "attributes" "gain")))
      (is (equalp #(0 0 0 0) (jpath p "sourceBin" 0 "rect")) "sound has no picture"))))

(test music-fades-with-volume-points-on-the-top-track
  (with-temp-dir (dir)
    (write-test-png dir "a.png" 8 8)
    (write-test-wav dir "bed.wav" 20)
    (let* ((p (build-json dir (doc "{\"shots\":[{\"asset\":\"a.png\",\"duration\":10}]}"
                                   :music "[{\"asset\":\"bed.wav\",\"gain_db\":-14,\"fade_in\":2,\"fade_out\":3}]")))
           (bed (jpath (tracks p) 1 "medias" 0))
           (points (jpath bed "parameters" "volume" "keyframes"))
           (f 23520000))
      (is (= 2 (length (tracks p))) "shots on 0, music on 1")
      (is (equal '("id" "_type" "src" "trackNumber" "attributes" "channelNumber" "parameters"
                   "effects" "start" "duration" "mediaStart" "mediaDuration" "scalar" "metadata"
                   "animationTracks")
                 (keys-in-order bed))
          "parameters after channelNumber, as in Bob's FF project")
      (is (= (* 300 f) (gethash "duration" bed)) "until the video ends at 10 s")
      (is (< 0.19 (jpath bed "attributes" "gain") 0.21) "-14 dB")
      (is (equal (list (- f) 0 (* 60 f) (* 210 f) (* 300 f) (+ (* 300 f) f))
                 (map 'list (lambda (k) (gethash "time" k)) points)))
      (is (equal '(1d0 0d0 1d0 1d0 0d0 1d0) (map 'list (lambda (k) (gethash "value" k)) points))))))

(test music-beds-may-not-overlap
  (with-temp-dir (dir)
    (write-test-png dir "a.png" 8 8)
    (write-test-wav dir "bed.wav" 20)
    (is (signals-at (lambda ()
                      (build-json dir (doc "{\"shots\":[{\"asset\":\"a.png\",\"duration\":10}]}"
                                           :music "[{\"asset\":\"bed.wav\"},{\"asset\":\"bed.wav\",\"start\":4}]")))
                    'ir:cvir-error "music[1]"))))

(test media-sources-get-the-2027-keys-too
  (with-temp-dir (dir)
    (write-test-mp4 dir "v.mp4" :seconds 2)
    (let ((track (jpath (build-json dir (doc "{\"shots\":[{\"asset\":\"v.mp4\",\"duration\":1}]}")
                                    :target :camtasia-2027)
                        "sourceBin" 0 "sourceTracks" 1)))
      (is (= 0 (gethash "tag" track)))
      (is (hash-table-p (gethash "parameters" track))))))

(test written-the-way-camtasia-re-saved-round-5
  ;; Round 5 (2026-11-21): what Camtasia changed when Bob re-saved it, now written by us.
  (with-temp-dir (dir)
    (write-test-mp4 dir "v.mp4" :seconds 4 :width 960 :height 540 :fps 25)
    (write-test-png dir "a.png" 8 8)
    (write-test-wav dir "take1.wav" 2)
    (flet ((build (target)
             (build-json dir (doc "{\"transition\":\"fade\",\"narration\":\"N1\",\"shots\":[{\"asset\":\"v.mp4\",\"duration\":2,\"audio\":\"keep\",\"gain_db\":-12},{\"asset\":\"a.png\",\"duration\":2}]}"
                                  :narration "{\"voice\":{\"engine\":\"file\"},\"segments\":[{\"id\":\"N1\",\"audio\":\"take1.wav\"}]}")
                         :target target)))
      (let* ((p (build :camtasia-2025))
             (unified (jpath (tracks p) 1 "medias" 0))
             (fade (jpath (tracks p) 1 "transitions" 0)))
        (is (= 0.251188635826111d0 (jpath unified "audio" "attributes" "gain"))
            "-12 dB in single precision, printed to 15 digits")
        (is (string= "FadeThroughBlack" (gethash "name" fade)))
        (is (equal '("Color-blue" "Color-green" "Color-red" "bypass" "reverse" "trivial"
                     "useAudioPreRoll" "useVisualPreRoll")
                   (keys-in-order (gethash "attributes" fade))))
        (is (null (nth-value 1 (gethash "parameters" (jpath (tracks p) 0 "medias" 0))))
            "2025 narration has no parameters")
        (is (null (nth-value 1 (gethash "effects" unified)))))
      (let* ((p (build :camtasia-2027))
             (narration (jpath (tracks p) 0 "medias" 0))
             (unified (jpath (tracks p) 1 "medias" 0)))
        (is (equal '("id" "_type" "src" "trackNumber" "attributes" "channelNumber" "parameters"
                     "effects" "start" "duration" "mediaStart" "mediaDuration" "scalar" "metadata"
                     "animationTracks")
                   (keys-in-order narration)))
        (is (equal '("id" "_type" "video" "audio" "effects" "start" "duration" "mediaStart"
                     "mediaDuration" "scalar" "metadata")
                   (keys-in-order unified)))
        (is (equal '("id" "_type" "src" "trackNumber" "attributes" "channelNumber" "parameters"
                     "effects" "start" "duration" "mediaStart" "mediaDuration" "scalar"
                     "animationTracks")
                   (keys-in-order (gethash "audio" unified))))))))
