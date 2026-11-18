;;;; core.lisp --- the typed core: resolved scenes in, a placed timeline out. Coalton, no IO.
;;;;
;;;; The CL shell (tscproj.lisp) resolves the IR before calling this module: every duration is
;;;; already a whole number of frames, every shot already knows its sourceBin id and the
;;;; pixel size of its source, every overlay knows its box. What is left is arithmetic: where
;;;; each clip and overlay starts, how long it lasts in ticks, which track it goes on, which id
;;;; it gets, how large a shot is drawn, where an anchored overlay sits, and which clip edges
;;;; carry transitions. That arithmetic lives here, in types.
;;;;
;;;; Tracks, from the bottom: the narration on track 0 when there is any; then the shots back to
;;;; back; then the overlays, each taking the lowest overlay track that is free for its whole
;;;; time, so overlays that do not overlap share a track; then the music. Ids are dense and
;;;; follow Camtasia's own numbering, which walks the tracks in that order, each in time order.
;;;;
;;;; Boundary rule (Ouranos docs/coalton-patterns.md section 7): the CL shell never builds or
;;;; inspects these types itself. It calls the MAKE-* functions and the accessors, which take
;;;; and return Integer, F64, String, Boolean and List only.

(cl:in-package #:theia/core)

(named-readtables:in-readtable coalton:coalton)

(coalton-toplevel

  ;; ------------------------------------------------------------------------------------------
  ;; Framing and anchors

  ;; How a shot's source is sized onto the canvas. FitFrame shows all of it (letter- or
  ;; pillar-boxed), FillFrame covers the canvas (cropping), NativeSize draws it at its own
  ;; pixel size, MatchWidth and MatchHeight make one side equal the canvas, and CustomScale
  ;; is a scale given directly, relative to the source's own pixels.
  (define-type Framing
    FitFrame
    FillFrame
    NativeSize
    MatchWidth
    MatchHeight
    (CustomScale F64))

  (declare framing-from (String * F64 -> Framing))
  (define (framing-from kind scale)
    "The Framing named KIND: fit, fill, native, width, height or custom. SCALE is used only by
custom. The shell maps the IR's framing keywords onto exactly these six names, so the last
branch is only ever reached with custom."
    (cond
      ((== kind "fit") FitFrame)
      ((== kind "fill") FillFrame)
      ((== kind "native") NativeSize)
      ((== kind "width") MatchWidth)
      ((== kind "height") MatchHeight)
      (True (CustomScale scale))))

  (declare framing-scale (Framing * Integer * Integer * Integer * Integer -> F64))
  (define (framing-scale framing width height canvas-width canvas-height)
    "The uniform scale that draws a WIDTH x HEIGHT source on a CANVAS-WIDTH x CANVAS-HEIGHT
canvas as FRAMING asks. Each ratio is one IEEE division of two exact integers, so it is the
correctly rounded value of the exact fraction."
    (let ((sx (/ (fromInt canvas-width) (fromInt width)))
          (sy (/ (fromInt canvas-height) (fromInt height))))
      (match framing
        ((FitFrame) (min sx sy))
        ((FillFrame) (max sx sy))
        ((NativeSize) 1.0d0)
        ((MatchWidth) sx)
        ((MatchHeight) sy)
        ((CustomScale s) s))))

  (declare anchor-margin (Integer -> F64))
  (define (anchor-margin canvas-height)
    "The space kept between an anchored box and the canvas edge: 5% of the canvas height,
computed as a division by 20 so that a whole-pixel result is exact."
    (/ (fromInt canvas-height) 20.0d0))

  (declare anchor-x (String * Integer * Integer * F64 -> F64))
  (define (anchor-x anchor canvas-width canvas-height box-width)
    "The x offset from canvas centre (+x right) of a BOX-WIDTH wide box at the named ANCHOR.
Anchors with left in their name sit against the left margin, with right against the right
margin, and the rest are centred."
    (let ((edge (- (- (/ (fromInt canvas-width) 2.0d0) (anchor-margin canvas-height))
                   (/ box-width 2.0d0))))
      (cond
        ((or (== anchor "left") (or (== anchor "top-left") (== anchor "bottom-left")))
         (negate edge))
        ((or (== anchor "right") (or (== anchor "top-right") (== anchor "bottom-right")))
         edge)
        (True 0.0d0))))

  (declare anchor-y (String * Integer * F64 -> F64))
  (define (anchor-y anchor canvas-height box-height)
    "The y offset from canvas centre (+y up) of a BOX-HEIGHT tall box at the named ANCHOR.
upper-third and lower-third centre the box in the top or bottom third of the canvas; anchors
with top or bottom in their name sit against that margin."
    (let ((h (fromInt canvas-height))
          (edge (- (- (/ (fromInt canvas-height) 2.0d0) (anchor-margin canvas-height))
                   (/ box-height 2.0d0))))
      (cond
        ((== anchor "upper-third") (/ h 3.0d0))
        ((== anchor "lower-third") (negate (/ h 3.0d0)))
        ((or (== anchor "top") (or (== anchor "top-left") (== anchor "top-right"))) edge)
        ((or (== anchor "bottom") (or (== anchor "bottom-left") (== anchor "bottom-right")))
         (negate edge))
        (True 0.0d0))))

  ;; ------------------------------------------------------------------------------------------
  ;; Canvas and time

  ;; The project canvas: width and height in pixels, and frames per second. The shell only
  ;; passes a frame rate that divides the edit rate exactly.
  (define-type Canvas
    (Canvas Integer Integer Integer))

  (declare make-canvas (Integer * Integer * Integer -> Canvas))
  (define (make-canvas width height fps) (Canvas width height fps))

  (declare canvas-width (Canvas -> Integer))
  (define (canvas-width c) (match c ((Canvas w _ _) w)))

  (declare canvas-height (Canvas -> Integer))
  (define (canvas-height c) (match c ((Canvas _ h _) h)))

  (declare canvas-fps (Canvas -> Integer))
  (define (canvas-fps c) (match c ((Canvas _ _ f) f)))

  (declare ticks-per-frame (Integer -> Integer))
  (define (ticks-per-frame fps)
    "Ticks in one frame at FPS. Camtasia's edit rate is 705,600,000 ticks per second, which
every supported frame rate divides exactly (the shell checks FPS with tm:supported-fps-p)."
    (lisp (-> Integer) (fps) (cl:values (cl:floor 705600000 fps))))

  (declare frame-ticks (Canvas * Integer -> Integer))
  (define (frame-ticks canvas frames) (* frames (ticks-per-frame (canvas-fps canvas))))

  ;; ------------------------------------------------------------------------------------------
  ;; Transitions

  ;; A transition at a clip edge, or none. Transition holds Camtasia's internal name and the
  ;; length in whole frames.
  (define-type Transition
    NoTransition
    (Transition String Integer))

  (declare make-transition (String * Integer -> Transition))
  (define (make-transition name frames)
    "The transition NAME lasting FRAMES; the empty name means none (a cut)."
    (if (== name "") NoTransition (Transition name frames)))

  (declare transition-set? (Transition -> Boolean))
  (define (transition-set? tr)
    (match tr
      ((NoTransition) False)
      ((Transition _ _) True)))

  ;; ------------------------------------------------------------------------------------------
  ;; Resolved input

  ;; How long a shot lasts: a fixed number of frames, or an automatic share, in proportion to a
  ;; weight, of the time its scene has left after the fixed shots.
  (define-type ShotLength
    (FixedLength Integer)
    (AutoLength F64))

  (declare make-fixed-length (Integer -> ShotLength))
  (define (make-fixed-length frames) (FixedLength frames))

  (declare make-auto-length (F64 -> ShotLength))
  (define (make-auto-length weight) (AutoLength weight))

  ;; One shot after resolution. TAG is the shell's own number for it, handed back on the placed
  ;; clip. SOURCE is the sourceBin id of its media, WIDTH and HEIGHT the media's pixel size.
  ;; X and Y are its offset from the canvas centre in pixels (+x right, +y up). MEDIA-START is
  ;; how many frames into the media it starts (0 for a still). LINKED is true for a video whose
  ;; sound is kept: Camtasia writes that as a UnifiedMedia, a wrapper holding a video clip and
  ;; an audio clip, which takes three ids.
  (define-struct ResolvedShot
    (rs-tag Integer)
    (rs-source Integer)
    (rs-width Integer)
    (rs-height Integer)
    (rs-length ShotLength)
    (rs-framing Framing)
    (rs-x F64)
    (rs-y F64)
    (rs-in Transition)
    (rs-out Transition)
    (rs-media-start Integer)
    (rs-linked Boolean))

  (declare make-shot (Integer * Integer * Integer * Integer * ShotLength * Framing * F64 * F64
                      * Transition * Transition * Integer * Boolean -> ResolvedShot))
  (define (make-shot tag source-id width height length framing x y tr-in tr-out media-start linked)
    (ResolvedShot tag source-id width height length framing x y tr-in tr-out media-start linked))

  ;; One overlay after resolution. TAG is the shell's own number for it, handed back on the
  ;; placed overlay so the shell can find the text and style again. START is frames after its
  ;; scene starts. FRAMES is its length, unless UNTIL-END, in which case it lasts until the
  ;; scene ends. FADE-IN and FADE-OUT are frames, 0 for none. IDS is how many clip ids it
  ;; takes: 1 for a single callout, 1 + n for a Group of n callouts (the group's id first).
  (define-type ResolvedOverlay
    (ResolvedOverlay Integer Integer Integer Boolean Integer Integer Integer))

  (declare make-overlay (Integer * Integer * Integer * Boolean * Integer * Integer * Integer
                         -> ResolvedOverlay))
  (define (make-overlay tag start frames until-end fade-in fade-out ids)
    (ResolvedOverlay tag start frames until-end fade-in fade-out ids))

  ;; One narration segment spoken in a scene: the shell's tag for it and its length in frames
  ;; (the audio's length, rounded down to a whole frame).
  (define-struct ResolvedVoice
    (rv-tag Integer)
    (rv-frames Integer))

  (declare make-voice (Integer * Integer -> ResolvedVoice))
  (define (make-voice tag frames) (ResolvedVoice tag frames))

  ;; One scene after resolution: its shots in order, the fewest frames it lasts (from the IR's
  ;; scene duration; 0 when it has none), the frames of empty timeline after it, the
  ;; transition between shots that do not set their own, its overlays, its narration segments
  ;; (spoken back to back), and the frames before the narration starts and after it ends.
  (define-struct ResolvedScene
    (sc-shots (List ResolvedShot))
    (sc-min Integer)
    (sc-gap Integer)
    (sc-between Transition)
    (sc-overlays (List ResolvedOverlay))
    (sc-voices (List ResolvedVoice))
    (sc-lead Integer)
    (sc-pad Integer))

  (declare make-scene ((List ResolvedShot) * Integer * Integer * Transition
                       * (List ResolvedOverlay) * (List ResolvedVoice) * Integer * Integer
                       -> ResolvedScene))
  (define (make-scene shots min-frames gap-frames between overlays voices lead pad)
    (ResolvedScene shots min-frames gap-frames between overlays voices lead pad))

  ;; One music bed: the shell's tag, its start frame on the timeline, its end frame (-1 for the
  ;; end of the video), how many frames into the media it starts, and how many frames of media
  ;; there are after that.
  (define-struct ResolvedMusic
    (rm-tag Integer)
    (rm-start Integer)
    (rm-end Integer)
    (rm-in Integer)
    (rm-available Integer))

  (declare make-music (Integer * Integer * Integer * Integer * Integer -> ResolvedMusic))
  (define (make-music tag start end media-in available)
    (ResolvedMusic tag start end media-in available))

  ;; ------------------------------------------------------------------------------------------
  ;; Scene lengths and automatic shot lengths

  (declare item-count ((List :a) -> Integer))
  (define (item-count xs) (fold (fn (n _x) (+ n 1)) 0 xs))

  (declare round-to-integer (F64 -> Integer))
  (define (round-to-integer x) (lisp (-> Integer) (x) (cl:values (cl:round x))))

  (declare fixed-frames (ResolvedShot -> Integer))
  (define (fixed-frames shot)
    (match (.rs-length shot)
      ((FixedLength n) n)
      ((AutoLength _) 0)))

  (declare auto-weight (ResolvedShot -> F64))
  (define (auto-weight shot)
    (match (.rs-length shot)
      ((FixedLength _) 0.0d0)
      ((AutoLength w) w)))

  (declare narration-frames (ResolvedScene -> Integer))
  (define (narration-frames scene)
    "Frames from SCENE's start to the end of its pad after the narration; 0 when it has no
narration."
    (if (lst:null? (.sc-voices scene))
        0
        (+ (.sc-lead scene)
           (+ (fold + 0 (map (fn (v) (.rv-frames v)) (.sc-voices scene))) (.sc-pad scene)))))

  (declare scene-frames (ResolvedScene -> Integer))
  (define (scene-frames scene)
    "How many frames SCENE occupies before its gap: the longest of its fixed shots back to
back, its minimum length, and its narration with lead-in and pad."
    (max (fold + 0 (map fixed-frames (.sc-shots scene)))
         (max (.sc-min scene) (narration-frames scene))))

  (declare split-auto ((List ResolvedShot) * Integer * F64 * F64 * Integer -> (List Integer)))
  (define (split-auto shots spare total so-far given)
    "The frames of each of SHOTS. Fixed shots keep theirs; automatic shots share SPARE frames in
proportion to their weights (TOTAL is the sum of the weights). SO-FAR is the weight of the
automatic shots already passed and GIVEN the frames they got: each one ends at the rounded
share of everything up to it, so the shares always add up to exactly SPARE."
    (match shots
      ((Nil) Nil)
      ((Cons shot rest)
       (match (.rs-length shot)
         ((FixedLength n) (Cons n (split-auto rest spare total so-far given)))
         ((AutoLength w)
          (let ((upto (+ so-far w))
                (end (round-to-integer (/ (* (fromInt spare) upto) total))))
            (Cons (- end given) (split-auto rest spare total upto end))))))))

  (declare shot-frames-list (ResolvedScene -> (List Integer)))
  (define (shot-frames-list scene)
    "The frames of each of SCENE's shots, in order. An automatic shot can get 0 frames when its
scene has no time left; the shell reports that as an error."
    (let ((shots (.sc-shots scene)))
      (split-auto shots
                  (- (scene-frames scene) (fold + 0 (map fixed-frames shots)))
                  (fold + 0.0d0 (map auto-weight shots))
                  0.0d0
                  0)))

  (declare scene-starts ((List ResolvedScene) * Integer -> (List Integer)))
  (define (scene-starts scenes start)
    "The start frame of each of SCENES, the first at START: each scene, then its gap."
    (match scenes
      ((Nil) Nil)
      ((Cons scene rest)
       (Cons start (scene-starts rest (+ start (+ (scene-frames scene) (.sc-gap scene))))))))

  (declare total-frames ((List ResolvedScene) -> Integer))
  (define (total-frames scenes)
    "The length of the video in frames: every scene and every gap, the last one included."
    (fold + 0 (map (fn (s) (+ (scene-frames s) (.sc-gap s))) scenes)))

  ;; ------------------------------------------------------------------------------------------
  ;; Placed output

  ;; A shot placed on the timeline: its id (the UnifiedMedia wrapper's id when LINKED; its
  ;; video and audio clips take the next two), the shell's tag, the sourceBin id it shows, its
  ;; track, its start and duration in ticks, the scale it is drawn at, its offset from the
  ;; canvas centre, and its start in the media in ticks.
  (define-struct PlacedClip
    (pc-id Integer)
    (pc-tag Integer)
    (pc-source Integer)
    (pc-track Integer)
    (pc-start Integer)
    (pc-duration Integer)
    (pc-scale F64)
    (pc-x F64)
    (pc-y F64)
    (pc-media-start Integer)
    (pc-linked Boolean))

  (declare clip-id (PlacedClip -> Integer))
  (define (clip-id c) (.pc-id c))

  (declare clip-tag (PlacedClip -> Integer))
  (define (clip-tag c) (.pc-tag c))

  (declare clip-source-id (PlacedClip -> Integer))
  (define (clip-source-id c) (.pc-source c))

  (declare clip-track (PlacedClip -> Integer))
  (define (clip-track c) (.pc-track c))

  (declare clip-start (PlacedClip -> Integer))
  (define (clip-start c) (.pc-start c))

  (declare clip-duration (PlacedClip -> Integer))
  (define (clip-duration c) (.pc-duration c))

  (declare clip-scale (PlacedClip -> F64))
  (define (clip-scale c) (.pc-scale c))

  (declare clip-x (PlacedClip -> F64))
  (define (clip-x c) (.pc-x c))

  (declare clip-y (PlacedClip -> F64))
  (define (clip-y c) (.pc-y c))

  (declare clip-media-start (PlacedClip -> Integer))
  (define (clip-media-start c) (.pc-media-start c))

  (declare clip-linked (PlacedClip -> Boolean))
  (define (clip-linked c) (.pc-linked c))

  ;; An overlay placed on the timeline: the shell's tag, its track, its id, and its start and
  ;; duration in ticks. A duration of 0 or less means an overlay that starts after its scene
  ;; has ended; the shell reports that as an error.
  (define-type PlacedOverlay
    (PlacedOverlay Integer Integer Integer Integer Integer))

  (declare overlay-tag (PlacedOverlay -> Integer))
  (define (overlay-tag o) (match o ((PlacedOverlay tag _ _ _ _) tag)))

  (declare overlay-track (PlacedOverlay -> Integer))
  (define (overlay-track o) (match o ((PlacedOverlay _ tr _ _ _) tr)))

  (declare overlay-id (PlacedOverlay -> Integer))
  (define (overlay-id o) (match o ((PlacedOverlay _ _ id _ _) id)))

  (declare overlay-start (PlacedOverlay -> Integer))
  (define (overlay-start o) (match o ((PlacedOverlay _ _ _ start _) start)))

  (declare overlay-duration (PlacedOverlay -> Integer))
  (define (overlay-duration o) (match o ((PlacedOverlay _ _ _ _ d) d)))

  ;; An audio clip placed on the timeline: the shell's tag, its kind ("narration" or "music"),
  ;; its track, its id, and its start, duration and start in the media in ticks.
  (define-struct PlacedAudio
    (pa-tag Integer)
    (pa-kind String)
    (pa-track Integer)
    (pa-id Integer)
    (pa-start Integer)
    (pa-duration Integer)
    (pa-media-start Integer))

  (declare audio-tag (PlacedAudio -> Integer))
  (define (audio-tag a) (.pa-tag a))

  (declare audio-kind (PlacedAudio -> String))
  (define (audio-kind a) (.pa-kind a))

  (declare audio-track (PlacedAudio -> Integer))
  (define (audio-track a) (.pa-track a))

  (declare audio-id (PlacedAudio -> Integer))
  (define (audio-id a) (.pa-id a))

  (declare audio-start (PlacedAudio -> Integer))
  (define (audio-start a) (.pa-start a))

  (declare audio-duration (PlacedAudio -> Integer))
  (define (audio-duration a) (.pa-duration a))

  (declare audio-media-start (PlacedAudio -> Integer))
  (define (audio-media-start a) (.pa-media-start a))

  ;; A transition placed on a track: the track, Camtasia's name for it, its length in ticks,
  ;; and the ids of the clips on its left and right. 0 means no clip on that side: a
  ;; transition with only a right clip fades that clip in, one with only a left clip fades it
  ;; out, and one with both is a transition across the cut between them.
  (define-type PlacedTransition
    (PlacedTransition Integer String Integer Integer Integer))

  (declare transition-track (PlacedTransition -> Integer))
  (define (transition-track tr) (match tr ((PlacedTransition tr _ _ _ _) tr)))

  (declare transition-name (PlacedTransition -> String))
  (define (transition-name tr) (match tr ((PlacedTransition _ n _ _ _) n)))

  (declare transition-ticks (PlacedTransition -> Integer))
  (define (transition-ticks tr) (match tr ((PlacedTransition _ _ d _ _) d)))

  (declare transition-left (PlacedTransition -> Integer))
  (define (transition-left tr) (match tr ((PlacedTransition _ _ _ l _) l)))

  (declare transition-right (PlacedTransition -> Integer))
  (define (transition-right tr) (match tr ((PlacedTransition _ _ _ _ r) r)))

  ;; The whole placed timeline, as PLAN returns it.
  (define-struct Timeline
    (tl-clips (List PlacedClip))
    (tl-overlays (List PlacedOverlay))
    (tl-transitions (List PlacedTransition))
    (tl-audio (List PlacedAudio))
    (tl-tracks Integer))

  (declare plan-clips (Timeline -> (List PlacedClip)))
  (define (plan-clips p) (.tl-clips p))

  (declare plan-overlays (Timeline -> (List PlacedOverlay)))
  (define (plan-overlays p) (.tl-overlays p))

  (declare plan-transitions (Timeline -> (List PlacedTransition)))
  (define (plan-transitions p) (.tl-transitions p))

  (declare plan-audio (Timeline -> (List PlacedAudio)))
  (define (plan-audio p) (.tl-audio p))

  (declare plan-track-count (Timeline -> Integer))
  (define (plan-track-count p)
    "How many tracks the plan uses. The shots' track always exists, even when it is empty."
    (.tl-tracks p))

  ;; ------------------------------------------------------------------------------------------
  ;; Shots and their transitions

  ;; A shot with its place in frames: the shot, its length and its start.
  (define-struct Slot
    (sl-shot ResolvedShot)
    (sl-frames Integer)
    (sl-start Integer))

  (declare slots-from ((List ResolvedShot) * (List Integer) * Integer -> (List Slot)))
  (define (slots-from shots frames start)
    (match (Tuple shots frames)
      ((Tuple (Cons shot more) (Cons n ns)) (Cons (Slot shot n start) (slots-from more ns (+ start n))))
      (_ Nil)))

  (declare id-width (ResolvedShot -> Integer))
  (define (id-width shot)
    "How many ids SHOT takes: three for a UnifiedMedia (wrapper, video, audio), else one."
    (if (.rs-linked shot) 3 1))

  (declare slots-width ((List Slot) -> Integer))
  (define (slots-width slots) (fold + 0 (map (fn (s) (id-width (.sl-shot s))) slots)))

  (declare number-slots ((List Slot) * Integer -> (List (Tuple Slot Integer))))
  (define (number-slots slots id)
    (match slots
      ((Nil) Nil)
      ((Cons s rest) (Cons (Tuple s id) (number-slots rest (+ id (id-width (.sl-shot s))))))))

  (declare number-scenes ((List (Tuple ResolvedScene (List Slot))) * Integer
                          -> (List (Tuple ResolvedScene (List (Tuple Slot Integer))))))
  (define (number-scenes scenes id)
    "Each scene's slots with their ids, counting up from ID across the scenes."
    (match scenes
      ((Nil) Nil)
      ((Cons (Tuple scene slots) rest)
       (Cons (Tuple scene (number-slots slots id))
             (number-scenes rest (+ id (slots-width slots)))))))

  (declare place-slot (Canvas * Integer * (Tuple Slot Integer) -> PlacedClip))
  (define (place-slot canvas track pair)
    (match pair
      ((Tuple s id)
       (let ((shot (.sl-shot s)))
         (PlacedClip id (.rs-tag shot) (.rs-source shot) track
                     (frame-ticks canvas (.sl-start s))
                     (frame-ticks canvas (.sl-frames s))
                     (framing-scale (.rs-framing shot) (.rs-width shot) (.rs-height shot)
                                    (canvas-width canvas) (canvas-height canvas))
                     (.rs-x shot)
                     (.rs-y shot)
                     (frame-ticks canvas (.rs-media-start shot))
                     (.rs-linked shot))))))

  (declare edge (Canvas * Integer * Transition * Integer * Integer -> (List PlacedTransition)))
  (define (edge canvas track tr left right)
    "TR between clip ids LEFT and RIGHT (0 for none) on TRACK, as a list of zero or one."
    (match tr
      ((NoTransition) Nil)
      ((Transition name frames)
       (make-list (PlacedTransition track name (frame-ticks canvas frames) left right)))))

  (declare slot-transitions (Canvas * Integer * Transition * (List (Tuple Slot Integer))
                             -> (List PlacedTransition)))
  (define (slot-transitions canvas track between pairs)
    "The transitions of a scene's numbered shots, in clip order: a shot's transition in, its
transition out, then the transition across the cut to the next shot. BETWEEN is used for a cut
only when neither shot at it sets its own transition there."
    (match pairs
      ((Nil) Nil)
      ((Cons (Tuple s id) rest)
       (let ((shot (.sl-shot s))
             (own (lst:append (edge canvas track (.rs-in shot) 0 id)
                              (edge canvas track (.rs-out shot) id 0)))
             (across (match rest
                       ((Nil) Nil)
                       ((Cons (Tuple following following-id) _)
                        (if (or (transition-set? (.rs-out shot))
                                (transition-set? (.rs-in (.sl-shot following))))
                            Nil
                            (edge canvas track between id following-id))))))
         (lst:append own (lst:append across (slot-transitions canvas track between rest)))))))

  ;; ------------------------------------------------------------------------------------------
  ;; Audio: narration and music

  ;; An audio item with its place in frames: tag, start, length, and start in the media.
  (define-struct Span
    (sp-tag Integer)
    (sp-start Integer)
    (sp-frames Integer)
    (sp-media Integer))

  (declare voices-from ((List ResolvedVoice) * Integer -> (List Span)))
  (define (voices-from voices at)
    (match voices
      ((Nil) Nil)
      ((Cons v rest)
       (Cons (Span (.rv-tag v) at (.rv-frames v) 0) (voices-from rest (+ at (.rv-frames v)))))))

  (declare music-span (Integer * ResolvedMusic -> Span))
  (define (music-span total m)
    "M placed in a video of TOTAL frames: from its start to its end or the video's end, but no
longer than its media lasts."
    (let ((end (if (< (.rm-end m) 0) total (.rm-end m))))
      (Span (.rm-tag m) (.rm-start m) (min (- end (.rm-start m)) (.rm-available m)) (.rm-in m))))

  (declare insert-span (Span * (List Span) -> (List Span)))
  (define (insert-span item sorted)
    "ITEM inserted into SORTED after every span that starts no later, so the sort is stable."
    (match sorted
      ((Nil) (make-list item))
      ((Cons head rest)
       (if (< (.sp-start item) (.sp-start head))
           (Cons item sorted)
           (Cons head (insert-span item rest))))))

  (declare number-spans (Canvas * String * Integer * (List Span) * Integer -> (List PlacedAudio)))
  (define (number-spans canvas kind track spans id)
    (match spans
      ((Nil) Nil)
      ((Cons s rest)
       (Cons (PlacedAudio (.sp-tag s) kind track id
                          (frame-ticks canvas (.sp-start s))
                          (frame-ticks canvas (.sp-frames s))
                          (frame-ticks canvas (.sp-media s)))
             (number-spans canvas kind track rest (+ id 1))))))

  ;; ------------------------------------------------------------------------------------------
  ;; Overlays: timing, track packing, ids and fades

  ;; An overlay with its absolute frames worked out: tag, start frame, length in frames, and
  ;; its fades in frames, and how many ids it takes.
  (define-type Timed
    (Timed Integer Integer Integer Integer Integer Integer))

  (declare timed-start (Timed -> Integer))
  (define (timed-start x) (match x ((Timed _ s _ _ _ _) s)))

  (declare timed-end (Timed -> Integer))
  (define (timed-end x) (match x ((Timed _ s n _ _ _) (+ s n))))

  (declare timed-ids (Timed -> Integer))
  (define (timed-ids x) (match x ((Timed _ _ _ _ _ ids) ids)))

  (declare ids-of ((List Timed) -> Integer))
  (define (ids-of items) (fold + 0 (map timed-ids items)))

  (declare time-overlays ((List (Tuple ResolvedScene Integer)) -> (List Timed)))
  (define (time-overlays scenes)
    "Every overlay of SCENES (each with its start frame) with its start and length in absolute
frames, in document order."
    (lst:concatMap
     (fn (pair)
       (match pair
         ((Tuple scene start-frame)
          (let ((scene-length (scene-frames scene)))
            (map (fn (o)
                   (match o
                     ((ResolvedOverlay tag start frames until-end fade-in fade-out ids)
                      (Timed tag (+ start-frame start)
                             (if until-end (- scene-length start) frames)
                             fade-in fade-out ids))))
                 (.sc-overlays scene))))))
     scenes))

  (declare insert-by-start (Timed * (List Timed) -> (List Timed)))
  (define (insert-by-start item sorted)
    "ITEM inserted into SORTED after every element that starts no later, so the sort is stable."
    (match sorted
      ((Nil) (make-list item))
      ((Cons head rest)
       (if (< (timed-start item) (timed-start head))
           (Cons item sorted)
           (Cons head (insert-by-start item rest))))))

  (declare sort-by-start ((List Timed) -> (List Timed)))
  (define (sort-by-start items)
    (fold (fn (sorted item) (insert-by-start item sorted)) Nil items))

  (declare free-track ((List Integer) * Integer * Integer -> Integer))
  (define (free-track ends start track)
    "The first track, counting from TRACK, whose last overlay ends by START. ENDS holds the end
frame of each track in use, track TRACK first; a track past the end of ENDS is free."
    (match ends
      ((Nil) track)
      ((Cons end rest)
       (if (<= end start) track (free-track rest start (+ track 1))))))

  (declare set-end ((List Integer) * Integer * Integer -> (List Integer)))
  (define (set-end ends index end)
    "ENDS with element INDEX set to END, growing the list by one when INDEX is its length."
    (match ends
      ((Nil) (make-list end))
      ((Cons head rest)
       (if (== index 0)
           (Cons end rest)
           (Cons head (set-end rest (- index 1) end))))))

  (declare assign-tracks ((List Timed) * (List Integer) -> (List (Tuple Integer Timed))))
  (define (assign-tracks items ends)
    "Each of ITEMS (sorted by start) with its overlay track number, counted from 1."
    (match items
      ((Nil) Nil)
      ((Cons item rest)
       (let ((index (free-track ends (timed-start item) 0)))
         (Cons (Tuple (+ index 1) item)
               (assign-tracks rest (set-end ends index (timed-end item))))))))

  (declare on-track (Integer * (List (Tuple Integer Timed)) -> (List Timed)))
  (define (on-track track assigned)
    (map snd (lst:filter (fn (pair) (== (fst pair) track)) assigned)))

  (declare number-tracks (Canvas * Integer * (List (Tuple Integer Timed)) * Integer * Integer
                          * Integer -> (Tuple (List PlacedOverlay) (List PlacedTransition))))
  (define (number-tracks canvas base assigned track last-track id)
    "The overlays of overlay tracks TRACK..LAST-TRACK, which sit on timeline track BASE + n,
numbered from ID in track order, and their fades."
    (if (> track last-track)
        (Tuple Nil Nil)
        (let ((items (on-track track assigned))
              (placed (number-items canvas (+ base track) items id))
              (rest (number-tracks canvas base assigned (+ track 1) last-track
                                   (+ id (ids-of items)))))
          (Tuple (lst:append (fst placed) (fst rest))
                 (lst:append (snd placed) (snd rest))))))

  (declare number-items (Canvas * Integer * (List Timed) * Integer
                         -> (Tuple (List PlacedOverlay) (List PlacedTransition))))
  (define (number-items canvas track items id)
    (match items
      ((Nil) (Tuple Nil Nil))
      ((Cons item rest)
       (match item
         ((Timed tag start frames fade-in fade-out ids)
          (let ((overlay (PlacedOverlay tag track id (frame-ticks canvas start)
                                        (frame-ticks canvas frames)))
                (fades (lst:append (edge canvas track (make-transition (fade-name fade-in) fade-in)
                                         0 id)
                                   (edge canvas track (make-transition (fade-name fade-out)
                                                                       fade-out)
                                         id 0)))
                (more (number-items canvas track rest (+ id ids))))
            (Tuple (Cons overlay (fst more))
                   (lst:append fades (snd more)))))))))

  (declare fade-name (Integer -> String))
  (define (fade-name frames)
    "Camtasia's plain Fade for an overlay fade of FRAMES, or no transition when FRAMES is 0."
    (if (> frames 0) "Fade" ""))

  ;; ------------------------------------------------------------------------------------------
  ;; Tree layout
  ;;
  ;; A binary tree given as, for each node in order, its parent's index (-1 for the root,
  ;; which is node 0) and its side (0 left, 1 right). Each node's column is its place in an
  ;; in-order walk and its row is its depth, so a left child is always left of its parent, a
  ;; right child right of it, and no two nodes share a column: the layout never overlaps, and a
  ;; node keeps its place while the rest of the tree appears around it.

  (declare child-of ((List (Tuple Integer (Tuple Integer Integer))) * Integer * Integer
                     -> (Optional Integer)))
  (define (child-of nodes parent side)
    (map fst (lst:find (fn (node) (== (snd node) (Tuple parent side))) nodes)))

  (declare in-order ((List (Tuple Integer (Tuple Integer Integer))) * Integer -> (List Integer)))
  (define (in-order nodes node)
    "The indices of NODE's subtree, left to right."
    (let ((walk (fn (side)
                  (match (child-of nodes node side)
                    ((Some child) (in-order nodes child))
                    ((None) Nil)))))
      (lst:append (walk 0) (Cons node (walk 1)))))

  (declare index-of (Integer * (List Integer) * Integer -> Integer))
  (define (index-of x xs i)
    (match xs
      ((Nil) -1)
      ((Cons y rest) (if (== x y) i (index-of x rest (+ i 1))))))

  (declare element-at (Integer * (List Integer) -> Integer))
  (define (element-at i xs)
    "Element I of XS, or -1 past its end."
    (match xs
      ((Nil) -1)
      ((Cons x rest) (if (== i 0) x (element-at (- i 1) rest)))))

  (declare depth-of ((List Integer) * Integer -> Integer))
  (define (depth-of parents node)
    (let ((parent (element-at node parents)))
      (if (< parent 0) 0 (+ 1 (depth-of parents parent)))))

  (declare indices-from (Integer * (List :a) -> (List Integer)))
  (define (indices-from i xs)
    (match xs
      ((Nil) Nil)
      ((Cons _ rest) (Cons i (indices-from (+ i 1) rest)))))

  (declare indices ((List :a) -> (List Integer)))
  (define (indices xs)
    "0, 1, ... one for each element of XS."
    (indices-from 0 xs))

  (declare numbered ((List Integer) * (List Integer) -> (List (Tuple Integer (Tuple Integer Integer)))))
  (define (numbered parents sides)
    (lst:zip (indices parents) (lst:zip parents sides)))

  (declare tree-columns ((List Integer) * (List Integer) -> (List Integer)))
  (define (tree-columns parents sides)
    "For each node, its column (0 at the left) and then its row (0 at the top), flattened:
column 0, row 0, column 1, row 1, ... PARENTS and SIDES are as described above."
    (let ((order (in-order (numbered parents sides) 0)))
      (lst:concatMap (fn (i) (make-list (index-of i order 0) (depth-of parents i)))
                     (indices parents))))

  (declare spread (Integer * Integer * F64 -> F64))
  (define (spread i n size)
    "Where item I of N evenly spaced items sits across SIZE, from -SIZE/2 to SIZE/2 (0 alone)."
    (if (<= n 1)
        0.0d0
        (/ (* size (fromInt (- (* 2 i) (- n 1)))) (fromInt (* 2 (- n 1))))))

  (declare tree-positions ((List Integer) * (List Integer) * F64 * F64 -> (List F64)))
  (define (tree-positions parents sides width height)
    "For each node, the x and then the y (+y up) of its centre from the centre of a WIDTH by
HEIGHT area, flattened: x0, y0, x1, y1, ... Columns spread evenly across the width, rows down
the height, root at the top."
    (let ((cells (tree-columns parents sides))
          (columns (evens cells))
          (rows (odds cells))
          (n (item-count parents))
          (m (+ 1 (fold max 0 rows))))
      (lst:concatMap (fn (cell)
                       (make-list (spread (fst cell) n width)
                                  (- 0.0d0 (spread (snd cell) m height))))
                     (lst:zip columns rows))))

  (declare evens ((List :a) -> (List :a)))
  (define (evens xs)
    (match xs
      ((Cons x (Cons _ rest)) (Cons x (evens rest)))
      ((Cons x (Nil)) (make-list x))
      ((Nil) Nil)))

  (declare odds ((List :a) -> (List :a)))
  (define (odds xs)
    (match xs
      ((Cons _ rest) (evens rest))
      ((Nil) Nil)))

  ;; ------------------------------------------------------------------------------------------
  ;; The whole plan

  (declare plan (Canvas * (List ResolvedScene) * (List ResolvedMusic) * Integer -> Timeline))
  (define (plan canvas scenes music first-id)
    "Place everything, counting positions in whole frames and converting to ticks per item, so
no rounding error can build up along the timeline. Tracks from the bottom: the narration (only
when there is some), the shots, the overlays (each on the lowest track free for its whole
time), then the music. Ids count up from FIRST-ID walking the tracks in that order, as Camtasia
numbers them, and the transitions sit at their clip edges."
    (let ((placed-scenes (lst:zip scenes (scene-starts scenes 0)))
          (voices (lst:concatMap (fn (pair)
                                   (match pair
                                     ((Tuple scene start)
                                      (voices-from (.sc-voices scene) (+ start (.sc-lead scene))))))
                                 placed-scenes))
          (shot-track (if (lst:null? voices) 0 1))
          (voice-clips (number-spans canvas "narration" 0 voices first-id))
          (shots-id (+ first-id (item-count voices)))
          (numbered (number-scenes (map (fn (pair)
                                          (match pair
                                            ((Tuple scene start)
                                             (Tuple scene (slots-from (.sc-shots scene)
                                                                      (shot-frames-list scene)
                                                                      start)))))
                                        placed-scenes)
                                   shots-id))
          (clips (lst:concatMap (fn (pair) (map (fn (p) (place-slot canvas shot-track p)) (snd pair)))
                                numbered))
          (shot-transitions (lst:concatMap (fn (pair)
                                             (slot-transitions canvas shot-track
                                                               (.sc-between (fst pair)) (snd pair)))
                                           numbered))
          (overlays-id (+ shots-id (fold + 0 (map (fn (pair) (slots-width (map fst (snd pair))))
                                                  numbered))))
          (assigned (assign-tracks (sort-by-start (time-overlays placed-scenes)) Nil))
          (last-overlay-track (fold max 0 (map fst assigned)))
          (overlays (number-tracks canvas shot-track assigned 1 last-overlay-track overlays-id))
          (music-track (+ shot-track (+ last-overlay-track 1)))
          (music-spans (fold (fn (sorted m) (insert-span (music-span (total-frames scenes) m) sorted))
                             Nil music))
          (music-clips (number-spans canvas "music" music-track music-spans
                                     (+ overlays-id (ids-of (map snd assigned))))))
      (Timeline clips
                (fst overlays)
                (lst:append shot-transitions (snd overlays))
                (lst:append voice-clips music-clips)
                (if (lst:null? music) music-track (+ music-track 1))))))
