;;;; core-tests.lisp --- the typed Coalton core, called the way the shell calls it.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite core-suite :in camtasia-toolkit)
(in-suite core-suite)

(defconstant +f+ 23520000 "Ticks in one frame at 30 fps.")

(defun hd-canvas () (core:make-canvas 1920 1080 30))

(defun cut () (core:make-transition "" 0))

(defun still (source-id frames &key (kind "fill") (scale 1d0) (x 0d0) (y 0d0) (w 960) (h 540)
                                    (in (cut)) (out (cut)))
  (core:make-shot source-id w h frames (core:framing-from kind scale) x y in out))

(defun scene* (shots &key (min 0) (gap 0) (between (cut)) overlays)
  (core:make-scene shots min gap between overlays))

(defun text-at (tag start &key (frames 0) (until-end (zerop frames)) (fade-in 0) (fade-out 0))
  (core:make-overlay tag start frames until-end fade-in fade-out))

(defun planned (scenes &optional (first-id 10))
  (core:plan (hd-canvas) scenes first-id))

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
