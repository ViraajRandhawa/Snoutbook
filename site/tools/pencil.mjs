// Writes the site's hand-drawn pencil edges as small SVG files in img/pencil/.
// A port of the app's Pencil (app/lib/core/widgets/notebook/pencil.dart, from
// the round-9 mockups): a loose pass round the shape that starts at a seeded
// point, wobbles, overshoots its start and drifts out; then a lighter second
// pass. Seeded, so the same file comes out every run.
//
//   node site/tools/pencil.mjs        (from the repo root; no dependencies)
//
// Each SVG carries its own light/dark ink through a prefers-color-scheme rule,
// so the page needs no script and no second file per theme. Boxes are used as
// 9-slice border-images (corners stay drawn at 1:1, edges stretch along their
// length only), rules and bands as stretched backgrounds.
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const OUT = join(dirname(fileURLToPath(import.meta.url)), '..', 'img', 'pencil');
const INK = '#1E2944', INK_DARK = '#E6E9DB';

function seedOf(seed) {
  if (typeof seed === 'number') return seed >>> 0;
  let h = 0x811c9dc5;
  for (const c of String(seed)) h = Math.imul(h ^ c.charCodeAt(0), 0x01000193) >>> 0;
  return h;
}
function rand(seed) {
  let s = seed >>> 0 || 0x9e3779b9;
  return () => { s ^= s << 13; s >>>= 0; s ^= s >>> 17; s ^= s << 5; s >>>= 0; return s / 4294967296; };
}
const f = (n) => +n.toFixed(1);
function smooth(pts) {
  let d = `M${f(pts[0][0])} ${f(pts[0][1])}`;
  for (let i = 1; i < pts.length - 1; i++) {
    const [x, y] = pts[i], [x2, y2] = pts[i + 1];
    d += `Q${f(x)} ${f(y)} ${f((x + x2) / 2)} ${f((y + y2) / 2)}`;
  }
  const [lx, ly] = pts[pts.length - 1];
  return d + `L${f(lx)} ${f(ly)}`;
}
// A point on a rounded rect's edge at arc length s, with its outward normal.
function rrAt(w, h, r, s) {
  const a = w - 2 * r, b = h - 2 * r, q = Math.PI * r / 2;
  const arc = (cx, cy, ang) => [[cx + Math.cos(ang) * r, cy + Math.sin(ang) * r], [Math.cos(ang), Math.sin(ang)]];
  let d = s % (2 * a + 2 * b + 4 * q);
  if (d < a) return [[r + d, 0], [0, -1]]; d -= a;
  if (d < q) return arc(w - r, r, -Math.PI / 2 + d / r); d -= q;
  if (d < b) return [[w, r + d], [1, 0]]; d -= b;
  if (d < q) return arc(w - r, h - r, d / r); d -= q;
  if (d < a) return [[w - r - d, h], [0, 1]]; d -= a;
  if (d < q) return arc(r, h - r, Math.PI / 2 + d / r); d -= q;
  if (d < b) return [[0, h - r - d], [-1, 0]]; d -= b;
  if (r <= 0) return [[0, 0], [-0.7071, -0.7071]];
  return arc(r, r, Math.PI + d / r);
}
// Pencil.loop
function loop(x0, y0, w, h, radius, seed, amp = 1, corner = -1) {
  const r = Math.max(0, Math.min(radius, Math.min(w, h) / 2));
  const per = 2 * (w - 2 * r) + 2 * (h - 2 * r) + 2 * Math.PI * r;
  const rnd = rand(seedOf(seed));
  // corner 0-3 (TL, TR, BR, BL): start just before that corner, so the
  // overshoot lands in a 9-slice corner and is never stretched along an edge.
  const cornerAt = [0, w - 2 * r + Math.PI * r / 2, 2 * (w - 2 * r) + (h - 2 * r) + Math.PI * r, 0];
  cornerAt[3] = cornerAt[2] + (w - 2 * r) + (h - 2 * r) + Math.PI * r / 2;
  const r0 = rnd();
  const s0 = corner < 0 ? r0 * per : (cornerAt[corner] - 10 - r0 * 8 + per) % per;
  const sweep = per * (1.03 + rnd() * 0.04);
  const k1 = Math.max(2, Math.round(per / 150)), k2 = k1 + 1;
  const p1 = rnd() * 2 * Math.PI, p2 = rnd() * 2 * Math.PI;
  const n = Math.min(170, Math.max(36, Math.round(per / 7)));
  const pts = [];
  for (let i = 0; i <= n; i++) {
    const t = i / n;
    const [[ax, ay], [nx, ny]] = rrAt(w, h, r, s0 + sweep * t);
    const wave = amp * (Math.sin(2 * Math.PI * k1 * t + p1) + 0.6 * Math.sin(2 * Math.PI * k2 * t + p2)) * 0.6;
    const tail = t > 0.92 ? (t - 0.92) / 0.08 * amp * 2.2 : 0;
    const head = t < 0.05 ? (0.05 - t) / 0.05 * amp * 0.8 : 0;
    const o = wave + tail - head;
    pts.push([x0 + ax + nx * o, y0 + ay + ny * o]);
  }
  return smooth(pts);
}
// Pencil.rule (horizontal); vertical by swapping x and y.
function rule(x1, x2, y, seed, amp = 1, vertical = false) {
  const len = x2 - x1, rnd = rand(seedOf(seed));
  const n = Math.max(8, Math.round(len / 12));
  const bow = (rnd() - 0.5) * amp * 2, ph = rnd() * 2 * Math.PI, k = 1 + rnd() * 1.5;
  const late = rnd() * 2, over = 1 + rnd() * 3;
  const pts = [];
  for (let i = 0; i <= n; i++) {
    const x = x1 + late + (len - late - over) * i / n;
    const yy = y + bow * Math.sin(Math.PI * i / n) + amp * 0.45 * Math.sin(2 * Math.PI * k * i / n + ph);
    pts.push(vertical ? [yy, x] : [x, yy]);
  }
  return smooth(pts);
}
// Pencil.band: uneven long edges, torn short ends. Filled, not stroked.
function band(w, h, seed) {
  const rnd = rand(seedOf(seed)), n = Math.max(4, Math.round(w / 18)), p = [];
  for (let i = 0; i <= n; i++) p.push([w * i / n, h * 0.04 + (rnd() - 0.5) * h * 0.10]);
  p.push([w - 1 - rnd() * 3, h * 0.3], [w - 3 + rnd() * 2, h * 0.62], [w - 1 - rnd() * 3, h * 0.96]);
  for (let i = n; i >= 0; i--) p.push([w * i / n, h * 0.96 + (rnd() - 0.5) * h * 0.10]);
  p.push([1 + rnd() * 3, h * 0.7], [3 - rnd() * 2, h * 0.38], [1 + rnd() * 2, h * 0.06]);
  return 'M' + p.map(([x, y]) => `${f(Math.min(w, Math.max(0, x)))} ${f(y)}`).join('L') + 'Z';
}

const style = (dark) => `<style>path{fill:none;stroke:${INK};stroke-linecap:round;stroke-linejoin:round;vector-effect:non-scaling-stroke}.b{stroke-opacity:.7}@media (prefers-color-scheme:dark){path{stroke:${INK_DARK}}${dark || ''}}</style>`;
const svg = (w, h, body, extra = '', par = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}"${par}>${extra || style()}${body}</svg>\n`;
const files = {};

// Boxes: a 2-pass loop round a w x h rounded rect, M px of margin all round
// (the border-image outset). CSS: border-image: url(..) S / S px / M px stretch.
const M = 6;
function box(name, w, h, r, amp, width = 1.6, corner = -1) {
  const a = loop(M, M, w, h, r, name, amp, corner), b = loop(M, M, w, h, r, seedOf(name) ^ 0x9e3779b9, amp * 1.5, (corner + 2) % 4);
  files[name + '.svg'] = svg(w + 2 * M, h + 2 * M, `<path d="${a}" stroke-width="${width}"/><path class="b" d="${b}" stroke-width="${width / 2}"/>`);
}
[['a', 0], ['b', 1], ['c', 2]].forEach(([k, c]) => box('box-' + k, 240, 160, 4, 1.1, 1.6, c));   // cards, shots, map, inputs
[['a', 3], ['b', 1]].forEach(([k, c]) => box('btn-' + k, 160, 48, 6, 0.9, 1.6, c));         // buttons (slice 22)
for (const k of ['a', 'b', 'c']) box('ring-' + k, 46, 46, 23, 1.1, 1.8); // round stickers

// Rules: 600 x 8, a pencil line through the middle, two passes.
for (const k of ['a', 'b', 'c']) {
  const n = 'rule-' + k;
  files[n + '.svg'] = svg(600, 8, `<path d="${rule(0, 600, 4, n, 1.1)}" stroke-width="1.6"/><path class="b" d="${rule(0, 600, 4.8, seedOf(n) ^ 0x9e3779b9, 1.4)}" stroke-width=".8"/>`, '', ' preserveAspectRatio="none"');
}
// Hairlines: one faint pass, for rows inside a ledger or a list.
for (const k of ['a', 'b']) {
  const n = 'hair-' + k;
  files[n + '.svg'] = svg(600, 8, `<path d="${rule(0, 600, 4, n, 0.9)}" stroke-width="1.1" stroke-opacity=".42"/>`, '', ' preserveAspectRatio="none"');
}
files['vrule.svg'] = svg(8, 300, `<path d="${rule(0, 300, 4, 'vrule', 1.1, true)}" stroke-width="2.4"/><path class="b" d="${rule(0, 300, 4.8, 'vrule2', 1.4, true)}" stroke-width="1"/>`, '', ' preserveAspectRatio="none"');

// Bands: highlighter (and its dark tint), mint, tomato, and tape.
const fills = {
  hl: ['#F5C542', 'fill-opacity:.45'], mint: ['#7BE695', 'fill-opacity:.55'], tomato: ['#FF8476', 'fill-opacity:.55'],
  tape: ['#F5C542', 'fill-opacity:.40'], fill: ['#F5C542', ''], label: ['#F5C542', 'fill-opacity:.9'],
};
for (const [name, [fill, dark]] of Object.entries(fills)) {
  for (const k of ['a', 'b']) {
    const n = `band-${name}-${k}`;
    const op = { tape: 'fill-opacity:.55;', label: 'fill-opacity:.62;' }[name] || '';
    files[n + '.svg'] = svg(200, 40, `<path d="${band(200, 40, n)}"/>`,
      `<style>path{fill:${fill};${op}stroke:none}@media (prefers-color-scheme:dark){path{${dark}}}</style>`, ' preserveAspectRatio="none"');
  }
}

mkdirSync(OUT, { recursive: true });
let total = 0;
for (const [name, body] of Object.entries(files)) { writeFileSync(join(OUT, name), body); total += body.length; }
console.log(`${Object.keys(files).length} files, ${total} bytes, in ${OUT}`);
