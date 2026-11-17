;;;; core-tests.lisp --- the typed Coalton core, called the way the shell calls it.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite core-suite :in camtasia-toolkit)
(in-suite core-suite)

(defun hd-canvas () (core:make-canvas 1920 1080 30))

(defun still (source-id frames &key (kind "fill") (scale 1d0) (x 0d0) (y 0d0) (w 960) (h 540))
  (core:make-shot source-id w h frames (core:framing-from kind scale) x y))

(defun placed (scenes &optional (first-id 10))
  (core:layout (hd-canvas) scenes first-id))

(test ticks-per-frame-matches-the-time-module
  (dolist (fps '(24 25 30 50 60))
    (is (= (tm:ticks-per-frame fps) (core:ticks-per-frame fps)))))

(test shots-are-placed-back-to-back
  (let ((clips (placed (list (core:make-scene (list (still 1 90) (still 2 45)) 0 0)))))
    (is (equal '(10 11) (mapcar #'core:clip-id clips)))
    (is (equal '(1 2) (mapcar #'core:clip-source-id clips)))
    (is (equal (list 0 (* 90 23520000)) (mapcar #'core:clip-start clips)))
    (is (equal (list (* 90 23520000) (* 45 23520000)) (mapcar #'core:clip-duration clips)))))

(test a-scene-lasts-its-minimum-and-then-its-gap
  ;; Scene 1: 30 frames of shots, minimum 75, gap 15, so scene 2 starts at frame 90.
  ;; Scene 2: 60 frames of shots, minimum 30 (shorter, so ignored), so scene 3 starts at 150.
  (let ((clips (placed (list (core:make-scene (list (still 1 30)) 75 15)
                             (core:make-scene (list (still 1 60)) 30 0)
                             (core:make-scene (list (still 1 30)) 0 0)))))
    (is (equal (mapcar (lambda (f) (* f 23520000)) '(0 90 150)) (mapcar #'core:clip-start clips)))
    (is (equal '(10 11 12) (mapcar #'core:clip-id clips)))))

(test an-empty-scene-takes-time-but-no-id
  (let ((clips (placed (list (core:make-scene '() 60 0)
                             (core:make-scene (list (still 1 30)) 0 0)))))
    (is (= 1 (length clips)))
    (is (= 10 (core:clip-id (first clips))))
    (is (= (* 60 23520000) (core:clip-start (first clips))))))

(test no-scenes-no-clips
  (is (null (placed '()))))

(test placed-clips-carry-scale-and-offset
  (let ((clip (first (placed (list (core:make-scene
                                    (list (still 1 30 :kind "fit" :w 1600 :h 1200 :x -500d0 :y 200d0))
                                    0 0))))))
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
