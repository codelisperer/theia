;;;; golden-tests.lisp --- the whole demo project, pinned, for each Camtasia target.
;;;;
;;;; The other tests check what each part of the output means. These pin all of it, key order
;;;; included, so that an output change is always a decision: when one is intended, run
;;;; (theia/tests::update-golden), review the diff of tests/golden/, and commit it with the change.
;;;; The golden files are our own output, not files Camtasia wrote.

(cl:in-package #:theia/tests)

(def-suite golden-suite :in theia)
(in-suite golden-suite)

(defparameter *golden-targets*
  '((:camtasia-2025 . "demo.tscproj")
    (:camtasia-2027 . "demo-2027.tscproj"))
  "Each target and the golden file of the demo built for it.")

(defun golden-pathname (target)
  (asdf:system-relative-pathname
   "theia" (concatenate 'string "tests/golden/" (cdr (assoc target *golden-targets*)))))

(defun normalized (project)
  "PROJECT, parsed .tscproj JSON, with the values that depend on when it was built blanked:
sourceBin lastMod and timeAdded (the media files' times) and the metadata Date. Returned as
pretty-printed JSON text in the project's own key order."
  (loop :for source :across (gethash "sourceBin" project)
        :do (setf (gethash "lastMod" source) "")
            (setf (gethash "timeAdded" (gethash "metadata" source)) ""))
  (setf (gethash "Date" (gethash "metadata" project)) "")
  (jzon:stringify project :pretty t))

(defun demo-project-text (target)
  (with-temp-dir (dir)
    (normalized (read-json (build:write-demo dir :target target)))))

(defun update-golden ()
  "Rewrite every golden file from the current demo builds. Review the diff before committing it."
  (loop :for (target) :in *golden-targets*
        :collect (with-open-file (out (golden-pathname target) :direction :output
                                                               :if-exists :supersede
                                                               :external-format :utf-8)
                   (write-string (demo-project-text target) out)
                   (terpri out)
                   (golden-pathname target))))

(test demo-project-matches-the-golden-files
  (loop :for (target) :in *golden-targets*
        :do (is (string= (normalized (read-json (golden-pathname target)))
                         (demo-project-text target))
                "The ~A demo project changed. If that is intended, run (theia/tests::update-golden) and review the diff of ~A."
                target (golden-pathname target))))
