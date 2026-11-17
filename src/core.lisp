;;;; core.lisp --- the typed core: resolved scenes in, a placed timeline out. Coalton, no IO.
;;;;
;;;; The CL shell (tscproj.lisp) resolves the IR before calling this module: every duration is
;;;; already a whole number of frames, every shot already knows its sourceBin id and the
;;;; pixel size of its source, every overlay knows its box. What is left is arithmetic: where
;;;; each clip and overlay starts, how long it lasts in ticks, which track it goes on, which id
;;;; it gets, how large a shot is drawn, where an anchored overlay sits, and which clip edges
;;;; carry transitions. That arithmetic lives here, in types.
;;;;
;;;; Tracks: track 0 holds the shots back to back. Overlays go on tracks 1, 2, ... : each
;;;; overlay takes the lowest track that is free for its whole time, so overlays that do not
;;;; overlap share a track. Ids are dense and follow Camtasia's own numbering, which walks the
;;;; tracks in order: the shots first, then track 1's overlays in time order, then track 2's.
;;;;
;;;; Boundary rule (Ouranos docs/coalton-patterns.md section 7): the CL shell never builds or
;;;; inspects these types itself. It calls the MAKE-* functions and the accessors, which take
;;;; and return Integer, F64, String, Boolean and List only.

(cl:in-package #:camtasia-toolkit/core)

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

  ;; One shot after resolution: the sourceBin id of its media, the media's pixel width and
  ;; height, its length in whole frames, its framing, its offset from the canvas centre in
  ;; pixels (+x right, +y up), and its transitions in and out.
  (define-type ResolvedShot
    (ResolvedShot Integer Integer Integer Integer Framing F64 F64 Transition Transition))

  (declare make-shot (Integer * Integer * Integer * Integer * Framing * F64 * F64
                      * Transition * Transition -> ResolvedShot))
  (define (make-shot source-id width height frames framing x y tr-in tr-out)
    (ResolvedShot source-id width height frames framing x y tr-in tr-out))

  (declare shot-source-id (ResolvedShot -> Integer))
  (define (shot-source-id s) (match s ((ResolvedShot id _ _ _ _ _ _ _ _) id)))

  (declare shot-width (ResolvedShot -> Integer))
  (define (shot-width s) (match s ((ResolvedShot _ w _ _ _ _ _ _ _) w)))

  (declare shot-height (ResolvedShot -> Integer))
  (define (shot-height s) (match s ((ResolvedShot _ _ h _ _ _ _ _ _) h)))

  (declare shot-frames (ResolvedShot -> Integer))
  (define (shot-frames s) (match s ((ResolvedShot _ _ _ n _ _ _ _ _) n)))

  (declare shot-framing (ResolvedShot -> Framing))
  (define (shot-framing s) (match s ((ResolvedShot _ _ _ _ f _ _ _ _) f)))

  (declare shot-x (ResolvedShot -> F64))
  (define (shot-x s) (match s ((ResolvedShot _ _ _ _ _ x _ _ _) x)))

  (declare shot-y (ResolvedShot -> F64))
  (define (shot-y s) (match s ((ResolvedShot _ _ _ _ _ _ y _ _) y)))

  (declare shot-transition-in (ResolvedShot -> Transition))
  (define (shot-transition-in s) (match s ((ResolvedShot _ _ _ _ _ _ _ tr _) tr)))

  (declare shot-transition-out (ResolvedShot -> Transition))
  (define (shot-transition-out s) (match s ((ResolvedShot _ _ _ _ _ _ _ _ tr) tr)))

  ;; One overlay after resolution. TAG is the shell's own number for it, handed back on the
  ;; placed overlay so the shell can find the text and style again. START is frames after its
  ;; scene starts. FRAMES is its length, unless UNTIL-END, in which case it lasts until the
  ;; scene ends. FADE-IN and FADE-OUT are frames, 0 for none.
  (define-type ResolvedOverlay
    (ResolvedOverlay Integer Integer Integer Boolean Integer Integer))

  (declare make-overlay (Integer * Integer * Integer * Boolean * Integer * Integer
                         -> ResolvedOverlay))
  (define (make-overlay tag start frames until-end fade-in fade-out)
    (ResolvedOverlay tag start frames until-end fade-in fade-out))

  ;; One scene after resolution: its shots in order, the fewest frames it lasts (from the IR's
  ;; scene duration; 0 when it has none), the frames of empty timeline after it, the
  ;; transition between shots that do not set their own, and its overlays.
  (define-type ResolvedScene
    (ResolvedScene (List ResolvedShot) Integer Integer Transition (List ResolvedOverlay)))

  (declare make-scene ((List ResolvedShot) * Integer * Integer * Transition
                       * (List ResolvedOverlay) -> ResolvedScene))
  (define (make-scene shots min-frames gap-frames between overlays)
    (ResolvedScene shots min-frames gap-frames between overlays))

  (declare scene-shots (ResolvedScene -> (List ResolvedShot)))
  (define (scene-shots s) (match s ((ResolvedScene shots _ _ _ _) shots)))

  (declare scene-min-frames (ResolvedScene -> Integer))
  (define (scene-min-frames s) (match s ((ResolvedScene _ n _ _ _) n)))

  (declare scene-gap-frames (ResolvedScene -> Integer))
  (define (scene-gap-frames s) (match s ((ResolvedScene _ _ g _ _) g)))

  (declare scene-between (ResolvedScene -> Transition))
  (define (scene-between s) (match s ((ResolvedScene _ _ _ tr _) tr)))

  (declare scene-overlays (ResolvedScene -> (List ResolvedOverlay)))
  (define (scene-overlays s) (match s ((ResolvedScene _ _ _ _ os) os)))

  (declare scene-frames (ResolvedScene -> Integer))
  (define (scene-frames scene)
    "How many frames SCENE occupies before its gap: its shots back to back, or its minimum
length when that is longer."
    (max (fold + 0 (map shot-frames (scene-shots scene))) (scene-min-frames scene)))

  ;; ------------------------------------------------------------------------------------------
  ;; Placed output

  ;; A shot placed on track 0: its id, the sourceBin id it shows, its start and duration in
  ;; ticks, the scale it is drawn at, and its offset from the canvas centre.
  (define-type PlacedClip
    (PlacedClip Integer Integer Integer Integer F64 F64 F64))

  (declare clip-id (PlacedClip -> Integer))
  (define (clip-id c) (match c ((PlacedClip id _ _ _ _ _ _) id)))

  (declare clip-source-id (PlacedClip -> Integer))
  (define (clip-source-id c) (match c ((PlacedClip _ s _ _ _ _ _) s)))

  (declare clip-start (PlacedClip -> Integer))
  (define (clip-start c) (match c ((PlacedClip _ _ start _ _ _ _) start)))

  (declare clip-duration (PlacedClip -> Integer))
  (define (clip-duration c) (match c ((PlacedClip _ _ _ d _ _ _) d)))

  (declare clip-scale (PlacedClip -> F64))
  (define (clip-scale c) (match c ((PlacedClip _ _ _ _ s _ _) s)))

  (declare clip-x (PlacedClip -> F64))
  (define (clip-x c) (match c ((PlacedClip _ _ _ _ _ x _) x)))

  (declare clip-y (PlacedClip -> F64))
  (define (clip-y c) (match c ((PlacedClip _ _ _ _ _ _ y) y)))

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
  (define-type Timeline
    (Timeline (List PlacedClip) (List PlacedOverlay) (List PlacedTransition)))

  (declare plan-clips (Timeline -> (List PlacedClip)))
  (define (plan-clips p) (match p ((Timeline cs _ _) cs)))

  (declare plan-overlays (Timeline -> (List PlacedOverlay)))
  (define (plan-overlays p) (match p ((Timeline _ os _) os)))

  (declare plan-transitions (Timeline -> (List PlacedTransition)))
  (define (plan-transitions p) (match p ((Timeline _ _ ts) ts)))

  (declare plan-track-count (Timeline -> Integer))
  (define (plan-track-count p)
    "How many tracks the plan uses: track 0 and every overlay track."
    (+ 1 (fold max 0 (map overlay-track (plan-overlays p)))))

  ;; ------------------------------------------------------------------------------------------
  ;; Track 0: shots and their transitions

  (declare place-shot (Canvas * ResolvedShot * Integer * Integer -> PlacedClip))
  (define (place-shot canvas shot id start-frame)
    (PlacedClip id
                (shot-source-id shot)
                (frame-ticks canvas start-frame)
                (frame-ticks canvas (shot-frames shot))
                (framing-scale (shot-framing shot) (shot-width shot) (shot-height shot)
                               (canvas-width canvas) (canvas-height canvas))
                (shot-x shot)
                (shot-y shot)))

  (declare item-count ((List :a) -> Integer))
  (define (item-count xs) (fold (fn (n _x) (+ n 1)) 0 xs))

  (declare place-shots (Canvas * (List ResolvedShot) * Integer * Integer -> (List PlacedClip)))
  (define (place-shots canvas shots id start-frame)
    "SHOTS back to back from START-FRAME, numbered from ID."
    (match shots
      ((Nil) Nil)
      ((Cons shot rest)
       (Cons (place-shot canvas shot id start-frame)
             (place-shots canvas rest (+ id 1) (+ start-frame (shot-frames shot)))))))

  (declare place-scene-shots (Canvas * (List ResolvedScene) * Integer * Integer
                              -> (List PlacedClip)))
  (define (place-scene-shots canvas scenes id start-frame)
    (match scenes
      ((Nil) Nil)
      ((Cons scene rest)
       (let ((shots (scene-shots scene)))
         (lst:append (place-shots canvas shots id start-frame)
                     (place-scene-shots canvas rest (+ id (item-count shots))
                                        (+ start-frame
                                           (+ (scene-frames scene) (scene-gap-frames scene)))))))))

  (declare edge (Canvas * Integer * Transition * Integer * Integer -> (List PlacedTransition)))
  (define (edge canvas track tr left right)
    "TR between clip ids LEFT and RIGHT (0 for none) on TRACK, as a list of zero or one."
    (match tr
      ((NoTransition) Nil)
      ((Transition name frames)
       (make-list (PlacedTransition track name (frame-ticks canvas frames) left right)))))

  (declare shot-transitions (Canvas * Transition * (List ResolvedShot) * Integer
                             -> (List PlacedTransition)))
  (define (shot-transitions canvas between shots id)
    "The transitions of SHOTS, numbered from ID, in clip order: a shot's transition in, its
transition out, then the transition across the cut to the next shot. BETWEEN is used for a cut
only when neither shot at it sets its own transition there."
    (match shots
      ((Nil) Nil)
      ((Cons shot rest)
       (let ((own (lst:append (edge canvas 0 (shot-transition-in shot) 0 id)
                              (edge canvas 0 (shot-transition-out shot) id 0)))
             (across (match rest
                       ((Nil) Nil)
                       ((Cons following _)
                        (if (or (transition-set? (shot-transition-out shot))
                                (transition-set? (shot-transition-in following)))
                            Nil
                            (edge canvas 0 between id (+ id 1)))))))
         (lst:append own (lst:append across
                                     (shot-transitions canvas between rest (+ id 1))))))))

  (declare scene-transitions (Canvas * (List ResolvedScene) * Integer -> (List PlacedTransition)))
  (define (scene-transitions canvas scenes id)
    (match scenes
      ((Nil) Nil)
      ((Cons scene rest)
       (lst:append (shot-transitions canvas (scene-between scene) (scene-shots scene) id)
                   (scene-transitions canvas rest (+ id (item-count (scene-shots scene))))))))

  ;; ------------------------------------------------------------------------------------------
  ;; Overlays: timing, track packing, ids and fades

  ;; An overlay with its absolute frames worked out: tag, start frame, length in frames, and
  ;; its fades in frames.
  (define-type Timed
    (Timed Integer Integer Integer Integer Integer))

  (declare timed-start (Timed -> Integer))
  (define (timed-start x) (match x ((Timed _ s _ _ _) s)))

  (declare timed-end (Timed -> Integer))
  (define (timed-end x) (match x ((Timed _ s n _ _) (+ s n))))

  (declare time-overlays ((List ResolvedScene) * Integer -> (List Timed)))
  (define (time-overlays scenes start-frame)
    "Every overlay of SCENES with its start and length in absolute frames, in document order."
    (match scenes
      ((Nil) Nil)
      ((Cons scene rest)
       (let ((scene-length (scene-frames scene))
             (here (map (fn (o)
                           (match o
                             ((ResolvedOverlay tag start frames until-end fade-in fade-out)
                              (Timed tag (+ start-frame start)
                                     (if until-end (- scene-length start) frames)
                                     fade-in fade-out))))
                         (scene-overlays scene))))
         (lst:append here
                     (time-overlays rest (+ start-frame
                                            (+ scene-length (scene-gap-frames scene)))))))))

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

  (declare number-tracks (Canvas * (List (Tuple Integer Timed)) * Integer * Integer * Integer
                          -> (Tuple (List PlacedOverlay) (List PlacedTransition))))
  (define (number-tracks canvas assigned track last-track id)
    "The overlays of tracks TRACK..LAST-TRACK, numbered from ID in track order, and their fades."
    (if (> track last-track)
        (Tuple Nil Nil)
        (let ((items (on-track track assigned))
              (placed (number-items canvas track items id))
              (rest (number-tracks canvas assigned (+ track 1) last-track (+ id (item-count items)))))
          (Tuple (lst:append (fst placed) (fst rest))
                 (lst:append (snd placed) (snd rest))))))

  (declare number-items (Canvas * Integer * (List Timed) * Integer
                         -> (Tuple (List PlacedOverlay) (List PlacedTransition))))
  (define (number-items canvas track items id)
    (match items
      ((Nil) (Tuple Nil Nil))
      ((Cons item rest)
       (match item
         ((Timed tag start frames fade-in fade-out)
          (let ((overlay (PlacedOverlay tag track id (frame-ticks canvas start)
                                        (frame-ticks canvas frames)))
                (fades (lst:append (edge canvas track (make-transition (fade-name fade-in) fade-in)
                                         0 id)
                                   (edge canvas track (make-transition (fade-name fade-out)
                                                                       fade-out)
                                         id 0)))
                (more (number-items canvas track rest (+ id 1))))
            (Tuple (Cons overlay (fst more))
                   (lst:append fades (snd more)))))))))

  (declare fade-name (Integer -> String))
  (define (fade-name frames)
    "Camtasia's plain Fade for an overlay fade of FRAMES, or no transition when FRAMES is 0."
    (if (> frames 0) "Fade" ""))

  ;; ------------------------------------------------------------------------------------------
  ;; The whole plan

  (declare plan (Canvas * (List ResolvedScene) * Integer -> Timeline))
  (define (plan canvas scenes first-id)
    "Place every shot of SCENES on track 0 and every overlay on the tracks above, with ids
counting up from FIRST-ID in track order, and the transitions at their clip edges. Positions
are counted in whole frames and converted to ticks per item, so no rounding error can build
up along the timeline."
    (let ((clips (place-scene-shots canvas scenes first-id 0))
          (assigned (assign-tracks (sort-by-start (time-overlays scenes 0)) Nil))
          (last-track (fold max 0 (map fst assigned)))
          (numbered (number-tracks canvas assigned 1 last-track (+ first-id (item-count clips)))))
      (Timeline clips
            (fst numbered)
            (lst:append (scene-transitions canvas scenes first-id) (snd numbered))))))
