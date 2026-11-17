;;;; fixtures.lisp --- generated media and helpers. No real media lives in the repository.

(cl:in-package #:camtasia-toolkit/tests)

(defmacro with-temp-dir ((var) &body body)
  "Run BODY with VAR bound to a fresh empty directory, deleted afterwards."
  `(let ((,var (fs:make-temporary-directory "ctk-test")))
     (unwind-protect (progn ,@body)
       (fs:delete-tree ,var :if-does-not-exist :ignore))))

(defun solid (r g b) (lambda (x y) (declare (ignore x y)) (values r g b)))

(defun write-test-png (dir name width height)
  (png:write-png (merge-pathnames name dir) width height (solid 200 100 50)))

(defun write-test-jpeg-header (dir name width height)
  "A JPEG skeleton: SOI, an APP0 segment to skip, and a baseline SOF0 with WIDTH x HEIGHT. Enough
for the probe, which reads headers only."
  (let ((path (merge-pathnames name dir)))
    (with-open-file (out path :direction :output :element-type '(unsigned-byte 8)
                              :if-exists :supersede)
      (write-sequence (vector #xFF #xD8                          ; SOI
                              #xFF #xE0 0 16 74 70 73 70 0 1 1 0 0 1 0 1 0 0 ; APP0 JFIF (16 bytes)
                              #xFF #xC0 0 17 8                   ; SOF0, length 17, precision 8
                              (ldb (byte 8 8) height) (ldb (byte 8 0) height)
                              (ldb (byte 8 8) width) (ldb (byte 8 0) width)
                              3 1 #x22 0 2 #x11 1 3 #x11 1
                              #xFF #xD9)                         ; EOI
                      out))
    path))

(defun cvir (&rest scenes-json)
  "A cvir document string with a 1920x1080@30 canvas and SCENES-JSON (already-JSON strings)."
  ;; One line on purpose: a ~<newline> directive breaks when git checks the file out with CRLF.
  (format nil (concatenate 'string
                           "{\"cvir\":\"0.1\",\"title\":\"T\","
                           "\"canvas\":{\"width\":1920,\"height\":1080,\"fps\":30},"
                           "\"assets\":{\"a\":\"a.png\",\"b\":{\"src\":\"b.png\"}},"
                           "\"scenes\":[~{~A~^,~}]}")
          scenes-json))

(defun signals-at (thunk type path)
  "Call THUNK; true when it signals a condition of TYPE whose JSON path is PATH."
  (handler-case (progn (funcall thunk) nil)
    (ir:cvir-error (e) (and (typep e type) (equal (ir:cvir-error-path e) path)))))

(defun read-json (pathname)
  (with-open-file (in pathname :external-format :utf-8) (jzon:parse in)))

(defun jpath (object &rest keys)
  "Follow KEYS (strings for object keys, integers for array indexes) through parsed JSON."
  (reduce (lambda (o k) (if (integerp k) (aref o k) (gethash k o))) keys :initial-value object))
