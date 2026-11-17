;;;; camtasia-toolkit.asd --- system definition for camtasia-toolkit.

(defsystem "camtasia-toolkit"
  :description ""
  :author "Bob <eternal.recursion@proton.me>"
  :license ""
  :version "0.0.0"
  :depends-on ("cons/env"
               "clingon")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "camtasia-toolkit"))))
  :in-order-to ((test-op (test-op "camtasia-toolkit/tests"))))

(defsystem "camtasia-toolkit/tests"
  :description "Test suite for camtasia-toolkit."
  :depends-on ("camtasia-toolkit" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ())))
