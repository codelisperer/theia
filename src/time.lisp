;;;; time.lisp --- seconds to Camtasia ticks.
;;;;
;;;; Every time in a .tscproj (clip start/duration, keyframes, transitions) is an integer count of
;;;; ticks at 705,600,000 per second. Camtasia projects default to allowSubFrameEditing false, so
;;;; every edit sits on a frame boundary: we round seconds to whole frames first, then scale. The
;;;; arithmetic is done in rationals so a float like 3.1 cannot drift a frame.

(cl:in-package #:camtasia-toolkit/time)

(defconstant +edit-rate+ 705600000
  "Camtasia timeline ticks per second (the project's editRate).")

(defun supported-fps-p (fps)
  "True when FPS is a frame rate cvir supports. 705,600,000 divides evenly by each of them."
  (and (member fps '(24 25 30 50 60)) t))

(defun ticks-per-frame (fps)
  "Ticks in one frame at FPS (23,520,000 at 30 fps)."
  (assert (supported-fps-p fps) (fps) "Unsupported frame rate ~S." fps)
  (/ +edit-rate+ fps))

(defun seconds->frames (seconds fps)
  "SECONDS rounded to the nearest whole frame at FPS."
  (round (* (rational seconds) fps)))

(defun frames->ticks (frames fps)
  "FRAMES at FPS as timeline ticks."
  (* frames (ticks-per-frame fps)))

(defun seconds->ticks (seconds fps)
  "SECONDS as frame-snapped timeline ticks at FPS."
  (frames->ticks (seconds->frames seconds fps) fps))
