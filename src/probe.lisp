;;;; probe.lisp --- image dimensions from file headers.
;;;;
;;;; Camtasia records each source's pixel size (sourceBin rect/trackRect) and scales clips relative
;;;; to it, so the compiler needs width and height before it can fit or fill. PNG keeps them at a
;;;; fixed offset in IHDR; JPEG keeps them in the first start-of-frame (SOFn) segment.
;;;;
;;;; Known gap: EXIF orientation is not applied. A phone photo stored landscape with an
;;;; "rotate 90" tag reports its stored size here. Whether Camtasia honours the tag is an open
;;;; experiment, so this module reports what is stored.

(cl:in-package #:camtasia-toolkit/probe)

(define-condition probe-error (error)
  ((pathname :initarg :pathname :reader probe-error-pathname)
   (message :initarg :message :reader probe-error-message))
  (:report (lambda (c stream)
             (format stream "~A: ~A" (probe-error-pathname c) (probe-error-message c)))))

(defun probe-fail (pathname control &rest args)
  (error 'probe-error :pathname pathname :message (apply #'format nil control args)))

(defun image-file-p (pathname)
  "True when PATHNAME's extension is one the probe reads: png, jpg or jpeg."
  (let ((type (pathname-type pathname)))
    (and type (member type '("png" "jpg" "jpeg") :test #'string-equal) t)))

(defun read-u8 (in pathname)
  (let ((b (read-byte in nil nil)))
    (or b (probe-fail pathname "the file ends inside its header"))))

(defun read-u16be (in pathname)
  (logior (ash (read-u8 in pathname) 8) (read-u8 in pathname)))

(defun read-u32be (in pathname)
  (logior (ash (read-u16be in pathname) 16) (read-u16be in pathname)))

(defparameter +png-signature+ #(137 80 78 71 13 10 26 10))

(defun png-dimensions (in pathname)
  ;; signature (8), IHDR length (4), "IHDR" (4), width (4), height (4)
  (loop :for expected :across +png-signature+
        :unless (= (read-u8 in pathname) expected)
          :do (probe-fail pathname "not a PNG file"))
  (read-u32be in pathname)
  (let ((chunk (map 'string #'code-char (loop :repeat 4 :collect (read-u8 in pathname)))))
    (unless (string= chunk "IHDR") (probe-fail pathname "PNG without a leading IHDR chunk")))
  (values (read-u32be in pathname) (read-u32be in pathname)))

(defun sof-marker-p (marker)
  "SOF0-SOF15, except DHT (C4), JPG (C8) and DAC (CC), which share the range."
  (and (<= #xC0 marker #xCF) (not (member marker '(#xC4 #xC8 #xCC)))))

(defun jpeg-dimensions (in pathname)
  (unless (and (= (read-u8 in pathname) #xFF) (= (read-u8 in pathname) #xD8))
    (probe-fail pathname "not a JPEG file"))
  (loop
    ;; Each segment starts with one or more FF fill bytes, then the marker.
    (let ((byte (read-u8 in pathname)))
      (unless (= byte #xFF) (probe-fail pathname "corrupt JPEG segment marker"))
      (let ((marker (loop :for b := (read-u8 in pathname) :while (= b #xFF) :finally (return b))))
        (cond ((sof-marker-p marker)
               (read-u16be in pathname)       ; segment length
               (read-u8 in pathname)          ; sample precision
               (let ((height (read-u16be in pathname))
                     (width (read-u16be in pathname)))
                 (return (values width height))))
              ((or (= marker #xD9) (= marker #xDA))
               (probe-fail pathname "no frame header before the image data"))
              ((or (<= #xD0 marker #xD7) (= marker #x01))) ; standalone markers carry no length
              (t (let ((length (read-u16be in pathname)))
                   (when (< length 2) (probe-fail pathname "corrupt JPEG segment length"))
                   (file-position in (+ (file-position in) (- length 2))))))))))

(defun image-dimensions (pathname)
  "The pixel width and height of the PNG or JPEG at PATHNAME, as two values. The format is taken
from the file's first bytes, not its extension."
  (with-open-file (in pathname :element-type '(unsigned-byte 8))
    (let ((first (read-byte in nil nil)))
      (file-position in 0)
      (case first
        (137 (png-dimensions in pathname))
        (#xFF (jpeg-dimensions in pathname))
        (t (probe-fail pathname "not a PNG or JPEG file"))))))
