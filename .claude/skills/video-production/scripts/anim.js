// Frame helpers for ?t=<seconds> animation pages. Include with <script src="anim.js"></script>, build the
// frame as an HTML string from T, then call render(html). No clocks, no CSS transitions: the same t always
// gives the same frame, so frames render in parallel and re-renders are byte-identical.
const Q = new URLSearchParams(location.search);
const T = parseFloat(Q.get('t') || '0') * parseFloat(Q.get('speed') || '1');   // &speed=k: k times faster
const cl = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const ease = x => { x = cl(x); return x < .5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2; };  // = composite.py
const prog = (a, b) => ease((T - a) / (b - a));      // eased 0..1 between a and b seconds
const lin = (a, b) => cl((T - a) / (b - a));          // linear 0..1
const fade = (a, d = .5) => prog(a, a + d);
const mix = (a, b, p) => a + (b - a) * p;
const loop = (rate, off = 0) => ((T * rate + off) % 1 + 1) % 1;   // 0..1 sawtooth, for running lights and dashes
// Point on a quadratic Bezier s -> c -> e at u (0..1)
const qpt = (s, c, e, u) => { const q = 1 - u; return [q * q * s[0] + 2 * q * u * c[0] + u * u * e[0], q * q * s[1] + 2 * q * u * c[1] + u * u * e[1]]; };

// An example house style (dark navy and gold). Replace it with the project's brand.
const COL = { navy: '#000626', text: '#F4F8FF', muted: '#9AA0B1', data: '#7FD1FF', gold: '#D4A84B', lightGold: '#FFE2A0', deny: '#FF8A80', live: '#42F7A8' };
const glass = 'background:rgba(5,12,48,.74);border:1px solid rgba(214,226,255,.16);box-shadow:0 18px 50px rgba(0,0,0,.5);border-radius:22px';

// A visible tag for a claim nobody has confirmed yet. It disappears only with &final=1, which the export
// should refuse to add until the claim is confirmed.
const DRAFT = Q.get('final') !== '1';
const draftTag = (txt = 'PLACEHOLDER · CLAIM TO CONFIRM') => DRAFT ?
  `<div style="position:absolute;left:50%;transform:translateX(-50%);bottom:54px;white-space:nowrap;font:700 22px 'JetBrains Mono';letter-spacing:.16em;color:${COL.gold};border:2px dashed ${COL.gold};border-radius:999px;padding:8px 20px;background:rgba(5,12,48,.7)">${txt}</div>` : '';

// &bg=<image url> shows a background behind the frame, for looking at it in a browser only (never when rendering).
function render(html) {
  const bg = Q.get('bg');
  document.getElementById('root').innerHTML =
    (bg ? `<div style="position:absolute;inset:0;background:url(${bg}) center/cover"></div>` : '') + html;
}
