;;;; camtasia-toolkit.lisp --- camtasia-toolkit entry.

(cl:in-package #:camtasia-toolkit)

(defparameter +version+ "0.0.0"
  "camtasia-toolkit version.")

(defun version ()
  "Return the camtasia-toolkit version string."
  +version+)


(defun main ()
  "Executable entry point (dumped to ./bin/camtasia-toolkit by `cons bin`)."
  ;; FIRST, before anything reads the environment. A .env loaded lazily -- wherever the
  ;; first consumer happens to sit -- is a .env that was not loaded for whatever ran
  ;; before it, and that failure blames the library rather than this ordering.
  (env:load-project-env :camtasia-toolkit)
  (format t "camtasia-toolkit ~A~%" (version))
  (uiop:quit 0))
