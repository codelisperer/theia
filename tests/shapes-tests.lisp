;;;; shapes-tests.lisp --- slice 5: shape, line and tree overlays, from cvir to JSON.

(cl:in-package #:theia/tests)

(def-suite shapes-suite :in theia)
(in-suite shapes-suite)

(defun overlays-scene (seconds &rest overlays-json)
  "A scene SECONDS long with no shots and OVERLAYS-JSON (already-JSON strings)."
  (format nil "{\"duration\":~A,\"overlays\":[~{~A~^,~}]}" seconds overlays-json))

(defparameter *small-tree*
  "{\"kind\":\"tree\",\"nodes\":[{\"id\":50},{\"id\":30,\"parent\":50,\"side\":\"left\"},{\"id\":70,\"parent\":50,\"side\":\"right\",\"label\":\"seventy\"}]}"
  "A root with a left and a right child, appearing one a second, in the default area.")

(defun compiled (&rest scenes)
  (compile-json (apply #'cvir scenes) '()))

(defun only-clip (project track)
  "The one clip on TRACK of PROJECT. These scenes have no shots, so track 0 is empty and the
overlays start on track 1."
  (let ((medias (jpath (tracks project) track "medias")))
    (is (= 1 (length medias)))
    (aref medias 0)))

(defun inner-clips (group)
  "The clips of GROUP's inner tracks, bottom track first, one per track."
  (loop :for track :across (gethash "tracks" group)
        :do (is (= 1 (length (gethash "medias" track))))
        :collect (aref (gethash "medias" track) 0)))

(defun translation (clip)
  (list (gethash "translation0" (gethash "parameters" clip) 0)
        (gethash "translation1" (gethash "parameters" clip) 0)))

(defun ticks (seconds) (* seconds 705600000))

;;; The core's layout

(test tree-columns-are-in-order-places-and-depths
  ;; 50 with 30 (20, 40) on its left and 70 (60, 80) on its right: columns are in-order ranks.
  (is (equal '(3 0  1 1  5 1  0 2  2 2  4 2  6 2)
             (core:tree-columns '(-1 0 0 1 1 2 2) '(0 0 1 0 1 0 1))))
  ;; A chain that turns: right, right, then left; no two nodes share a column.
  (is (equal '(0 0  1 1  3 2  2 3) (core:tree-columns '(-1 0 1 2) '(0 1 1 0)))))

(test tree-positions-spread-over-the-area
  (is (equal '(0d0 100d0  -200d0 -100d0  200d0 -100d0)
             (core:tree-positions '(-1 0 0) '(0 0 1) 400d0 200d0)))
  (is (equal '(0d0 0d0) (core:tree-positions '(-1) '(0) 400d0 200d0)) "one node sits in the middle"))

;;; Trees

(test a-tree-is-one-group-with-a-track-per-piece
  (let* ((p (compiled (overlays-scene 4 *small-tree*)))
         (group (only-clip p 1))
         (pieces (inner-clips group)))
    (is (string= "Group" (gethash "_type" group)))
    (is (= 2 (gethash "id" group)) "the timeline is 1, so the first clip is 2")
    (is (= (ticks 4) (gethash "duration" group)))
    (is (= 8 (length pieces)) "2 edges, 3 circles, 3 labels")
    (is (equal '(3 4 5 6 7 8 9 10) (mapcar (lambda (c) (gethash "id" c)) pieces))
        "ids follow the group's, walking its tracks from the bottom")
    (is (equal '("arrow" "arrow" "shape-ellipse" "shape-ellipse" "shape-ellipse" "text" "text" "text")
               (mapcar (lambda (c) (jpath c "def" "shape")) pieces))
        "edges under circles under labels")
    (is (equal '("50" "30" "seventy") (mapcar (lambda (c) (jpath c "def" "text")) (subseq pieces 5))))
    (is (equal (list (ticks 1) (ticks 2) 0 (ticks 1) (ticks 2) 0 (ticks 1) (ticks 2))
               (mapcar (lambda (c) (gethash "start" c)) pieces))
        "one node a second, each edge with its child, on the group's own clock")
    (is (every (lambda (c) (= (ticks 4) (+ (gethash "start" c) (gethash "duration" c)))) pieces)
        "every piece stays until the tree ends")))

(test a-tree-is-laid-out-in-its-area
  ;; Default area 1600 x 720; 3 columns and 2 rows give 120 px circles, whose centres spread
  ;; over 1480 x 600.
  (let* ((pieces (inner-clips (only-clip (compiled (overlays-scene 4 *small-tree*)) 1)))
         (circles (subseq pieces 2 5))
         (edges (subseq pieces 0 2)))
    (is (equal '((0 300d0) (-740d0 -300d0) (740d0 -300d0)) (mapcar #'translation circles)))
    (is (every (lambda (c) (= 120d0 (jpath c "def" "width") (jpath c "def" "height"))) circles))
    (is (equal '((0 300d0) (0 300d0)) (mapcar #'translation edges)) "edges start at the parent")
    (is (equal '((-740d0 -600d0) (740d0 -600d0))
               (mapcar (lambda (c) (list (jpath c "def" "tail-x" "defaultValue")
                                         (jpath c "def" "tail-y" "defaultValue")))
                       edges))
        "and end at the child")
    (is (equal '("none" "none") (list (jpath (first edges) "def" "shape-anchor")
                                      (jpath (first edges) "def" "shape-tail"))))))

(test a-tree-takes-its-area-size-rhythm-and-colours
  (let* ((p (compiled (overlays-scene 4 "{\"kind\":\"tree\",\"rect\":[100,-50,600,400],\"every\":0.5,\"node\":{\"size\":80,\"color\":\"#ff0000\"},\"edge\":{\"color\":\"#00ff00\",\"thickness\":3},\"nodes\":[{\"id\":\"a\"},{\"id\":\"b\",\"parent\":\"a\",\"side\":\"right\",\"at\":3}]}")))
         (pieces (inner-clips (only-clip p 1))))
    (is (equal '((-160d0 110d0) (360d0 -210d0)) (mapcar #'translation (subseq pieces 1 3)))
        "two columns and two rows, over 600 - 80 by 400 - 80 px around (100, -50)")
    (is (= 80d0 (jpath (second pieces) "def" "width")))
    (is (= 1d0 (jpath (second pieces) "def" "fill-color-red")))
    (is (= 0d0 (jpath (second pieces) "def" "fill-color-green")))
    (is (= 1d0 (jpath (first pieces) "def" "stroke-color-green")))
    (is (= 3d0 (jpath (first pieces) "def" "stroke-width")))
    (is (equal (list (ticks 3) 0 (ticks 3)) (mapcar (lambda (c) (gethash "start" c)) (subseq pieces 0 3)))
        "b appears at its own time")))

(test ids-after-a-tree-skip-its-pieces
  (let* ((p (compiled (overlays-scene 4 *small-tree* "{\"kind\":\"text\",\"text\":\"Hi\"}"))))
    (is (= 2 (gethash "id" (only-clip p 1))))
    (is (= 11 (gethash "id" (only-clip p 2))) "the text comes after the group's 1 + 8 ids")))

(test a-tree-fades-as-one-clip
  (let* ((p (compiled (overlays-scene 4 (concatenate 'string (subseq *small-tree* 0 (1- (length *small-tree*)))
                                                     ",\"fade_in\":0.5}"))))
         (transitions (jpath (tracks p) 1 "transitions")))
    (is (= 1 (length transitions)))
    (is (= 2 (gethash "rightMedia" (aref transitions 0))) "the fade is on the group")))

(test group-tracks-follow-the-target
  (let ((group-track (lambda (target)
                       (let ((p (compile-json (format nil "{\"cvir\":\"0.1\",\"title\":\"T\",\"target\":\"~A\",\"canvas\":{},\"scenes\":[~A]}"
                                                      target (overlays-scene 4 *small-tree*))
                                              '())))
                         (aref (gethash "tracks" (only-clip p 1)) 0)))))
    (is (equal '("trackIndex" "medias" "ident" "audioMuted" "videoHidden" "magnetic" "matte" "solo" "metadata")
               (keys-in-order (funcall group-track "camtasia-2025"))))
    (is (equal '("trackIndex" "medias" "parameters" "ident" "audioMuted" "videoHidden" "magnetic" "matte"
                 "solo" "metadata")
               (keys-in-order (funcall group-track "camtasia-editor"))))))

(test tree-errors-name-their-path
  (flet ((tree (nodes &optional (more ""))
           (cvir (overlays-scene 4 (format nil "{\"kind\":\"tree\"~A,\"nodes\":[~A]}" more nodes)))))
    (is (parse-error-at (tree "{\"id\":1},{\"id\":2,\"parent\":3,\"side\":\"left\"}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[1].parent"))
    (is (parse-error-at (tree "{\"id\":1},{\"id\":2}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[1].parent"))
    (is (parse-error-at (tree "{\"id\":1},{\"id\":2,\"parent\":1}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[1]"))
    (is (parse-error-at (tree "{\"id\":1,\"side\":\"left\"}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[0].side"))
    (is (parse-error-at (tree "{\"id\":1},{\"id\":2,\"parent\":1,\"side\":\"left\"},{\"id\":3,\"parent\":1,\"side\":\"left\"}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[2].side"))
    (is (parse-error-at (tree "{\"id\":1},{\"id\":1,\"parent\":1,\"side\":\"left\"}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[1].id"))
    (is (parse-error-at (tree "{\"id\":1,\"parent\":null},{\"id\":2,\"parent\":1,\"side\":\"middle\"}")
                        'ir:cvir-error "scenes[0].overlays[0].nodes[1].side"))
    (is (parse-error-at (tree "") 'ir:cvir-error "scenes[0].overlays[0].nodes"))
    (is (parse-error-at (tree "{\"id\":1}" ",\"every\":-1") 'ir:cvir-error "scenes[0].overlays[0].every"))
    (is (parse-error-at (tree "{\"id\":1}" ",\"node\":{\"shape\":\"square\"}")
                        'ir:cvir-error "scenes[0].overlays[0].node.shape"))
    (is (parse-error-at (tree "{\"id\":1}" ",\"position\":\"top\"")
                        'ir:cvir-unsupported "scenes[0].overlays[0].position"))
    ;; Five nodes a second apart need five seconds; the scene gives four.
    (is (signals-at (lambda () (compiled (overlays-scene 4 "{\"kind\":\"tree\",\"nodes\":[{\"id\":1},{\"id\":2,\"parent\":1,\"side\":\"left\"},{\"id\":3,\"parent\":2,\"side\":\"left\"},{\"id\":4,\"parent\":3,\"side\":\"left\"},{\"id\":5,\"parent\":4,\"side\":\"left\"}]}")))
                    'ir:cvir-error "scenes[0].overlays[0].nodes[4]"))))

;;; Shapes and lines

(test a-shape-is-one-callout
  (let* ((p (compiled (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"rectangle\",\"rect\":[-100,50,300,200],\"color\":\"#000000\",\"outline\":{\"color\":\"#ffffff\",\"width\":2},\"start\":0.5}")))
         (clip (only-clip p 1))
         (def (gethash "def" clip)))
    (is (string= "Callout" (gethash "_type" clip)))
    (is (equal '(-100d0 50d0) (translation clip)))
    (is (= (ticks 1/2) (gethash "start" clip)))
    (is (equal '("kind" "shape" "style" "corner-radius" "fill-color-blue" "fill-color-green"
                 "fill-color-opacity" "fill-color-red" "height" "stroke-color-blue"
                 "stroke-color-green" "stroke-color-opacity" "stroke-color-red" "stroke-width"
                 "width" "fill-style" "stroke-style")
               (keys-in-order def))
        "the key order of Camtasia's own shape callouts")
    (is (equal '("shape-rectangle" 300d0 200d0 0d0 1d0 2d0)
               (list (gethash "shape" def) (gethash "width" def) (gethash "height" def)
                     (gethash "fill-color-red" def) (gethash "stroke-color-red" def)
                     (gethash "stroke-width" def))))))

(test a-shape-with-text-is-a-group-of-two
  (let* ((p (compiled (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"ellipse\",\"rect\":[0,0,200,100],\"text\":\"Hi\"}")))
         (group (only-clip p 1))
         (pieces (inner-clips group)))
    (is (string= "Group" (gethash "_type" group)))
    (is (equal '("shape-ellipse" "text") (mapcar (lambda (c) (jpath c "def" "shape")) pieces)))
    (is (equal '(3 4) (mapcar (lambda (c) (gethash "id" c)) pieces)))
    (is (= 45d0 (jpath (second pieces) "def" "font" "size")) "sized to the shape when unstyled")
    (is (= 200d0 (jpath (second pieces) "def" "width")))))

(test a-line-runs-from-one-point-to-another
  (let* ((clip (only-clip (compiled (overlays-scene 2 "{\"kind\":\"line\",\"from\":[-100,0],\"to\":[200,-50],\"thickness\":4}")) 1)))
    (is (string= "arrow" (jpath clip "def" "shape")))
    (is (equal '(-100d0 0) (translation clip)))
    (is (equal '(300d0 -50d0) (list (jpath clip "def" "tail-x" "defaultValue")
                                    (jpath clip "def" "tail-y" "defaultValue"))))
    (is (= 4d0 (jpath clip "def" "stroke-width")))))

(test shape-errors-name-their-path
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"star\",\"rect\":[0,0,1,1]}"))
                      'ir:cvir-error "scenes[0].overlays[0].shape"))
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"highlight\",\"rect\":[0,0,1,1]}"))
                      'ir:cvir-unsupported "scenes[0].overlays[0].shape"))
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"ellipse\",\"rect\":[0,0,0,1]}"))
                      'ir:cvir-error "scenes[0].overlays[0].rect"))
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"shape\",\"shape\":\"ellipse\"}"))
                      'ir:cvir-error "scenes[0].overlays[0]"))
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"line\",\"from\":[0,0],\"to\":[1]}"))
                      'ir:cvir-error "scenes[0].overlays[0].to"))
  (is (parse-error-at (cvir (overlays-scene 2 "{\"kind\":\"line\",\"from\":[0,0],\"to\":[1,1],\"text\":\"x\"}"))
                      'ir:cvir-unsupported "scenes[0].overlays[0].text")))

(test written-the-way-camtasia-re-saved-round-6
  ;; Round 6 (2026-11-21): Camtasia kept a hand-made group of shapes and lines as written, but
  ;; gave the group the usual clip metadata and left out the empty sourceBin.
  (let* ((p (compiled (overlays-scene 4 *small-tree*)))
         (group (only-clip p 1)))
    (is (equal '("audiateLinkedSession" "clipSpeedAttribute" "colorAttribute" "effectApplied"
                 "isOpen" "lockAspectRatio")
               (keys-in-order (gethash "metadata" group))))
    (is (null (nth-value 1 (gethash "sourceBin" p))) "no media, no sourceBin")))

(test written-the-way-camtasia-re-saved-round-7
  ;; Round 7 (2026-11-21): positions are printed to 15 digits, and the Camtasia Editor writes a
  ;; line's end as a plain number. 4 columns over 1480 px put the circles 493.33... px apart:
  ;; the root (in-order third) at 246.66..., its left child at -740.
  (let* ((tree "{\"kind\":\"tree\",\"nodes\":[{\"id\":1},{\"id\":2,\"parent\":1,\"side\":\"left\"},{\"id\":3,\"parent\":2,\"side\":\"right\"},{\"id\":4,\"parent\":1,\"side\":\"right\"}]}")
         (edge (lambda (target)
                 (first (inner-clips
                         (only-clip (compile-json (format nil "{\"cvir\":\"0.1\",\"title\":\"T\",\"target\":\"~A\",\"canvas\":{},\"scenes\":[~A]}"
                                                          target (overlays-scene 4 tree))
                                                  '())
                                    1))))))
    (let ((e (funcall edge "camtasia-2025")))
      (is (= 246.666666666667d0 (first (translation e))))
      (is (= -986.666666666667d0 (jpath e "def" "tail-x" "defaultValue"))))
    (let ((e (funcall edge "camtasia-editor")))
      (is (= -986.666666666667d0 (jpath e "def" "tail-x")))
      (is (realp (jpath e "def" "tail-y"))))))
