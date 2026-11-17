;;;; golden-tests.lisp --- the whole demo project, pinned.
;;;;
;;;; The other tests check what each part of the output means. This one pins all of it, key order
;;;; included, so that an output change is always a decision: when one is intended, run
;;;; (camtasia-toolkit/tests::update-golden), review the diff of tests/golden/demo.tscproj, and
;;;; commit it with the change. The golden file is our own output, not a file Camtasia wrote.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite golden-suite :in camtasia-toolkit)
(in-suite golden-suite)

(defun golden-pathname ()
  (asdf:system-relative-pathname "camtasia-toolkit" "tests/golden/demo.tscproj"))

(defun normalized (project)
  "PROJECT, parsed .tscproj JSON, with the values that depend on when it was built blanked:
sourceBin lastMod and timeAdded (the media files' times) and the metadata Date. Returned as
pretty-printed JSON text in the project's own key order."
  (loop :for source :across (gethash "sourceBin" project)
        :do (setf (gethash "lastMod" source) "")
            (setf (gethash "timeAdded" (gethash "metadata" source)) ""))
  (setf (gethash "Date" (gethash "metadata" project)) "")
  (jzon:stringify project :pretty t))

(defun demo-project-text ()
  (with-temp-dir (dir)
    (normalized (read-json (build:write-demo dir)))))

(defun update-golden ()
  "Rewrite tests/golden/demo.tscproj from the current demo build. Review the diff before
committing it."
  (with-open-file (out (golden-pathname) :direction :output :if-exists :supersede
                                         :external-format :utf-8)
    (write-string (demo-project-text) out)
    (terpri out))
  (golden-pathname))

(test demo-project-matches-the-golden-file
  (let ((expected (normalized (read-json (golden-pathname))))
        (actual (demo-project-text)))
    (is (string= expected actual)
        "The demo project changed. If that is intended, run (camtasia-toolkit/tests::update-golden) and review the diff of ~A."
        (golden-pathname))))
