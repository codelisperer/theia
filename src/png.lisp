;;;; png.lisp --- a tiny, dependency-free PNG writer.
;;;;
;;;; Tests and the `demo` command generate their own images rather than shipping media in the
;;;; repository. Output is a valid 8-bit RGB PNG with zlib "stored" (uncompressed) deflate
;;;; blocks: large on disk, but readable by any decoder, Camtasia included.

(cl:in-package #:camtasia-toolkit/png)

(defvar *crc-table*
  (let ((table (make-array 256 :element-type '(unsigned-byte 32))))
    (dotimes (n 256 table)
      (let ((c n))
        (dotimes (k 8)
          (setf c (if (logbitp 0 c) (logxor #xEDB88320 (ash c -1)) (ash c -1))))
        (setf (aref table n) c)))))

(defun crc32 (octets &key (start 0) (end (length octets)) (crc 0))
  (let ((c (logxor crc #xFFFFFFFF)))
    (loop :for i :from start :below end
          :do (setf c (logxor (aref *crc-table* (logand (logxor c (aref octets i)) #xFF))
                              (ash c -8))))
    (logxor c #xFFFFFFFF)))

(defun adler32 (octets)
  (let ((a 1) (b 0))
    (loop :for byte :across octets
          :do (setf a (mod (+ a byte) 65521)
                    b (mod (+ b a) 65521)))
    (logior (ash b 16) a)))

(defun u32be (n)
  (vector (ldb (byte 8 24) n) (ldb (byte 8 16) n) (ldb (byte 8 8) n) (ldb (byte 8 0) n)))

(defun octets (&rest parts)
  "Concatenate vectors of octets into one (unsigned-byte 8) vector."
  (let ((out (make-array (reduce #'+ parts :key #'length) :element-type '(unsigned-byte 8)))
        (pos 0))
    (dolist (part parts out)
      (replace out part :start1 pos)
      (incf pos (length part)))))

(defun chunk (type data)
  (let ((body (octets (map 'vector #'char-code type) data)))
    (octets (u32be (length data)) body (u32be (crc32 body)))))

(defun zlib-stored (raw)
  "RAW wrapped as a zlib stream of uncompressed deflate blocks (at most 65,535 bytes each)."
  (let ((blocks '()))
    (loop :for start :from 0 :by 65535
          :for end := (min (length raw) (+ start 65535))
          :for final := (= end (length raw))
          :do (let ((len (- end start)))
                (push (octets (vector (if final 1 0)
                                      (ldb (byte 8 0) len) (ldb (byte 8 8) len)
                                      (ldb (byte 8 0) (logxor len #xFFFF))
                                      (ldb (byte 8 8) (logxor len #xFFFF)))
                              (subseq raw start end))
                      blocks))
          :until final)
    (apply #'octets (vector #x78 #x01) (append (nreverse blocks) (list (u32be (adler32 raw)))))))

(defun png-octets (width height pixel)
  "A WIDTH x HEIGHT RGB PNG as octets. PIXEL is called with X and Y and returns R, G, B (0-255)."
  (let* ((stride (1+ (* 3 width)))
         (raw (make-array (* stride height) :element-type '(unsigned-byte 8) :initial-element 0)))
    (dotimes (y height)
      (dotimes (x width)
        (multiple-value-bind (r g b) (funcall pixel x y)
          (let ((i (+ (* y stride) 1 (* 3 x))))
            (setf (aref raw i) r (aref raw (+ i 1)) g (aref raw (+ i 2)) b)))))
    (octets #(137 80 78 71 13 10 26 10)
            (chunk "IHDR" (octets (u32be width) (u32be height) #(8 2 0 0 0)))
            (chunk "IDAT" (zlib-stored raw))
            (chunk "IEND" #()))))

(defun write-png (pathname width height pixel)
  "Write a WIDTH x HEIGHT RGB PNG to PATHNAME (replacing it). See PNG-OCTETS for PIXEL."
  (with-open-file (out pathname :direction :output :element-type '(unsigned-byte 8)
                                :if-exists :supersede :if-does-not-exist :create)
    (write-sequence (png-octets width height pixel) out))
  pathname)

(defun framed-card (width height fill border &key (border-width 12))
  "A PIXEL function: a solid FILL colour with a BORDER-coloured frame, so fit, fill and
position are visible at a glance. FILL and BORDER are (r g b) lists."
  (lambda (x y)
    (values-list (if (or (< x border-width) (< y border-width)
                         (>= x (- width border-width)) (>= y (- height border-width)))
                     border
                     fill))))
