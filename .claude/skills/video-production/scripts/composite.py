#!/usr/bin/env python3
"""Build a moving composite layer with ffmpeg: one video plays full screen, then shrinks into a thumbnail,
while other videos pop up in slots and play at speeds that make them all the same length.
Made for a video of four app scenarios around the app's setup screen; the overlay (frames, labels, arrows, cards) is a separate
transparent HTML animation placed above this layer, with the same geometry and pop times.

    python3 composite.py layout.json

Paths in the layout are relative to the layout file. Layout keys:
  out             output MP4 (H.264 CRF 16, an intermediate: it gets encoded again)
  background      still behind everything
  flow            {"file", "in", "connect"}: plays full screen from `in` to `connect`, then its last
                  frame shrinks into the thumbnail and stays there
  flow_rect       [x, y, w, h] of the full-screen flow (e.g. pillarboxed)
  shrink          seconds the shrink takes (cubic in-out, the same ease as anim.js)
  thumb           [x, y, w, h] of the thumbnail
  slot_size       [w, h]; a video of another shape is fitted inside, centred, padded with transparency
  slots           {"1": [x, y], ...}
  scenarios       [{"slot", "file", "in", "out" (null = to the end), "pop"}]; pop = seconds after the shrink starts
  target_seconds  every scenario plays at the speed that makes it last this long; "mean" = their average
  hold            seconds the last frames stay after the last scenario ends
Prints the timing the overlay and the timeline need. Assumes 1920x1080 at 30 fps.
"""
import json, os, subprocess, sys

FPS = 30
BASE = '.'


def duration(path):
    return float(subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', path],
                                capture_output=True, text=True, check=True).stdout)


def main(spec_path):
    global BASE
    BASE = os.path.dirname(os.path.abspath(spec_path))
    L = json.load(open(spec_path))
    f = L['flow']
    lead = f['connect'] - f['in']                       # full-screen flow
    S = L['shrink']
    sc = []
    for s in L['scenarios']:
        path = os.path.join(BASE, s['file'])
        d = (s.get('out') or duration(path)) - s.get('in', 0)
        sc.append(dict(s, path=path, dur=d))
    tgt = L['target_seconds']
    tgt = sum(s['dur'] for s in sc) / len(sc) if tgt == 'mean' else float(tgt)
    for s in sc:
        s['speed'] = s['dur'] / tgt
    tail = max(s['pop'] for s in sc) + tgt + L['hold']   # from the start of the shrink
    D = round((lead + tail) * FPS) / FPS

    fx, fy, fw, fh = L['flow_rect']
    tx, ty, tw, th = L['thumb']
    sw, sh = L['slot_size']
    p = f"(if(lt(U,0.5),4*U*U*U,1-pow(-2*U+2,3)/2))"     # the same ease as anim.js
    u = f"clip((t-{lead:.4f})/{S},0,1)"
    P = p.replace('U', u)
    args = ['ffmpeg', '-v', 'error', '-y',
            '-loop', '1', '-framerate', str(FPS), '-t', f'{D:.4f}', '-i', os.path.join(BASE, L['background']),
            '-ss', f"{f['in']:.4f}", '-to', f"{f['connect']:.4f}", '-i', os.path.join(BASE, f['file'])]
    fc = [f'[0:v]fps={FPS},format=rgba[bg]',
          # the flow: plays, then its last frame holds and shrinks into the thumbnail
          f"[1:v]fps={FPS},setpts=PTS-STARTPTS,format=rgba,tpad=stop_mode=clone:stop_duration={D - lead + 1:.4f},"
          f"scale=w='trunc({fw}+({tw}-{fw})*{P})':h='trunc({fh}+({th}-{fh})*{P})':eval=frame:flags=lanczos[fl]",
          f"[bg][fl]overlay=x='{fx}+({tx}-{fx})*{P}':y='{fy}+({ty}-{fy})*{P}':eval=frame:shortest=0[b1]"]
    cur = 'b1'
    for i, s in enumerate(sc):
        n = i + 2
        args += ['-ss', f"{s.get('in', 0):.4f}", '-t', f"{s['dur']:.4f}", '-i', s['path']]
        off = lead + s['pop']
        x, y = L['slots'][str(s['slot'])]
        fc.append(f"[{n}:v]setpts=(PTS-STARTPTS)/{s['speed']:.6f},fps={FPS},scale={sw}:{sh}:force_original_aspect_ratio=decrease:flags=lanczos,format=rgba,pad={sw}:{sh}:(ow-iw)/2:(oh-ih)/2:color=black@0,"
                  f"fade=in:st=0:d=0.4:alpha=1,tpad=stop_mode=clone:stop_duration={D:.4f},setpts=PTS+{off:.4f}/TB[s{n}]")
        fc.append(f"[{cur}][s{n}]overlay=x={x}:y={y}:eof_action=repeat[b{n}]")
        cur = f'b{n}'
    fc.append(f'[{cur}]format=yuv420p[out]')
    out = os.path.join(BASE, L['out'])
    args += ['-filter_complex', ';'.join(fc), '-map', '[out]', '-t', f'{D:.4f}', '-r', str(FPS),
             '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-profile:v', 'high', '-level', '4.1', '-an',
             '-movflags', '+faststart', out]
    subprocess.run(args, check=True)

    print(f'{out}: {D:.3f} s')
    print(f'  flow full screen 0-{lead:.3f} s; shrink {lead:.3f}-{lead + S:.3f} s')
    for s in sc:
        print(f"  slot {s['slot']}: {s['file']} {s['dur']:.2f} s at {s['speed']:.3f}x, pops at {lead + s['pop']:.3f} s "
              f"(overlay t={s['pop']}), ends at {lead + s['pop'] + tgt:.3f} s")
    print(f'  overlay animation: starts at {lead:.3f} s, {D - lead:.3f} s long')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
