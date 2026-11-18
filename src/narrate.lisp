;;;; narrate.lisp --- narration text to speech through Audiate's command line, with a cache.
;;;;
;;;; Audiate 2027 has a headless command line, gated to its beta channel by an environment
;;;; variable (found 2026-11-16, first run 2026-11-18):
;;;;
;;;;   audiate-production-audiateCli=true  Audiate.exe --new-project --generate-voiceover
;;;;       --text-file T --voice V --export-file --file-path OUT.wav
;;;;       --export-transcript --file-path OUT.words.json --format json --quit --result-file R
;;;;
;;;; It speaks with the signed-in TechSmith account and uses that plan's text-to-speech quota, so
;;;; every result is cached by voice and text: building a project again costs nothing. The WAV is
;;;; 48 kHz 16-bit stereo; the words file is {duration, text, words: [{word, start, end}]} in
;;;; seconds. Audiate's window never opens.

(cl:in-package #:theia/narrate)

(define-condition narration-error (error)
  ((message :initarg :message :reader narration-error-message))
  (:report (lambda (c stream) (write-string (narration-error-message c) stream))))

(defvar *cache-directory* nil
  "Where spoken narration is cached; NIL means ~/.theia/cache/tts/.")

(defun cache-directory ()
  (or *cache-directory*
      (merge-pathnames ".theia/cache/tts/" (user-homedir-pathname))))

(defun audiate-executable ()
  "Audiate.exe: $THEIA_AUDIATE when set, else the per-user install under %LOCALAPPDATA%."
  (let ((override (uiop:getenv "THEIA_AUDIATE"))
        (local (uiop:getenv "LOCALAPPDATA")))
    (cond ((and override (plusp (length override))) (uiop:parse-native-namestring override))
          (local (merge-pathnames "Programs/techsmith-audiate/Audiate.exe"
                                  (uiop:ensure-directory-pathname
                                   (uiop:parse-native-namestring local))))
          (t (error 'narration-error :message "cannot find Audiate: set THEIA_AUDIATE to Audiate.exe")))))

(defun cache-key (engine voice text)
  "A file-name-safe key for speaking TEXT with VOICE on ENGINE: the hex MD5 of all three."
  (format nil "~(~{~2,'0X~}~)"
          (coerce (sb-md5:md5sum-string (format nil "~A~C~A~C~A" engine #\Nul voice #\Nul text)
                                        :external-format :utf-8)
                  'list)))

(defun native (pathname) (uiop:native-namestring pathname))

(defun audiate-synthesize (text voice wav words)
  "Speak TEXT with Audiate voice VOICE into the files WAV and WORDS. Signals NARRATION-ERROR
with Audiate's own message when it fails."
  (let* ((work (uiop:ensure-directory-pathname (merge-pathnames "work/" (cache-directory))))
         (text-file (merge-pathnames "script.txt" work))
         (result-file (merge-pathnames "result.json" work))
         (exe (audiate-executable)))
    (unless (probe-file exe)
      (error 'narration-error :message (format nil "Audiate is not installed at ~A" (native exe))))
    (ensure-directories-exist work)
    (with-open-file (out text-file :direction :output :if-exists :supersede :external-format :utf-8)
      (write-string text out))
    (when (probe-file result-file) (delete-file result-file))
    (let* ((process (sb-ext:run-program
                     (native exe)
                     (list "--new-project"
                           "--generate-voiceover" "--text-file" (native text-file) "--voice" voice
                           "--export-file" "--file-path" (native wav)
                           "--export-transcript" "--file-path" (native words) "--format" "json"
                           "--quit" "--result-file" (native result-file))
                     :environment (list* "audiate-production-audiateCli=true"
                                         "AUDIATE_NO_UPDATE=true"
                                         (sb-ext:posix-environ))
                     :search nil :wait t :output nil :error nil :input nil))
           (code (sb-ext:process-exit-code process)))
      (unless (and (eql code 0) (probe-file wav) (probe-file words))
        (error 'narration-error
               :message (format nil "Audiate could not speak it (exit code ~A): ~A" code
                                (audiate-failure result-file)))))))

(defun audiate-failure (result-file)
  "The first failure message in Audiate's RESULT-FILE, or a note that there is none."
  (handler-case
      (let* ((result (with-open-file (in result-file :external-format :utf-8) (jzon:parse in)))
             (failed (find-if (lambda (action) (not (gethash "ok" action)))
                              (gethash "actions" result #()))))
        (or (and failed (or (gethash "error" failed) (gethash "message" failed)))
            "no failing action reported"))
    (error () "no result file was written")))

(defvar *synthesizer* #'audiate-synthesize
  "The function that speaks: (text voice wav-pathname words-pathname). Tests bind a fake.")

(defun speak (text voice &key (engine "audiate"))
  "The WAV and words-file pathnames of TEXT spoken by VOICE, as two values, from the cache or
freshly made with *SYNTHESIZER*. A result is cached only once both files are complete."
  (let* ((key (cache-key engine voice text))
         (dir (cache-directory))
         (wav (merge-pathnames (format nil "~A.wav" key) dir))
         (words (merge-pathnames (format nil "~A.words.json" key) dir)))
    (unless (and (probe-file wav) (probe-file words))
      (ensure-directories-exist dir)
      (let ((tmp-wav (merge-pathnames (format nil "~A.part.wav" key) dir))
            (tmp-words (merge-pathnames (format nil "~A.part.words.json" key) dir)))
        (funcall *synthesizer* text voice tmp-wav tmp-words)
        (when (probe-file words) (delete-file words))
        (when (probe-file wav) (delete-file wav))
        (rename-file tmp-words words)
        (rename-file tmp-wav wav)))
    (values wav words)))
