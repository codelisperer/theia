;;;; time-tests.lisp --- ticks and frame snapping.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite time-suite :in camtasia-toolkit)
(in-suite time-suite)

(test one-second-is-the-edit-rate
  (is (= 705600000 (tm:seconds->ticks 1 30)))
  (is (= 705600000 (tm:seconds->ticks 1 24))))

(test one-frame-at-30-fps
  (is (= 23520000 (tm:ticks-per-frame 30)))
  (is (= 23520000 (tm:seconds->ticks 1/30 30))))

(test every-supported-rate-divides-the-edit-rate
  (dolist (fps '(24 25 30 50 60))
    (is (integerp (tm:ticks-per-frame fps)))))

(test floats-snap-to-the-nearest-frame
  ;; 3.1 s is 93 frames; the float's binary error must not round it to 92.
  (is (= 93 (tm:seconds->frames 3.1d0 30)))
  (is (= (* 93 23520000) (tm:seconds->ticks 3.1d0 30)))
  ;; A time read off a real project (4.167 s, a 3-decimal rounding of 125 frames) lands on the grid.
  (is (= (* 125 23520000) (tm:seconds->ticks 4.167d0 30))))

(test unsupported-rates-are-refused
  (is (not (tm:supported-fps-p 29.97)))
  (is (not (tm:supported-fps-p 15)))
  (signals error (tm:ticks-per-frame 15)))
