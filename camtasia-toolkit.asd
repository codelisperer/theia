;;;; camtasia-toolkit.asd --- system definition for camtasia-toolkit.

(defsystem "camtasia-toolkit"
  :description "Generate Camtasia 2025 projects (.tscproj) from cvir, a JSON description of a video."
  :author "Bob <eternal.recursion@proton.me>"
  :license ""
  :version "0.1.0"
  :depends-on ("cons/env"
               "clingon"
               "com.inuoe.jzon"
               "aion/path"
               "aion/fs"
               "aion/log"
               "coalton"          ; the typed core (src/core.lisp)
               "aion/boundary")   ; checks the lists the shell passes into the core
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "json")
                             (:file "time")
                             (:file "core")
                             (:file "ir")
                             (:file "probe")
                             (:file "png")
                             (:file "tscproj")
                             (:file "build")
                             (:file "camtasia-toolkit"))))
  :in-order-to ((test-op (test-op "camtasia-toolkit/tests"))))

(defsystem "camtasia-toolkit/tests"
  :description "Test suite for camtasia-toolkit."
  :depends-on ("camtasia-toolkit" "fiveam" "aion/fs")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "fixtures")
                             (:file "time-tests")
                             (:file "ir-tests")
                             (:file "probe-tests")
                             (:file "core-tests")
                             (:file "tscproj-tests")
                             (:file "titles-tests")
                             (:file "build-tests")
                             (:file "golden-tests"))))
  :perform (test-op (o c)
             (uiop:symbol-call :fiveam :run!
                               (uiop:find-symbol* :camtasia-toolkit :camtasia-toolkit/tests))))
