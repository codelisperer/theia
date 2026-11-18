;;;; wav.lisp --- a tiny WAV writer for generated test and demo audio (16-bit PCM).

(cl:in-package #:theia/wav)

(defun u16le (n) (list (ldb (byte 8 0) n) (ldb (byte 8 8) n)))
(defun u32le (n) (append (u16le (ldb (byte 16 0) n)) (u16le (ldb (byte 16 16) n))))

(defun write-wav (pathname seconds &key (rate 48000) (channels 2) (sample (lambda (time) (declare (ignore time)) 0d0)))
  "Write SECONDS of 16-bit PCM audio at RATE Hz with CHANNELS channels to PATHNAME. SAMPLE maps a
time in seconds to a level from -1 to 1, the same on every channel. Returns PATHNAME."
  (let* ((frames (round (* seconds rate)))
         (block-align (* 2 channels))
         (data-size (* frames block-align))
         (octets (make-array (+ 44 data-size) :element-type '(unsigned-byte 8) :fill-pointer 0)))
    (flet ((emit (bytes) (dolist (b bytes) (vector-push b octets)))
           (ascii (s) (map 'list #'char-code s)))
      (emit (ascii "RIFF")) (emit (u32le (+ 36 data-size))) (emit (ascii "WAVE"))
      (emit (ascii "fmt ")) (emit (u32le 16))
      (emit (u16le 1)) (emit (u16le channels)) (emit (u32le rate))
      (emit (u32le (* rate block-align))) (emit (u16le block-align)) (emit (u16le 16))
      (emit (ascii "data")) (emit (u32le data-size))
      (dotimes (i frames)
        (let* ((level (max -1d0 (min 1d0 (float (funcall sample (/ i rate)) 1d0))))
               (value (ldb (byte 16 0) (round (* level 32767)))))
          (dotimes (c channels) (emit (u16le value))))))
    (with-open-file (out pathname :direction :output :if-exists :supersede
                                  :element-type '(unsigned-byte 8))
      (write-sequence octets out))
    pathname))

(defun chord (time)
  "A soft, slowly pulsing A major chord: something to hear under the demo, not music."
  (* 0.12d0 (+ 0.6d0 (* 0.4d0 (sin (* 2 pi 0.25d0 time))))
     (/ (+ (sin (* 2 pi 220 time)) (sin (* 2 pi 277.18d0 time)) (sin (* 2 pi 329.63d0 time))) 3)))
