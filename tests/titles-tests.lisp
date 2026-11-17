;;;; titles-tests.lisp --- slice 3: text overlays, styles and transitions, from cvir to JSON.

(cl:in-package #:camtasia-toolkit/tests)

(def-suite titles-suite :in camtasia-toolkit)
(in-suite titles-suite)

(defun cvir-with-styles (styles-json &rest scenes-json)
  "Like CVIR, with a top-level styles object STYLES-JSON (an already-JSON string)."
  (format nil (concatenate 'string
                           "{\"cvir\":\"0.1\",\"title\":\"T\","
                           "\"canvas\":{\"width\":1920,\"height\":1080,\"fps\":30},"
                           "\"assets\":{\"a\":\"a.png\"},\"styles\":~A,"
                           "\"scenes\":[~{~A~^,~}]}")
          styles-json scenes-json))

(defun one-source () (list (src "a.png" 960 540 "a.png")))

(defun tracks (project) (jpath project "timeline" "sceneTrack" "scenes" 0 "csml" "tracks"))

(defun parse-error-at (json type path)
  (signals-at (lambda () (ir:parse-cvir json)) type path))

;;; Parsing

(test styles-extend-and-fill-defaults
  (let* ((video (ir:parse-cvir (cvir-with-styles
                                "{\"base\":{\"font\":\"Georgia\",\"size\":80,\"color\":\"#FFCC00\"},\"big\":{\"extends\":\"base\",\"size\":120,\"weight\":\"bold\"}}"
                                "{\"duration\":1}")))
         (big (cdr (assoc "big" (ir:video-styles video) :test #'string=))))
    (is (string= "Georgia" (ir:text-style-font big)) "from base")
    (is (= 120 (ir:text-style-size big)) "its own")
    (is (= 700 (ir:text-style-weight big)))
    (is (equal '(255 204 0 255) (ir:text-style-color big)))
    (is (string= "center" (ir:text-style-align big)) "from the defaults")))

(test style-errors-name-their-path
  (is (parse-error-at (cvir-with-styles "{\"a\":{\"extends\":\"b\"},\"b\":{\"extends\":\"a\"}}" "{\"duration\":1}")
                      'ir:cvir-error "styles.a.extends"))
  (is (parse-error-at (cvir-with-styles "{\"a\":{\"extends\":\"nope\"}}" "{\"duration\":1}")
                      'ir:cvir-error "styles.a.extends"))
  (is (parse-error-at (cvir-with-styles "{\"a\":{\"weight\":\"heavy\"}}" "{\"duration\":1}")
                      'ir:cvir-error "styles.a.weight"))
  (is (parse-error-at (cvir-with-styles "{\"a\":{\"shadow\":true}}" "{\"duration\":1}")
                      'ir:cvir-unsupported "styles.a.shadow")))

(test overlay-errors-name-their-path
  (is (parse-error-at (cvir "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"style\":\"nope\"}]}")
                      'ir:cvir-error "scenes[0].overlays[0].style"))
  (is (parse-error-at (cvir "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":[\"Hi\"]}]}")
                      'ir:cvir-unsupported "scenes[0].overlays[0].text"))
  (is (parse-error-at (cvir "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"position\":\"middle\"}]}")
                      'ir:cvir-error "scenes[0].overlays[0].position"))
  (is (parse-error-at (cvir "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"behavior\":\"sliding\"}]}")
                      'ir:cvir-unsupported "scenes[0].overlays[0].behavior"))
  (is (parse-error-at (cvir "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"start\":{\"at_word\":\"x\"}}]}")
                      'ir:cvir-unsupported "scenes[0].overlays[0].start")))

(test transition-names-are-checked
  (is (parse-error-at (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2,\"transition_in\":{\"type\":\"BurnThruFade\"}}]}")
                      'ir:cvir-error "scenes[0].shots[0].transition_in.type"))
  (is (parse-error-at (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2,\"transition_out\":\"wipe\"}]}")
                      'ir:cvir-error "scenes[0].shots[0].transition_out"))
  (is (= 179 (length ir:*transition-names*)))
  (is (= 179 (length (remove-duplicates ir:*transition-names* :test #'string=))) "no duplicates")
  (dolist (name '("Fade" "FadeThroughBlack" "Dissolve"))
    (is (member name ir:*transition-names* :test #'string=)
        "~A is written by the compiler itself, so it must be a known name" name))
  (let ((shot (first (ir:scene-shots (first (ir:video-scenes
                                             (ir:parse-cvir (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2,\"transition_in\":\"fade\",\"transition_out\":{\"type\":\"Glow\",\"duration\":0.5}}]}"))))))))
    (is (string= "Fade" (ir:transition-name (ir:shot-transition-in shot))))
    (is (string= "Glow" (ir:transition-name (ir:shot-transition-out shot))))
    (is (= 0.5 (ir:transition-seconds (ir:shot-transition-out shot))))))

(test fade-between-shots-dips-through-black
  (let ((scene (first (ir:video-scenes
                       (ir:parse-cvir (cvir "{\"transition\":\"fade\",\"shots\":[{\"asset\":\"a\",\"duration\":2}]}"))))))
    (is (string= "FadeThroughBlack" (ir:transition-name (ir:scene-transition scene))))))

;;; Compiling

(test a-title-becomes-a-callout-on-track-1
  (let* ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":3}],\"overlays\":[{\"kind\":\"text\",\"text\":\"Hello\",\"position\":\"lower-third\",\"start\":0.5,\"duration\":2}]}")
                          (one-source)))
         (callout (jpath (tracks p) 1 "medias" 0)))
    (is (= 2 (length (tracks p))))
    (is (= 2 (length (jpath p "timeline" "trackAttributes"))))
    (is (string= "Callout" (gethash "_type" callout)))
    (is (= 4 (gethash "id" callout)) "after sourceBin 1, timeline 2 and the shot 3")
    (is (= (* 15 23520000) (gethash "start" callout)))
    (is (= (* 60 23520000) (gethash "duration" callout)))
    (is (= (gethash "duration" callout) (gethash "mediaDuration" callout)))
    (is (= -360 (jpath callout "parameters" "translation1")) "lower third: a third of 1080 below centre")
    (is (null (nth-value 1 (gethash "translation0" (gethash "parameters" callout)))))
    (is (string= "Hello" (jpath callout "def" "text")))
    (is (= 1600 (jpath callout "def" "width")) "five sixths of 1920")))

(test callout-text-and-style
  (let* ((p (compile-json (cvir-with-styles
                           "{\"t\":{\"font\":\"Georgia\",\"size\":100,\"weight\":\"bold\",\"color\":\"#FF8000\",\"outline\":{\"color\":\"#000000\",\"width\":4},\"align\":\"left\"}}"
                           "{\"shots\":[{\"asset\":\"a\",\"duration\":3}],\"overlays\":[{\"kind\":\"text\",\"text\":\"Line one\\nline two\",\"style\":\"t\"}]}")
                          (one-source)))
         (def (jpath (tracks p) 1 "medias" 0 "def"))
         (runs (jpath def "textAttributes" "keyframes" 0 "value")))
    (is (string= (format nil "Line one~Cline two" #\Return) (gethash "text" def))
        "line breaks are carriage returns")
    (is (string= "Georgia" (jpath def "font" "name")))
    (is (string= "Bold" (jpath def "font" "weight")))
    (is (= 1 (jpath def "font" "color-red")))
    (is (= 4 (gethash "text-stroke-width" def)))
    (is (string= "left" (gethash "horizontal-alignment" def)))
    (is (= 8 (length runs)))
    (is (every (lambda (run) (= 17 (gethash "rangeEnd" run))) (coerce runs 'list))
        "every run covers the whole 17-character text")
    (is (string= "(255,128,0,255)" (gethash "value" (find "fgColor" runs :key (lambda (r) (gethash "name" r)) :test #'string=))))
    (is (= 700 (gethash "value" (find "fontWeight" runs :key (lambda (r) (gethash "name" r)) :test #'string=))))
    (is (= 340 (gethash "height" def)) "100 px x (1.4 x 2 lines + 0.6)")))

(test every-kind-of-line-break-counts-once
  ;; LF, CR and CRLF each start one new line, both in the stored text and in the box height.
  (let ((cr (string #\Return)) (lf (string #\Newline)))
    (dolist (text (list (concatenate 'string "a" lf "b" lf "c")
                        (concatenate 'string "a" cr "b" cr "c")
                        (concatenate 'string "a" cr lf "b" cr lf "c")))
      (is (string= (concatenate 'string "a" cr "b" cr "c") (tsc::callout-text text)))
      (is (= 3 (tsc::line-count text))))))

(test text-ranges-count-utf-16-units
  (is (= 3 (tsc::utf-16-length (coerce (list #\a (code-char #x1F600)) 'string))))
  (is (= 1 (tsc::utf-16-length (string (code-char #xE9))))))

(test transitions-are-written-on-their-track
  (let* ((p (compile-json (cvir "{\"transition\":{\"dissolve\":0.5},\"shots\":[{\"asset\":\"a\",\"duration\":2,\"transition_in\":\"fade\"},{\"asset\":\"a\",\"duration\":2,\"transition_out\":\"fade\"}],\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"fade_in\":0.5}]}")
                          (one-source)))
         (base (jpath (tracks p) 0 "transitions"))
         (above (jpath (tracks p) 1 "transitions")))
    (is (equal '(("Fade" nil 3) ("Dissolve" 3 4) ("Fade" 4 nil))
               (map 'list (lambda (tr) (list (gethash "name" tr) (gethash "leftMedia" tr)
                                             (gethash "rightMedia" tr)))
                    base)))
    (is (= (* 15 23520000) (gethash "duration" (aref base 1))))
    (is (eq nil (jpath base 0 "attributes" "bypass")))
    (is (eq t (jpath base 0 "attributes" "useVisualPreRoll")))
    (is (equal '(("Fade" 5)) (map 'list (lambda (tr) (list (gethash "name" tr) (gethash "rightMedia" tr)))
                                  above)))))

(test a-project-without-transitions-writes-no-transitions-key
  (let ((p (compile-json (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1}]}") (one-source))))
    (is (null (nth-value 1 (gethash "transitions" (jpath (tracks p) 0)))))))

(test lengths-that-only-show-in-frames-are-errors
  (flet ((fails-at (cvir-json path)
           (signals-at (lambda () (compile-json cvir-json (one-source))) 'ir:cvir-error path)))
    (is (fails-at (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":1,\"transition_in\":\"fade\",\"transition_out\":{\"type\":\"Fade\",\"duration\":0.5}}]}")
                  "scenes[0].shots[0]"))
    (is (fails-at (cvir "{\"transition\":{\"dissolve\":2},\"shots\":[{\"asset\":\"a\",\"duration\":3},{\"asset\":\"a\",\"duration\":1}]}")
                  "scenes[0].transition"))
    (is (fails-at (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2}],\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"start\":2}]}")
                  "scenes[0].overlays[0].start"))
    (is (fails-at (cvir "{\"shots\":[{\"asset\":\"a\",\"duration\":2}],\"overlays\":[{\"kind\":\"text\",\"text\":\"Hi\",\"duration\":1,\"fade_in\":0.6,\"fade_out\":0.6}]}")
                  "scenes[0].overlays[0]"))))
