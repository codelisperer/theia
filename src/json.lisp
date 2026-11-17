;;;; json.lisp --- ordered JSON objects for jzon.
;;;;
;;;; jzon writes a hash table in its iteration order, which the standard does not fix. Camtasia's
;;;; own files have a stable key order, and keeping it makes generated projects diff cleanly
;;;; against real ones, so objects are built as JOBJ (an ordered list of pairs) and written by a
;;;; WRITE-VALUE method of their own.

(cl:in-package #:camtasia-toolkit/json)

(defstruct (jobj (:constructor %make-jobj (pairs)))
  "A JSON object whose keys are written in the order of PAIRS, a list of (KEY . VALUE)."
  (pairs '() :type list))

(defun obj (&rest keys-and-values)
  "An ordered JSON object from alternating string keys and values. A value of :OMIT drops its key,
which keeps optional keys inline at the place they belong."
  (%make-jobj (loop :for (key value) :on keys-and-values :by #'cddr
                    :unless (eq value :omit)
                      :collect (progn (check-type key string) (cons key value)))))

(defun arr (&rest values)
  "A JSON array of VALUES."
  (coerce values 'simple-vector))

(defun jget (object key)
  "The value of KEY in a JOBJ, and whether it was present."
  (let ((pair (assoc key (jobj-pairs object) :test #'string=)))
    (values (cdr pair) (and pair t))))

(defmethod jzon:write-value ((writer jzon:writer) (value jobj))
  (jzon:with-object writer
    (loop :for (key . v) :in (jobj-pairs value)
          :do (jzon:write-key writer key)
              (jzon:write-value writer v))))

(defun to-json-string (value)
  "VALUE as pretty-printed JSON text."
  (jzon:stringify value :pretty t))

(defun write-json-file (value pathname)
  "Write VALUE as pretty JSON (UTF-8, no BOM) to PATHNAME, replacing any existing file."
  (with-open-file (out pathname :direction :output :if-exists :supersede
                                :if-does-not-exist :create :external-format :utf-8)
    (jzon:stringify value :stream out :pretty t))
  pathname)
