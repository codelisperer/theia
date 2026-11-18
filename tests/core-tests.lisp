;;;; core-tests.lisp --- the typed Coalton core, called the way the shell calls it.

(cl:in-package #:theia/tests)

(def-suite core-suite :in theia)
(in-suite core-suite)

(defconstant +f+ 23520000 "Ticks in one frame at 30 fps.")

(defun hd-canvas () (core:make-canvas 1920 1080 30))

(defun cut () (core:make-transition "" 0))

(defun still (source-id frames &key (kind "fill") (scale 1d0) (x 0d0) (y 0d0) (w 960) (h 540)
                                    (in (cut)) (out (cut)) (tag 0) (weight nil) (media-start 0)
                                    (linked nil))
  "A resolved shot. FRAMES is its fixed length; with WEIGHT it is automatic instead."
  (core:make-shot tag source-id w h
                  (if weight (core:make-auto-length weight) (core:make-fixed-length frames))
                  (core:framing-from kind scale) x y in out media-start linked))

(defun scene* (shots &key (min 0) (gap 0) (between (cut)) overlays voices (lead 0) (pad 0))
  "A resolved scene. VOICES are (tag frames) lists."
  (core:make-scene shots min gap between overlays
                   (mapcar (lambda (v) (apply #'core:make-voice v)) voices)
                   lead pad))

(defun text-at (tag start &key (frames 0) (until-end (zerop frames)) (fade-in 0) (fade-out 0) (ids 1))
  (core:make-overlay tag start frames until-end fade-in fade-out ids))

(defun planned (scenes &optional (first-id 10) music)
  "SCENES planned from FIRST-ID. MUSIC is (tag start end in available) lists."
  (core:plan (hd-canvas) scenes (mapcar (lambda (m) (apply #'core:make-music m)) music) first-id))

(defun audio-of (plan)
  "PLAN's audio as (kind tag track id start-frame frames media-frame) lists."
  (mapcar (lambda (a) (list (core:audio-kind a) (core:audio-tag a) (core:audio-track a)
                            (core:audio-id a) (/ (core:audio-start a) +f+)
                            (/ (core:audio-duration a) +f+) (/ (core:audio-media-start a) +f+)))
          (core:plan-audio plan)))

(defun clips-of (plan)
  "PLAN's shots as (id track start-frame frames) lists."
  (mapcar (lambda (c) (list (core:clip-id c) (core:clip-track c)
                            (/ (core:clip-start c) +f+) (/ (core:clip-duration c) +f+)))
          (core:plan-clips plan)))

(defun transitions-of (plan)
  "PLAN's transitions as (track name frames left right) lists."
  (mapcar (lambda (tr) (list (core:transition-track tr) (core:transition-name tr)
                             (/ (core:transition-ticks tr) +f+)
                             (core:transition-left tr) (core:transition-right tr)))
          (core:plan-transitions plan)))

(defun overlays-of (plan)
  "PLAN's overlays as (tag track id start-frame frames) lists."
  (mapcar (lambda (o) (list (core:overlay-tag o) (core:overlay-track o) (core:overlay-id o)
                            (/ (core:overlay-start o) +f+) (/ (core:overlay-duration o) +f+)))
          (core:plan-overlays plan)))

(test ticks-per-frame-matches-the-time-module
  (dolist (fps '(24 25 30 50 60))
    (is (= (tm:ticks-per-frame fps) (core:ticks-per-frame fps)))))

(test shots-are-placed-back-to-back
  (let ((clips (core:plan-clips (planned (list (scene* (list (still 1 90) (still 2 45))))))))
    (is (equal '(10 11) (mapcar #'core:clip-id clips)))
    (is (equal '(1 2) (mapcar #'core:clip-source-id clips)))
    (is (equal (list 0 (* 90 +f+)) (mapcar #'core:clip-start clips)))
    (is (equal (list (* 90 +f+) (* 45 +f+)) (mapcar #'core:clip-duration clips)))))

(test a-scene-lasts-its-minimum-and-then-its-gap
  ;; Scene 1: 30 frames of shots, minimum 75, gap 15, so scene 2 starts at frame 90.
  ;; Scene 2: 60 frames of shots, minimum 30 (shorter, so ignored), so scene 3 starts at 150.
  (let ((clips (core:plan-clips (planned (list (scene* (list (still 1 30)) :min 75 :gap 15)
                                               (scene* (list (still 1 60)) :min 30)
                                               (scene* (list (still 1 30))))))))
    (is (equal (mapcar (lambda (f) (* f +f+)) '(0 90 150)) (mapcar #'core:clip-start clips)))
    (is (equal '(10 11 12) (mapcar #'core:clip-id clips)))))

(test an-empty-scene-takes-time-but-no-id
  (let ((clips (core:plan-clips (planned (list (scene* '() :min 60)
                                               (scene* (list (still 1 30))))))))
    (is (= 1 (length clips)))
    (is (= 10 (core:clip-id (first clips))))
    (is (= (* 60 +f+) (core:clip-start (first clips))))))

(test no-scenes-no-clips
  (let ((plan (planned '())))
    (is (null (core:plan-clips plan)))
    (is (= 1 (core:plan-track-count plan)) "track 0 always exists")))

(test placed-clips-carry-scale-and-offset
  (let ((clip (first (core:plan-clips
                      (planned (list (scene* (list (still 1 30 :kind "fit" :w 1600 :h 1200
                                                                :x -500d0 :y 200d0)))))))))
    (is (eql (float 9/10 1d0) (core:clip-scale clip)))
    (is (eql -500d0 (core:clip-x clip)))
    (is (eql 200d0 (core:clip-y clip)))))

(test every-framing-name-is-understood
  (flet ((scale (kind) (core:framing-scale (core:framing-from kind 0.25d0) 960 540 1920 1080)))
    (is (eql 2d0 (scale "fit")))
    (is (eql 2d0 (scale "fill")))
    (is (eql 1d0 (scale "native")))
    (is (eql 2d0 (scale "width")))
    (is (eql 2d0 (scale "height")))
    (is (eql 0.25d0 (scale "custom")))))

(test the-boundary-check-refuses-a-wrong-element
  ;; What the shell wraps around every list it hands the core (Ouranos coalton-patterns 5y).
  (signals boundary:boundary-type-error
    (boundary:check-elements (list (still 1 30) :not-a-shot) 'core:resolvedshot
                             :function 'core:make-scene :argument 'shots)))

;;; Transitions

(test one-sided-transitions-sit-on-their-clip
  ;; A fade in has only a right clip; a fade out only a left clip. In before out, clip by clip.
  (let ((plan (planned (list (scene* (list (still 1 60 :in (core:make-transition "Fade" 30))
                                           (still 1 60 :out (core:make-transition "Fade" 15))))))))
    (is (equal '((0 "Fade" 30 0 10) (0 "Fade" 15 11 0)) (transitions-of plan)))))

(test the-scene-transition-goes-across-each-cut
  (let ((plan (planned (list (scene* (list (still 1 60) (still 2 60) (still 3 60))
                                     :between (core:make-transition "Dissolve" 30))))))
    (is (equal '((0 "Dissolve" 30 10 11) (0 "Dissolve" 30 11 12)) (transitions-of plan)))))

(test a-shot-transition-replaces-the-scene-transition-at-its-edge
  ;; Shot 2 fades in, so the cut between shots 1 and 2 gets no cross transition; the cut
  ;; between 2 and 3 still does.
  (let ((plan (planned (list (scene* (list (still 1 60)
                                           (still 2 60 :in (core:make-transition "Fade" 15))
                                           (still 3 60))
                                     :between (core:make-transition "Dissolve" 30))))))
    (is (equal '((0 "Fade" 15 0 11) (0 "Dissolve" 30 11 12)) (transitions-of plan)))))

(test no-cross-transition-between-scenes
  (let ((plan (planned (list (scene* (list (still 1 60)) :between (core:make-transition "Dissolve" 30))
                             (scene* (list (still 2 60)) :between (core:make-transition "Dissolve" 30))))))
    (is (null (transitions-of plan)))))

;;; Overlays

(test an-overlay-starts-relative-to-its-scene
  ;; Scene 2 starts at frame 60 + 30 gap = 90; its overlay starts 15 frames in and lasts 30.
  (let ((plan (planned (list (scene* (list (still 1 60)) :gap 30)
                             (scene* (list (still 1 60)) :overlays (list (text-at 0 15 :frames 30)))))))
    (is (equal '((0 1 12 105 30)) (overlays-of plan)))))

(test an-overlay-can-last-until-its-scene-ends
  (let ((plan (planned (list (scene* (list (still 1 60) (still 1 30))
                                     :overlays (list (text-at 0 20)))))))
    (is (equal '((0 1 12 20 70)) (overlays-of plan)) "90-frame scene minus a 20-frame start")))

(test an-overlay-past-its-scene-end-has-no-length
  ;; The shell turns this into an error naming the overlay.
  (let ((plan (planned (list (scene* (list (still 1 60)) :overlays (list (text-at 0 60)))))))
    (is (<= (core:overlay-duration (first (core:plan-overlays plan))) 0))))

(test overlapping-overlays-get-their-own-tracks
  ;; Tags 0 and 1 overlap, so 1 goes up to track 2; tag 2 starts after 0 ends and reuses track 1.
  ;; Ids walk the tracks: the shot is 10, track 1 holds tags 0 and 2, track 2 holds tag 1.
  (let ((plan (planned (list (scene* (list (still 1 90))
                                     :overlays (list (text-at 0 0 :frames 30)
                                                     (text-at 1 10 :frames 40)
                                                     (text-at 2 30 :frames 30)))))))
    (is (equal '((0 1 11 0 30) (2 1 12 30 30) (1 2 13 10 40)) (overlays-of plan)))
    (is (= 3 (core:plan-track-count plan)))))

(test overlays-are-packed-in-time-order-not-document-order
  ;; Tag 0 is written first but starts later; tag 1 must still get track 1 first.
  (let ((plan (planned (list (scene* (list (still 1 90))
                                     :overlays (list (text-at 0 40 :frames 20)
                                                     (text-at 1 0 :frames 30)))))))
    (is (equal '((1 1 11 0 30) (0 1 12 40 20)) (overlays-of plan)))))

(test overlay-fades-go-on-the-overlay-track
  (let ((plan (planned (list (scene* (list (still 1 90))
                                     :overlays (list (text-at 0 0 :frames 60 :fade-in 15 :fade-out 10)))))))
    (is (equal '((1 "Fade" 15 0 11) (1 "Fade" 10 11 0)) (transitions-of plan)))))

;;; Anchors

(test anchors
  (flet ((x (anchor) (core:anchor-x anchor 1920 1080 400d0))
         (y (anchor) (core:anchor-y anchor 1080 100d0)))
    ;; Margin is 5% of 1080 = 54; half box widths 200 and 50.
    (is (eql 0d0 (x "center")))
    (is (eql 0d0 (y "center")))
    (is (eql 360d0 (y "upper-third")))
    (is (eql -360d0 (y "lower-third")))
    (is (eql 436d0 (y "top")))
    (is (eql -436d0 (y "bottom-right")))
    (is (eql -706d0 (x "left")))
    (is (eql 706d0 (x "top-right")))
    (is (eql 0d0 (x "top")))))

;;; Narration, automatic lengths, video and music (slice 4)

(test narration-goes-on-track-0-under-the-shots
  ;; Two segments of 40 and 20 frames after a 10-frame lead-in, then 5 frames of pad: the scene
  ;; lasts 75 frames, longer than its 30-frame shot. Ids walk track 0 (narration) first.
  (let ((plan (planned (list (scene* (list (still 1 30)) :voices '((0 40) (1 20)) :lead 10 :pad 5)
                             (scene* (list (still 2 30)))))))
    (is (equal '(("narration" 0 0 10 10 40 0) ("narration" 1 0 11 50 20 0)) (audio-of plan)))
    (is (equal '((12 1 0 30) (13 1 75 30)) (clips-of plan)) "shots on track 1; scene 2 at 75")
    (is (= 2 (core:plan-track-count plan)))))

(test without-narration-the-shots-stay-on-track-0
  (is (equal '((10 0 0 30)) (clips-of (planned (list (scene* (list (still 1 30)))))))))

(test automatic-shots-share-the-spare-time-by-weight
  ;; 100 frames of narration; a fixed 10-frame shot leaves 90 for weights 1 and 2: 30 and 60.
  (let ((plan (planned (list (scene* (list (still 1 0 :weight 1d0) (still 2 10) (still 3 0 :weight 2d0))
                                     :voices '((0 100)))))))
    (is (equal '((11 1 0 30) (12 1 30 10) (13 1 40 60)) (clips-of plan)))))

(test automatic-shares-always-add-up
  ;; 100 frames over three equal weights cannot divide evenly; the shares still fill the scene.
  (let ((frames (mapcar #'fourth (clips-of (planned (list (scene* (list (still 1 0 :weight 1d0)
                                                                        (still 2 0 :weight 1d0)
                                                                        (still 3 0 :weight 1d0))
                                                                  :min 100)))))))
    (is (= 100 (reduce #'+ frames)))
    (is (every (lambda (n) (<= 33 n 34)) frames))))

(test a-video-with-its-sound-takes-three-ids
  ;; A UnifiedMedia is a wrapper plus a video clip and an audio clip: ids 10, 11, 12. The next
  ;; shot is 13, and the transition across the cut joins 10 and 13.
  (let ((plan (planned (list (scene* (list (still 1 60 :linked t :media-start 15) (still 2 60))
                                     :between (core:make-transition "Dissolve" 10))))))
    (is (equal '(10 13) (mapcar #'core:clip-id (core:plan-clips plan))))
    (is (equal '(t nil) (mapcar #'core:clip-linked (core:plan-clips plan))))
    (is (= (* 15 +f+) (core:clip-media-start (first (core:plan-clips plan)))))
    (is (equal '((0 "Dissolve" 10 10 13)) (transitions-of plan)))))

(test music-sits-on-the-top-track-until-the-video-ends
  ;; 90 frames of video. Bed 0 runs from frame 0 to the end (-1) but has only 60 frames of media
  ;; after its 30-frame in point; bed 1 plays frames 60-80. Overlays take track 1, music track 2.
  (let ((plan (planned (list (scene* (list (still 1 90)) :overlays (list (text-at 0 0 :frames 30))))
                       10
                       '((1 60 80 0 500) (0 0 -1 30 60)))))
    (is (equal '(("music" 0 2 12 0 60 30) ("music" 1 2 13 60 20 0)) (audio-of plan))
        "sorted by start, numbered after the overlay")
    (is (= 3 (core:plan-track-count plan)))))
