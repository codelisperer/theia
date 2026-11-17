;;;; core.lisp --- the typed core: resolved scenes in, placed clips out. Coalton, no IO.
;;;;
;;;; The CL shell (tscproj.lisp) resolves the IR before calling this module: every duration is
;;;; already a whole number of frames, every shot already knows its sourceBin id and the
;;;; pixel size of its source. What is left is arithmetic: where each clip starts, how long it
;;;; lasts in ticks, how large it is drawn, and which id it gets. That arithmetic lives here,
;;;; in types, so a framing kind that is not handled, or a time that is not a whole frame,
;;;; cannot be written.
;;;;
;;;; Boundary rule (Ouranos docs/coalton-patterns.md section 7): the CL shell never builds or
;;;; inspects these types itself. It calls the MAKE-* functions and the accessors at the foot
;;;; of each type, which take and return Integer, F64, String and List only.

(cl:in-package #:camtasia-toolkit/core)

(named-readtables:in-readtable coalton:coalton)

(coalton-toplevel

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

  ;; One shot after resolution: the sourceBin id of its media, the media's pixel width and
  ;; height, its length in whole frames, its framing, and its offset from the canvas centre in
  ;; pixels (+x right, +y up).
  (define-type ResolvedShot
    (ResolvedShot Integer Integer Integer Integer Framing F64 F64))

  (declare make-shot (Integer * Integer * Integer * Integer * Framing * F64 * F64 -> ResolvedShot))
  (define (make-shot source-id width height frames framing x y)
    (ResolvedShot source-id width height frames framing x y))

  (declare shot-source-id (ResolvedShot -> Integer))
  (define (shot-source-id s) (match s ((ResolvedShot id _ _ _ _ _ _) id)))

  (declare shot-width (ResolvedShot -> Integer))
  (define (shot-width s) (match s ((ResolvedShot _ w _ _ _ _ _) w)))

  (declare shot-height (ResolvedShot -> Integer))
  (define (shot-height s) (match s ((ResolvedShot _ _ h _ _ _ _) h)))

  (declare shot-frames (ResolvedShot -> Integer))
  (define (shot-frames s) (match s ((ResolvedShot _ _ _ n _ _ _) n)))

  (declare shot-framing (ResolvedShot -> Framing))
  (define (shot-framing s) (match s ((ResolvedShot _ _ _ _ f _ _) f)))

  (declare shot-x (ResolvedShot -> F64))
  (define (shot-x s) (match s ((ResolvedShot _ _ _ _ _ x _) x)))

  (declare shot-y (ResolvedShot -> F64))
  (define (shot-y s) (match s ((ResolvedShot _ _ _ _ _ _ y) y)))

  ;; One scene after resolution: its shots in order, the fewest frames it lasts (from the IR's
  ;; scene duration; 0 when it has none), and the frames of empty timeline after it.
  (define-type ResolvedScene
    (ResolvedScene (List ResolvedShot) Integer Integer))

  (declare make-scene ((List ResolvedShot) * Integer * Integer -> ResolvedScene))
  (define (make-scene shots min-frames gap-frames) (ResolvedScene shots min-frames gap-frames))

  (declare scene-shots (ResolvedScene -> (List ResolvedShot)))
  (define (scene-shots s) (match s ((ResolvedScene shots _ _) shots)))

  (declare scene-min-frames (ResolvedScene -> Integer))
  (define (scene-min-frames s) (match s ((ResolvedScene _ n _) n)))

  (declare scene-gap-frames (ResolvedScene -> Integer))
  (define (scene-gap-frames s) (match s ((ResolvedScene _ _ g) g)))

  (declare scene-frames (ResolvedScene -> Integer))
  (define (scene-frames scene)
    "How many frames SCENE occupies before its gap: its shots back to back, or its minimum
length when that is longer."
    (max (fold + 0 (map shot-frames (scene-shots scene))) (scene-min-frames scene)))

  ;; One clip placed on the timeline: its id, the sourceBin id it shows, its start and
  ;; duration in ticks, the scale it is drawn at, and its offset from the canvas centre.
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

  (declare place-shot (Canvas * ResolvedShot * Integer * Integer -> PlacedClip))
  (define (place-shot canvas shot id start-frame)
    (let ((tpf (ticks-per-frame (canvas-fps canvas))))
      (PlacedClip id
                  (shot-source-id shot)
                  (* start-frame tpf)
                  (* (shot-frames shot) tpf)
                  (framing-scale (shot-framing shot) (shot-width shot) (shot-height shot)
                                 (canvas-width canvas) (canvas-height canvas))
                  (shot-x shot)
                  (shot-y shot))))

  (declare place-shots (Canvas * (List ResolvedShot) * Integer * Integer -> (List PlacedClip)))
  (define (place-shots canvas shots id start-frame)
    "SHOTS back to back from START-FRAME, numbered from ID."
    (match shots
      ((Nil) Nil)
      ((Cons shot rest)
       (Cons (place-shot canvas shot id start-frame)
             (place-shots canvas rest (+ id 1) (+ start-frame (shot-frames shot)))))))

  (declare place-scenes (Canvas * (List ResolvedScene) * Integer * Integer -> (List PlacedClip)))
  (define (place-scenes canvas scenes id start-frame)
    (match scenes
      ((Nil) Nil)
      ((Cons scene rest)
       (let ((shots (scene-shots scene)))
         (lst:append (place-shots canvas shots id start-frame)
                     (place-scenes canvas rest
                                   (+ id (fold (fn (n _shot) (+ n 1)) 0 shots))
                                   (+ start-frame
                                      (+ (scene-frames scene) (scene-gap-frames scene)))))))))

  (declare layout (Canvas * (List ResolvedScene) * Integer -> (List PlacedClip)))
  (define (layout canvas scenes first-id)
    "Every shot of SCENES as a clip on one track, in order, with ids counting up from
FIRST-ID. Positions are counted in whole frames and converted to ticks per clip, so no
rounding error can build up along the timeline."
    (place-scenes canvas scenes first-id 0)))
