;;;; fixtures.lisp --- generated media and helpers. No real media lives in the repository.

(cl:in-package #:theia/tests)

(defmacro with-temp-dir ((var) &body body)
  "Run BODY with VAR bound to a fresh empty directory, deleted afterwards."
  `(let ((,var (fs:make-temporary-directory "theia-test")))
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

;;; Audio and video fixtures

(defun be (n size)
  "N as SIZE big-endian bytes."
  (loop :for i :from (1- size) :downto 0 :collect (ldb (byte 8 (* 8 i)) n)))

(defun mp4-box (type &rest parts)
  "An MP4 box of TYPE whose body is PARTS (byte lists) joined."
  (let ((body (apply #'append parts)))
    (append (be (+ 8 (length body)) 4) (map 'list #'char-code type) body)))

(defun zeros (n) (make-list n :initial-element 0))

(defun mp4-trak (handler timescale duration &key (width 0) (height 0) (coded-width width)
                                                 (aspect nil) (fps-delta 1) (channels 2)
                                                 (rate 48000) edits)
  "A trak box. EDITS, when given, is a list of edit-list segment lengths in the movie's
timescale."
  (mp4-box "trak"
           (mp4-box "tkhd" (zeros 76) (be (* width 65536) 4) (be (* height 65536) 4))
           (if edits
               (mp4-box "edts" (mp4-box "elst" (zeros 4) (be (length edits) 4)
                                        (loop :for e :in edits :append (append (be e 4) (zeros 4) (be 65536 4)))))
               '())
           (mp4-box "mdia"
                    (mp4-box "mdhd" (zeros 12) (be timescale 4) (be duration 4) (zeros 4))
                    (mp4-box "hdlr" (zeros 8) (map 'list #'char-code handler) (zeros 13))
                    (mp4-box "minf"
                             (mp4-box "stbl"
                                      (if (string= handler "vide")
                                          (mp4-box "stsd" (zeros 4) (be 1 4)
                                                   (apply #'mp4-box "avc1"
                                                          (zeros 24) (be coded-width 2) (be height 2)
                                                          (zeros 50)
                                                          (and aspect
                                                               (list (mp4-box "pasp" (be (car aspect) 4)
                                                                              (be (cdr aspect) 4))))))
                                          (mp4-box "stsd" (zeros 4) (be 1 4)
                                                   (mp4-box "mp4a" (zeros 16) (be channels 2) (be 16 2)
                                                            (zeros 4) (be (* rate 65536) 4))))
                                      (mp4-box "stts" (zeros 4) (be 1 4) (be 1 4) (be fps-delta 4)))))))

(defun write-test-mp4 (dir name &key (seconds 4) (width 640) (height 360) (fps 25) (sound t)
                                     aspect (coded-width width) edits)
  "An MP4 skeleton: the boxes the probe reads, no media data. SECONDS long at FPS; with SOUND
it has a stereo 48 kHz audio track too. ASPECT is a (h . v) pixel aspect ratio. With EDITS, the
movie's timescale is 1000 and each track has an edit list EDITS (a list of segment lengths in
milliseconds)."
  (let ((path (merge-pathnames name dir))
        (octets (append (mp4-box "ftyp" (map 'list #'char-code "isom") (zeros 4))
                        (mp4-box "moov"
                                 (mp4-box "mvhd" (zeros 12) (be 1000 4) (be (* seconds 1000) 4) (zeros 80))
                                 (mp4-trak "vide" (* fps 1000) (* seconds fps 1000)
                                           :width width :height height :coded-width coded-width
                                           :aspect aspect :fps-delta 1000 :edits edits)
                                 (if sound (mp4-trak "soun" 48000 (* seconds 48000) :edits edits) '())))))
    (with-open-file (out path :direction :output :if-exists :supersede
                              :element-type '(unsigned-byte 8))
      (write-sequence (coerce octets '(vector (unsigned-byte 8))) out))
    path))

(defun write-test-wav (dir name seconds &key (rate 48000) (channels 2))
  (wav:write-wav (merge-pathnames name dir) seconds :rate rate :channels channels))

(defun fake-synthesizer (text voice wav words)
  "Stands in for Audiate: half a second per word, silent, with evenly spaced word timings."
  (declare (ignore voice))
  (let* ((list (uiop:split-string text :separator " "))
         (seconds (/ (length list) 2)))
    (wav:write-wav wav seconds :rate 48000)
    (with-open-file (out words :direction :output :if-exists :supersede :external-format :utf-8)
      (format out "{\"duration\":~F,\"text\":\"~A\",\"words\":[~{~A~^,~}]}"
              seconds text
              (loop :for w :in list :for i :from 0
                    :collect (format nil "{\"word\":\"~A\",\"start\":~F,\"end\":~F}"
                                     w (/ i 2) (/ (1+ i) 2)))))))

(defmacro with-fake-narration ((dir) &body body)
  "Run BODY with narration spoken by FAKE-SYNTHESIZER into a cache under DIR."
  `(let ((narrate:*synthesizer* #'fake-synthesizer)
         (narrate:*cache-directory* (merge-pathnames "tts-cache/" ,dir)))
     ,@body))
