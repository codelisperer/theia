;;;; theia.asd --- system definition for theia.

(defsystem "theia"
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
               "aion/boundary"    ; checks the lists the shell passes into the core
               "sb-md5")          ; narration cache keys (an SBCL contrib)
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
                             (:file "wav")
                             (:file "narrate")
                             (:file "tscproj")
                             (:file "build")
                             (:file "theia"))))
  :in-order-to ((test-op (test-op "theia/tests"))))

(defsystem "theia/tests"
  :description "Test suite for theia."
  :depends-on ("theia" "fiveam" "aion/fs")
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
                             (:file "shapes-tests")
                             (:file "build-tests")
                             (:file "av-tests")
                             (:file "anchors-tests")
                             (:file "golden-tests"))))
  :perform (test-op (o c)
             (uiop:symbol-call :fiveam :run!
                               (uiop:find-symbol* :theia :theia/tests))))
