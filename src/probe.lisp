;;;; probe.lisp --- image dimensions, and audio and video streams, from file headers.
;;;;
;;;; Camtasia records each source's pixel size (sourceBin rect/trackRect) and scales clips relative
;;;; to it, so the compiler needs width and height before it can fit or fill. PNG keeps them at a
;;;; fixed offset in IHDR; JPEG keeps them in the first start-of-frame (SOFn) segment.
;;;;
;;;; Known gap: EXIF orientation is not applied. A phone photo stored landscape with an
;;;; "rotate 90" tag reports its stored size here. Whether Camtasia honours the tag is an open
;;;; experiment, so this module reports what is stored.

(cl:in-package #:theia/probe)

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

;;; ---------------------------------------------------------------------------------------------
;;; Audio and video: WAV, and QuickTime/MP4 containers (.mov, .mp4, .m4a, .m4v)
;;;
;;; Camtasia stores one sourceTracks entry per stream: its kind (0 video, 2 audio), its length as
;;; RANGE units at EDIT-RATE, and a few format facts. For a WAV it uses the sample rate as the
;;; edit rate and the sample count as the range (round 1: [0, 228096] at 48000). For containers
;;; it uses milliseconds (round 1: a 9 s .mov came back as [0, 9000] at 1000, video and audio
;;; alike), and the display width, after the pixel aspect ratio (853, not the coded 852).

(defstruct media-track
  "One stream of a media file, as Camtasia describes it in sourceTracks."
  (kind :video :type (member :video :audio))
  (range 0 :type (integer 0))          ; length, in EDIT-RATE units
  (edit-rate 1000 :type (integer 1))
  (width 0 :type (integer 0))          ; display size; 0 for audio
  (height 0 :type (integer 0))
  (sample-rate 0)                      ; Hz for audio; frames per second (an integer or ratio) for video
  (bit-depth 0 :type (integer 0))
  (channels 0 :type (integer 0)))

(defstruct media-info
  "What the shell needs to know about an audio or video file: its streams, in file order."
  (tracks '() :type list))

(defun media-seconds (info &optional (kind nil))
  "How long INFO's media lasts, in seconds (a rational): its first track of KIND, or its first
track when KIND is NIL."
  (let ((track (if kind
                   (find kind (media-info-tracks info) :key #'media-track-kind)
                   (first (media-info-tracks info)))))
    (if track (/ (media-track-range track) (media-track-edit-rate track)) 0)))

(defun media-has (info kind)
  "True when INFO has a stream of KIND, :video or :audio."
  (and (find kind (media-info-tracks info) :key #'media-track-kind) t))

(defun media-size (info)
  "The display width and height of INFO's first video stream, as two values; 0 0 without one."
  (let ((video (find :video (media-info-tracks info) :key #'media-track-kind)))
    (if video
        (values (media-track-width video) (media-track-height video))
        (values 0 0))))

(defun audio-file-p (pathname)
  (let ((type (pathname-type pathname)))
    (and type (member type '("wav") :test #'string-equal) t)))

(defun video-file-p (pathname)
  (let ((type (pathname-type pathname)))
    (and type (member type '("mp4" "mov" "m4v" "m4a") :test #'string-equal) t)))

(defun media-file-p (pathname)
  "True when PATHNAME's extension is an audio or video format MEDIA-INFO reads."
  (or (audio-file-p pathname) (video-file-p pathname)))

(defun file-octets (pathname)
  (with-open-file (in pathname :element-type '(unsigned-byte 8))
    (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence octets in)
      octets)))

(defun u-be (octets offset size pathname)
  "The SIZE-byte big-endian unsigned integer at OFFSET in OCTETS."
  (when (> (+ offset size) (length octets)) (probe-fail pathname "the file ends inside a header"))
  (loop :with n := 0 :for i :from offset :below (+ offset size)
        :do (setf n (logior (ash n 8) (aref octets i)))
        :finally (return n)))

(defun u-le (octets offset size pathname)
  "The SIZE-byte little-endian unsigned integer at OFFSET in OCTETS."
  (when (> (+ offset size) (length octets)) (probe-fail pathname "the file ends inside a header"))
  (loop :with n := 0 :for i :from (+ offset size -1) :downto offset
        :do (setf n (logior (ash n 8) (aref octets i)))
        :finally (return n)))

(defun four-cc (octets offset)
  (map 'string #'code-char (subseq octets offset (+ offset 4))))

;;; WAV

(defun wav-info (octets pathname)
  (unless (and (>= (length octets) 12)
               (string= (four-cc octets 0) "RIFF") (string= (four-cc octets 8) "WAVE"))
    (probe-fail pathname "not a WAV file"))
  (let ((channels nil) (rate nil) (block-align nil) (bits nil) (data nil))
    (loop :with offset := 12
          :while (<= (+ offset 8) (length octets))
          :do (let ((id (four-cc octets offset))
                    (size (u-le octets (+ offset 4) 4 pathname))
                    (body (+ offset 8)))
                (cond ((string= id "fmt ")
                       (setf channels (u-le octets (+ body 2) 2 pathname)
                             rate (u-le octets (+ body 4) 4 pathname)
                             block-align (u-le octets (+ body 12) 2 pathname)
                             bits (u-le octets (+ body 14) 2 pathname)))
                      ((string= id "data")
                       ;; A data chunk that claims to run past the end (a streamed WAV) counts
                       ;; only what is there.
                       (setf data (min size (- (length octets) body)))))
                (setf offset (+ body size (mod size 2)))))
    (unless (and channels data (plusp rate) (plusp block-align))
      (probe-fail pathname "a WAV file without a format and a data chunk"))
    (make-media-info
     :tracks (list (make-media-track :kind :audio :range (floor data block-align) :edit-rate rate
                                     :sample-rate rate :bit-depth bits :channels channels)))))

;;; QuickTime / MP4

(defun boxes (octets start end pathname)
  "The boxes between START and END as (type body-start body-end) lists."
  (loop :with offset := start
        :while (<= (+ offset 8) end)
        :collect (let* ((size (u-be octets offset 4 pathname))
                        (type (four-cc octets (+ offset 4)))
                        (header 8))
                   (cond ((= size 1) (setf size (u-be octets (+ offset 8) 8 pathname) header 16))
                         ((= size 0) (setf size (- end offset))))
                   (when (< size header) (probe-fail pathname "corrupt box ~S" type))
                   (prog1 (list type (+ offset header) (min end (+ offset size)))
                     (setf offset (+ offset size))))))

(defun box (octets parent type pathname)
  "The first child box of TYPE inside PARENT, a (type start end) list, or NIL."
  (find type (boxes octets (second parent) (third parent) pathname) :key #'first :test #'string=))

(defun box-path (octets parent types pathname)
  (loop :for type :in types
        :for here := (box octets parent type pathname) :then (box octets here type pathname)
        :unless here :do (return nil)
        :finally (return here)))

(defun frame-rate (timescale delta)
  "Frames per second from a track's TIMESCALE and its first sample's DELTA: an integer when
whole, otherwise the exact ratio."
  (if (plusp delta) (/ timescale delta) 0))

(defun display-width (octets stsd coded-width pathname)
  "CODED-WIDTH stretched by the pixel aspect ratio in the first video sample entry of STSD (its
pasp box), as Camtasia shows it: 852 coded pixels at 1.0016 aspect are 853. The entry's own
fields take 78 bytes after its 8-byte header; its child boxes follow."
  (let* ((entry (+ (second stsd) 8))
         (entry-end (min (third stsd) (+ entry (u-be octets entry 4 pathname))))
         (pasp (and (< (+ entry 86) entry-end)
                    (find "pasp" (boxes octets (+ entry 86) entry-end pathname)
                          :key #'first :test #'string=))))
    (if pasp
        (let ((h (u-be octets (second pasp) 4 pathname))
              (v (u-be octets (+ (second pasp) 4) 4 pathname)))
          (if (and (plusp h) (plusp v)) (round (* coded-width h) v) coded-width))
        coded-width)))

(defun header-timescale (octets header pathname)
  "The timescale in an mvhd or mdhd box HEADER, whose version 1 has 64-bit times before it."
  (u-be octets (+ (second header) (if (= 1 (aref octets (second header))) 20 12)) 4 pathname))

(defun edit-list-length (octets trak pathname)
  "The length of TRAK's edit list (edts/elst), the sum of its segments in the movie's
timescale, or NIL when it has none."
  (let ((elst (box-path octets trak '("edts" "elst") pathname)))
    (when elst
      (let* ((start (second elst))
             (v1 (= 1 (aref octets start)))
             (count (u-be octets (+ start 4) 4 pathname)))
        (loop :for i :below count
              :sum (u-be octets (+ start 8 (* i (if v1 20 12))) (if v1 8 4) pathname))))))

(defun trak-info (octets trak movie-timescale pathname)
  "One MEDIA-TRACK for the trak box TRAK, or NIL for a stream that is neither video nor sound.
Its length is what Camtasia records (checked on 35 videos in Bob's projects): with an edit
list, the edit list's length at the MOVIE-TIMESCALE; without one, the track's own duration at
its own timescale."
  (let* ((mdhd (box-path octets trak '("mdia" "mdhd") pathname))
         (hdlr (box-path octets trak '("mdia" "hdlr") pathname))
         (tkhd (box octets trak "tkhd" pathname))
         (stbl (box-path octets trak '("mdia" "minf" "stbl") pathname)))
    (unless (and mdhd hdlr tkhd) (probe-fail pathname "a track without its mdhd, hdlr or tkhd"))
    (let* ((handler (four-cc octets (+ (second hdlr) 8)))
           (v1 (= 1 (aref octets (second mdhd))))
           (timescale (u-be octets (+ (second mdhd) (if v1 20 12)) 4 pathname))
           (duration (u-be octets (+ (second mdhd) (if v1 24 16)) (if v1 8 4) pathname))
           (edits (edit-list-length octets trak pathname))
           (range (if edits edits duration))
           (edit-rate (if edits movie-timescale timescale)))
      (when (zerop edit-rate) (probe-fail pathname "a track with a timescale of 0"))
      (cond ((string= handler "vide")
             (let* ((stts (and stbl (box octets stbl "stts" pathname)))
                    (stsd (and stbl (box octets stbl "stsd" pathname)))
                    ;; tkhd ends with width and height as 16.16 fixed point.
                    (width (round (u-be octets (- (third tkhd) 8) 4 pathname) 65536)))
               (make-media-track
                :kind :video :range range :edit-rate edit-rate
                :width (if stsd
                           (display-width octets stsd
                                          (u-be octets (+ (second stsd) 8 32) 2 pathname) pathname)
                           width)
                :height (round (u-be octets (- (third tkhd) 4) 4 pathname) 65536)
                :sample-rate (if (and stts (plusp (u-be octets (+ (second stts) 4) 4 pathname)))
                                 (frame-rate timescale (u-be octets (+ (second stts) 12) 4 pathname))
                                 0)
                :bit-depth 24)))
            ((string= handler "soun")
             (let* ((stsd (and stbl (box octets stbl "stsd" pathname)))
                    (entry (and stsd (+ (second stsd) 8))))
               ;; A sound sample entry: size, format, 6 reserved, data reference (2), version (2),
               ;; revision (2), vendor (4), channels (2), sample size (2), compression id (2),
               ;; packet size (2), sample rate (16.16).
               (make-media-track
                :kind :audio :range range :edit-rate edit-rate
                :sample-rate (if entry (ash (u-be octets (+ entry 32) 4 pathname) -16) timescale)
                :bit-depth (if entry (u-be octets (+ entry 26) 2 pathname) 16)
                :channels (if entry (u-be octets (+ entry 24) 2 pathname) 2))))))))

(defun container-info (octets pathname)
  (let ((moov (find "moov" (boxes octets 0 (length octets) pathname) :key #'first :test #'string=)))
    (unless moov (probe-fail pathname "not a QuickTime or MP4 file (no moov box)"))
    (let* ((mvhd (or (box octets moov "mvhd" pathname)
                     (probe-fail pathname "a movie without its mvhd box")))
           (movie-timescale (header-timescale octets mvhd pathname))
           (tracks (loop :for child :in (boxes octets (second moov) (third moov) pathname)
                        :when (string= (first child) "trak")
                          :append (let ((track (trak-info octets child movie-timescale pathname)))
                                    (and track (list track))))))
      (unless tracks (probe-fail pathname "no video or sound track"))
      (make-media-info :tracks tracks))))

(defun media-info (pathname)
  "The streams of the audio or video file at PATHNAME, from its headers. The format is taken
from the file's first bytes: RIFF for WAV, otherwise a QuickTime/MP4 box tree."
  (let ((octets (file-octets pathname)))
    (if (and (>= (length octets) 4) (string= (four-cc octets 0) "RIFF"))
        (wav-info octets pathname)
        (container-info octets pathname))))
