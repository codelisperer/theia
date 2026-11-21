;;;; anchors-tests.lisp --- word anchors: overlays and tree nodes that appear on a spoken word.

(cl:in-package #:theia/tests)

(def-suite anchors-suite :in theia)
(in-suite anchors-suite)

;;; The fake narrator speaks half a second per word. N1 "insert fifty then thirty" lasts 2 s and
;;; N2 "and seventy" 1 s; after a 1 s lead-in the scene says insert at 1 s, fifty 1.5, then 2,
;;; thirty 2.5, and 3, seventy 3.5.

(defparameter *anchor-narration*
  "{\"voice\":{\"id\":\"voice-x\"},\"segments\":[{\"id\":\"N1\",\"text\":\"insert fifty then thirty\"},{\"id\":\"N2\",\"text\":\"and seventy\"},{\"id\":\"N3\",\"audio\":\"take.wav\"}]}")

(defun anchored (dir &rest overlays)
  "Build a 6 s scene speaking N1 and N2 after a 1 s lead-in, with OVERLAYS (JSON strings), and
a second scene speaking the recording N3. Return the parsed project."
  (write-test-wav dir "take.wav" 1)
  (with-fake-narration (dir)
    (build-json dir (doc (format nil "{\"narration\":[\"N1\",\"N2\"],\"lead_in\":1,\"duration\":6,\"overlays\":[~{~A~^,~}]},{\"narration\":\"N3\",\"duration\":2}"
                                 overlays)
                         :narration *anchor-narration*))))

(defun overlay-clips (project)
  "Every clip on PROJECT's tracks above the narration and the (empty) shot track."
  (loop :for track :across (tracks project)
        :for i :from 0
        :when (>= i 2) :append (coerce (gethash "medias" track) 'list)))

(defun seconds-of (ticks) (/ ticks 705600000))

(test an-overlay-can-start-on-a-word
  (with-temp-dir (dir)
    (let ((clips (overlay-clips
                  (anchored dir
                            "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"thirty\"}}"
                            "{\"kind\":\"text\",\"text\":\"b\",\"start\":{\"at_word\":\"fifty\",\"edge\":\"end\",\"offset\":0.5}}"
                            "{\"kind\":\"text\",\"text\":\"c\",\"start\":{\"at_word\":\"Then, thirty!\"}}"
                            "{\"kind\":\"text\",\"text\":\"d\",\"start\":{\"at_word\":\"seventy\"}}"
                            "{\"kind\":\"text\",\"text\":\"e\",\"start\":{\"at_word\":\"seventy\",\"segment\":\"N2\"}}"))))
      (flet ((start (text)
               (seconds-of (gethash "start" (find text clips :key (lambda (c) (jpath c "def" "text"))
                                                             :test #'equal)))))
        (is (= 5/2 (start "a")) "1 s lead-in + 1.5 s into N1")
        (is (= 5/2 (start "b")) "fifty ends at 2 s, plus the offset")
        (is (= 2 (start "c")) "several words, matched without case or punctuation")
        (is (= 7/2 (start "d")) "in N2, after the 2 s of N1")
        (is (= 7/2 (start "e")) "the same, named")))))

(test tree-nodes-can-appear-on-words
  (with-temp-dir (dir)
    (let* ((group (find "Group" (overlay-clips
                                 (anchored dir "{\"kind\":\"tree\",\"start\":{\"at_word\":\"fifty\"},\"nodes\":[{\"id\":50},{\"id\":30,\"parent\":50,\"side\":\"left\",\"at\":{\"at_word\":\"thirty\"}},{\"id\":70,\"parent\":50,\"side\":\"right\",\"at\":{\"at_word\":\"seventy\"}}]}"))
                        :key (lambda (c) (gethash "_type" c)) :test #'equal))
           (circles (subseq (inner-clips group) 2 5)))
      (is (= 3/2 (seconds-of (gethash "start" group))) "the tree appears on fifty")
      (is (equal '(0 1 2) (mapcar (lambda (c) (seconds-of (gethash "start" c))) circles))
          "thirty 1 s and seventy 2 s after it"))))

(test word-anchor-errors-name-their-path
  (with-temp-dir (dir)
    (flet ((fails (path &rest overlays)
             (signals-at (lambda () (apply #'anchored dir overlays)) 'ir:cvir-error path)))
      (is (fails "scenes[0].overlays[0].start.at_word"
                 "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"ninety\"}}"))
      (is (fails "scenes[0].overlays[0].start.at_word"
                 "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"then\",\"occurrence\":2}}"))
      (is (fails "scenes[0].overlays[0].start.segment"
                 "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"then\",\"segment\":\"N3\"}}"))
      (is (fails "scenes[0].overlays[0].start.offset"
                 "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"insert\",\"offset\":-2}}"))
      (is (fails "scenes[0].overlays[0].nodes[1].at"
                 "{\"kind\":\"tree\",\"start\":{\"at_word\":\"thirty\"},\"nodes\":[{\"id\":1},{\"id\":2,\"parent\":1,\"side\":\"left\",\"at\":{\"at_word\":\"fifty\"}}]}"))
      (is (fails "scenes[0].overlays[0].start.edge"
                 "{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"then\",\"edge\":\"middle\"}}"))
      (is (signals-at (lambda ()
                        (write-test-wav dir "take.wav" 1)
                        (with-fake-narration (dir)
                          (build-json dir (doc "{\"narration\":\"N3\",\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"hello\"}}]}"
                                               :narration "{\"voice\":{\"engine\":\"file\"},\"segments\":[{\"id\":\"N3\",\"audio\":\"take.wav\"}]}"))))
                      'ir:cvir-error "scenes[0].overlays[0].start")
          "a recording has no word timings")
      (is (signals-at (lambda ()
                        (with-fake-narration (dir)
                          (build-json dir (doc "{\"duration\":2,\"overlays\":[{\"kind\":\"text\",\"text\":\"a\",\"start\":{\"at_word\":\"hello\"}}]}"))))
                      'ir:cvir-error "scenes[0].overlays[0].start")
          "a scene without narration"))))
