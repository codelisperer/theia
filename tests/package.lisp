;;;; package.lisp --- theia test package and root suite.

(cl:defpackage #:theia/tests
  (:use #:cl #:fiveam)
  (:local-nicknames (#:ir #:theia/ir)
                    (#:tm #:theia/time)
                    (#:probe #:theia/probe)
                    (#:png #:theia/png)
                    (#:wav #:theia/wav)
                    (#:narrate #:theia/narrate)
                    (#:tsc #:theia/tscproj)
                    (#:core #:theia/core)
                    (#:boundary #:aion/boundary)
                    (#:j #:theia/json)
                    (#:build #:theia/build)
                    (#:fs #:aion/fs)
                    (#:jzon #:com.inuoe.jzon))
  (:export #:theia))

(cl:in-package #:theia/tests)

(def-suite theia :description "All theia tests.")
