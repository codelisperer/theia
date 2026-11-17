;;;; packages.lisp --- camtasia-toolkit package definitions.
;;;;
;;;; Package-per-module; :local-nicknames over long prefixes.

(cl:defpackage #:camtasia-toolkit
  (:use #:cl)
  (:local-nicknames (#:env #:cons/env))
  (:documentation "camtasia-toolkit.")
  (:export #:version #:main))
