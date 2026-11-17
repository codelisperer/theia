;;;; probe-tests.lisp --- image headers, and the PNG writer that feeds them.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite probe-suite :in camtasia-toolkit)
(in-suite probe-suite)

(test png-dimensions
  (with-temp-dir (dir)
    (let ((p (write-test-png dir "x.png" 37 19)))
      (multiple-value-bind (w h) (probe:image-dimensions p)
        (is (= 37 w))
        (is (= 19 h))))))

(test jpeg-dimensions-skip-leading-segments
  (with-temp-dir (dir)
    (let ((p (write-test-jpeg-header dir "x.jpg" 6048 4024)))
      (multiple-value-bind (w h) (probe:image-dimensions p)
        (is (= 6048 w))
        (is (= 4024 h))))))

(test format-comes-from-content-not-extension
  (with-temp-dir (dir)
    (let ((p (write-test-png dir "mislabelled.jpg" 5 6)))
      (is (equal '(5 6) (multiple-value-list (probe:image-dimensions p)))))))

(test non-images-are-refused
  (with-temp-dir (dir)
    (let ((p (merge-pathnames "x.png" dir)))
      (with-open-file (out p :direction :output) (write-string "hello" out))
      (signals probe:probe-error (probe:image-dimensions p)))))

(test image-file-p
  (is (probe:image-file-p #p"a.PNG"))
  (is (probe:image-file-p #p"a.jpeg"))
  (is (not (probe:image-file-p #p"a.mov"))))

(test png-checksums-match-known-values
  ;; Reference values: CRC-32 of "123456789" is CBF43926; Adler-32 of "Wikipedia" is 11E60398.
  (is (= #xCBF43926 (png:crc32 (map '(vector (unsigned-byte 8)) #'char-code "123456789"))))
  (is (= #x11E60398 (png:adler32 (map '(vector (unsigned-byte 8)) #'char-code "Wikipedia")))))

(test png-larger-than-one-deflate-block
  ;; 200x120 RGB is 72,120 raw bytes, so two stored blocks; the IDAT must still be well formed.
  (let* ((octets (png:png-octets 200 120 (solid 1 2 3)))
         (ihdr-end (+ 8 25)))
    (is (= #x49 (aref octets (+ ihdr-end 4))) "IDAT follows IHDR")
    (is (equalp #(73 69 78 68) (subseq octets (- (length octets) 8) (- (length octets) 4)))
        "IEND is last")))
