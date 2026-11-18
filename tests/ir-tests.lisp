;;;; ir-tests.lisp --- cvir parsing and validation.

(cl:in-package #:theia/tests)

(def-suite ir-suite :in theia)
(in-suite ir-suite)

(defparameter +one-shot+ "{\"shots\":[{\"asset\":\"a\",\"duration\":2}]}")

(test parses-a-minimal-document
  (let ((video (ir:parse-cvir (cvir +one-shot+))))
    (is (string= "T" (ir:video-title video)))
    (is (= 1920 (ir:canvas-width (ir:video-canvas video))))
    (is (= 30 (ir:canvas-fps (ir:video-canvas video))))
    (is (equal '(0 0 0 255) (ir:canvas-background (ir:video-canvas video))))
    (is (= 1 (length (ir:video-scenes video))))
    (let ((shot (first (ir:scene-shots (first (ir:video-scenes video))))))
      (is (= 2 (ir:shot-duration shot)))
      (is (eq :fill (ir:framing-kind (ir:shot-framing shot))) "framing defaults to fill")
      (is (string= "a.png" (ir:shot-asset-src video shot))))))

(test asset-objects-and-inline-paths-resolve
  (let ((video (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"b\",\"duration\":1},
                                                 {\"asset\":\"pics/c.jpg\",\"duration\":1}]}"))))
    (destructuring-bind (b c) (ir:scene-shots (first (ir:video-scenes video)))
      (is (string= "b.png" (ir:shot-asset-src video b)))
      (is (string= "pics/c.jpg" (ir:shot-asset-src video c))))))

(test framings
  (flet ((framing (json)
           (ir:shot-framing (first (ir:scene-shots (first (ir:video-scenes
             (ir:parse-cvir (cvir (format nil "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"framing\":~A}]}" json))))))))))
    (is (eq :fit (ir:framing-kind (framing "\"fit\""))))
    (is (eq :native (ir:framing-kind (framing "\"native\""))))
    (let ((f (framing "{\"scale\":0.5,\"x\":-368,\"y\":12}")))
      (is (eq :custom (ir:framing-kind f)))
      (is (= 0.5 (ir:framing-scale f)))
      (is (= -368 (ir:framing-x f)))
      (is (= 12 (ir:framing-y f))))))

(test background-colour
  (let ((video (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{\"background\":\"#10182080\"},
                                \"scenes\":[{\"duration\":1}]}")))
    (is (equal '(16 24 32 128) (ir:canvas-background (ir:video-canvas video))))))

(test errors-name-their-json-path
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":-1}]}")))
                  'ir:cvir-error "scenes[0].shots[0].duration"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"duration\":1}]}")))
                  'ir:cvir-error "scenes[0].shots[0]"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"framing\":\"stretch\"}]}")))
                  'ir:cvir-error "scenes[0].shots[0].framing"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duraton\":1}]}")))
                  'ir:cvir-error "scenes[0].shots[0].duraton")
      "a misspelt key is an error, not silently ignored"))

(test document-level-errors
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.2\",\"title\":\"T\",\"canvas\":{},\"scenes\":[]}"))
                  'ir:cvir-error "cvir"))
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{\"fps\":29},\"scenes\":[{\"duration\":1}]}"))
                  'ir:cvir-error "canvas.fps"))
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{},\"scenes\":[]}"))
                  'ir:cvir-error "scenes"))
  (is (signals-at (lambda () (ir:parse-cvir "not json"))
                  'ir:cvir-error nil))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"id\":\"x\",\"duration\":1}" "{\"id\":\"x\",\"duration\":1}")))
                  'ir:cvir-error "scenes[1].id")))

(test shots-longer-than-their-scene-are-rejected
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"duration\":1,\"shots\":[{\"asset\":\"a\",\"duration\":2}]}")))
                  'ir:cvir-error "scenes[0].duration")))

(test shots-shorter-than-a-frame-are-rejected
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":0.01}]}")))
                  'ir:cvir-error "scenes[0].shots[0].duration")))

(test valid-but-unimplemented-features-say-so
  ;; Each is legal cvir 0.1; slice 1 must refuse rather than silently drop it.
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":{\"until\":\"narration_end\"}}]}")))
                  'ir:cvir-unsupported "scenes[0].shots[0].duration.until"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":{\"until_word\":\"x\"}}]}")))
                  'ir:cvir-unsupported "scenes[0].shots[0].duration.until_word"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"overlays\":[{\"kind\":\"arrow\"}],\"duration\":1}")))
                  'ir:cvir-unsupported "scenes[0].overlays[0].kind"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"transition_in\":{\"type\":\"ColorBurn\",\"params\":{}}}]}")))
                  'ir:cvir-unsupported "scenes[0].shots[0].transition_in.params"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"stock:sunrise\",\"duration\":1}]}")))
                  'ir:cvir-unsupported "scenes[0].shots[0].asset"))
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{},\"narration\":{\"voice\":{\"engine\":\"azure\"},\"segments\":[]},\"scenes\":[{\"duration\":1}]}"))
                  'ir:cvir-unsupported "narration.voice.engine"))
  (is (signals-at (lambda () (ir:parse-cvir "{\"cvir\":\"0.1\",\"title\":\"T\",\"canvas\":{},\"music\":[{\"asset\":\"m.wav\",\"loop\":true}],\"scenes\":[{\"duration\":1}]}"))
                  'ir:cvir-unsupported "music[0].loop"))
  (is (signals-at (lambda () (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"speed\":2}]}")))
                  'ir:cvir-unsupported "scenes[0].shots[0].speed")))

(test scene-length
  (let ((scenes (ir:video-scenes
                 (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1.5},{\"asset\":\"a\",\"duration\":2}]}"
                                      "{\"duration\":4,\"shots\":[{\"asset\":\"a\",\"duration\":1}]}")))))
    (is (= 3.5 (ir:scene-length (first scenes))))
    (is (= 4 (ir:scene-length (second scenes))))))
