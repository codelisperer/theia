;;;; theia.lisp --- the command line.
;;;;
;;;;   theia validate VIDEO.cvir.json
;;;;   theia build VIDEO.cvir.json OUT-DIR [--name NAME] [--force]
;;;;
;;;; Exit codes: 0 ok, 1 the cvir document was rejected, 2 usage error, 3 other failure.

(cl:in-package #:theia)

(defparameter +version+ "0.1.0"
  "theia version.")

(defun version ()
  "Return the theia version string."
  +version+)

(defvar *exit-code* 0
  "Set by a command handler; MAIN exits with it. Handlers never quit themselves, so the CLI can
be driven from a REPL or a test.")

(defmacro with-reported-errors (&body body)
  `(handler-case (progn ,@body)
     (ir:cvir-error (e)
       (format *error-output* "~A~%" e)
       (setf *exit-code* 1))
     (error (e)
       (format *error-output* "error: ~A~%" e)
       (setf *exit-code* 3))))

(defun usage-error (command message)
  (format *error-output* "~A~%~%" message)
  (clingon:print-usage command *error-output*)
  (setf *exit-code* 2))

(defun validate-handler (command)
  (let ((args (clingon:command-arguments command)))
    (if (/= (length args) 1)
        (usage-error command "validate takes one argument: the cvir file.")
        (with-reported-errors
          (let ((video (ir:parse-cvir-file (uiop:parse-native-namestring (first args)))))
            (format t "ok: ~S, ~D scene~:P, ~D shot~:P~%"
                    (ir:video-title video)
                    (length (ir:video-scenes video))
                    (reduce #'+ (ir:video-scenes video)
                            :key (lambda (s) (length (ir:scene-shots s))))))))))

(defun target-option (command)
  "The --target option as a target keyword, or NIL when it was not given."
  (let ((name (clingon:getopt command :target)))
    (and name (ir:parse-target name "--target"))))

(defun target-cli-option ()
  (clingon:make-option :string :long-name "target" :key :target
                               :description "camtasia-2025 (default) or camtasia-2027 / camtasia-editor; overrides the cvir target"))

(defun build-handler (command)
  (let ((args (clingon:command-arguments command)))
    (if (/= (length args) 2)
        (usage-error command "build takes two arguments: the cvir file and the output folder.")
        (with-reported-errors
          (let ((project (build:build-project (first args) (second args)
                                              :name (clingon:getopt command :name)
                                              :force (clingon:getopt command :force)
                                              :target (target-option command))))
            (format t "~A~%" (uiop:native-namestring project)))))))

(defun demo-handler (command)
  (let ((args (clingon:command-arguments command)))
    (if (/= (length args) 1)
        (usage-error command "demo takes one argument: the output folder.")
        (with-reported-errors
          (let ((project (build:write-demo (first args) :force (clingon:getopt command :force)
                                                        :target (target-option command))))
            (format t "~A~%" (uiop:native-namestring project)))))))

(defun demo-command ()
  (clingon:make-command
   :name "demo"
   :description "generate demo media and a cvir file, then build them (for checking in Camtasia)"
   :usage "[--force] [--target TARGET] OUT-DIR"
   :options (list (clingon:make-option :flag :long-name "force" :key :force
                                             :description "replace an existing bundle")
                  (target-cli-option))
   :handler #'demo-handler))

(defun validate-command ()
  (clingon:make-command
   :name "validate"
   :description "check a cvir file without building anything"
   :usage "CVIR-FILE"
   :handler #'validate-handler))

(defun build-command ()
  (clingon:make-command
   :name "build"
   :description "compile a cvir file into a Camtasia project bundle (NAME.tscproj folder)"
   :usage "[--name NAME] [--force] [--target TARGET] CVIR-FILE OUT-DIR"
   :options (list (clingon:make-option :string :long-name "name" :key :name
                                               :description "project name (default: the cvir title)")
                  (clingon:make-option :flag :long-name "force" :key :force
                                             :description "replace an existing bundle")
                  (target-cli-option))
   :handler #'build-handler))

(defun cli-command ()
  "The top-level clingon command."
  (clingon:make-command
   :name "theia"
   :version +version+
   :description "Generate Camtasia projects from cvir, a JSON description of a video."
   :handler (lambda (command) (clingon:print-usage command t))
   :sub-commands (list (validate-command) (build-command) (demo-command))))

(defun run-cli (arguments)
  "Run the CLI on ARGUMENTS (a list of strings) and return the exit code. CLINGON:RUN is not used
because it exits the process itself, which would end a REPL or a test run; this does the same
dispatch and leaves exiting to MAIN."
  (let ((*exit-code* 0))
    (handler-case
        (let ((command (clingon:parse-command-line (cli-command) arguments)))
          (clingon:apply-hooks :pre command)
          (funcall (clingon:command-handler command) command)
          (clingon:apply-hooks :post command)
          *exit-code*)
      ;; --help and --version print, then signal this with code 0.
      (clingon:exit-error (e) (clingon:exit-error-code e))
      (error (e)
        (format *error-output* "~A~%" e)
        2))))

(defun demo (&key (out "out"))
  "The `cons demo` target: (re)build the demo project into OUT and print its path."
  (format t "~A~%" (uiop:native-namestring (build:write-demo out :force t))))

(defun main ()
  "Executable entry point (dumped to ./bin/theia by `cons bin`)."
  ;; FIRST, before anything reads the environment. A .env loaded lazily -- wherever the
  ;; first consumer happens to sit -- is a .env that was not loaded for whatever ran
  ;; before it, and that failure blames the library rather than this ordering.
  (env:load-project-env :theia)
  (uiop:quit (run-cli (uiop:command-line-arguments))))
