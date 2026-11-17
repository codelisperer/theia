;;;; package.lisp --- camtasia-toolkit test package and root suite.

(cl:defpackage #:camtasia-toolkit/tests
  (:use #:cl #:fiveam)
  (:local-nicknames (#:ir #:camtasia-toolkit/ir)
                    (#:tm #:camtasia-toolkit/time)
                    (#:probe #:camtasia-toolkit/probe)
                    (#:png #:camtasia-toolkit/png)
                    (#:tsc #:camtasia-toolkit/tscproj)
                    (#:core #:camtasia-toolkit/core)
                    (#:boundary #:aion/boundary)
                    (#:j #:camtasia-toolkit/json)
                    (#:build #:camtasia-toolkit/build)
                    (#:fs #:aion/fs)
                    (#:jzon #:com.inuoe.jzon))
  (:export #:camtasia-toolkit))

(cl:in-package #:camtasia-toolkit/tests)

(def-suite camtasia-toolkit :description "All camtasia-toolkit tests.")
