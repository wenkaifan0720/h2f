/**
 * h2f guard pixel score (M6): where the two screenshots differ in paint, and which element and property family the
 * difference most likely belongs to.
 *
 * Both shots are composited over white. A pixel is **off** when
 *   - its largest channel difference (R, G or B, 0-255) is over T, and
 *   - its Chrome colour has no match (largest channel difference <= T) among the Flutter pixels within distance 1
 *     (the 3x3 neighbourhood), or its Flutter colour has none among the Chrome pixels within distance 1.
 * A colour also has a match when it is a blend of two pixels of that neighbourhood (within T of a point on the segment
 * between their colours): an edge one side draws at a fractional position, as a row or column of partly covered
 * pixels where the other side's edge is crisp. A hairline pixel also has a match when the other side puts the same
 * ink across it (see conserved): a 1-px line drawn crisp on one side and split over two columns on the other. Checking both ways forgives the one-pixel shifts of anti-aliasing and
 * glyph rasterization, but not a hairline that only one side draws. Where the sizes differ, the frame is the larger of the two in each direction and every pixel
 * outside the shared area is off. Pixels inside an excluded rectangle (a tag-hooked element: the OS draws it) count
 * neither way.
 *
 *   pixels_ok = 1 - off / total
 *
 * Regions are the 8-connected groups of off pixels with at least A pixels, or thin lines (at most 2 px thick) at least
 * LINE_MIN px long: a text-decoration line or a hairline border one side lacks is forgiven wherever it runs within 1 px
 * of same-coloured ink (descenders, glyphs beside a border), which cuts it into pieces under A. Each one is attributed to the smallest
 * Chrome element box holding it, and to the likely property family (see familyOf in score.ts).
 */
import { PNG } from "pngjs";

export type Rect = [number, number, number, number];
export type RawRegion = { x: number; y: number; w: number; h: number; px: number; line?: true };
export type OffResult = {
  width: number; height: number;
  total: number; off: number; extra: number; excluded: number;
  mask: Uint8Array;
  regions: RawRegion[]; small_px: number; small_regions: number;
};

/** RGB composited over white, 3 bytes a pixel. */
export function flat(p: PNG): Uint8Array {
  const n = p.width * p.height, out = new Uint8Array(n * 3), d = p.data;
  for (let i = 0, j = 0; i < n * 4; i += 4, j += 3) {
    const a = d[i + 3]!;
    if (a === 255) { out[j] = d[i]!; out[j + 1] = d[i + 1]!; out[j + 2] = d[i + 2]!; continue; }
    const k = a / 255, w = 255 * (1 - k);
    out[j] = Math.round(d[i]! * k + w); out[j + 1] = Math.round(d[i + 1]! * k + w); out[j + 2] = Math.round(d[i + 2]! * k + w);
  }
  return out;
}

/** A thin line (at most 2 px thick) at least this long counts as a region below A px. */
export const LINE_MIN = 12;

const dmax = (a: Uint8Array, i: number, b: Uint8Array, j: number) =>
  Math.max(Math.abs(a[i]! - b[j]!), Math.abs(a[i + 1]! - b[j + 1]!), Math.abs(a[i + 2]! - b[j + 2]!));

/** Is colour p (in P at i) within T of a blend of the colours at j and k of Q? */
function blendOf(P: Uint8Array, i: number, Q: Uint8Array, j: number, k: number, T: number): boolean {
  const a0 = Q[j]!, a1 = Q[j + 1]!, a2 = Q[j + 2]!;
  const d0 = Q[k]! - a0, d1 = Q[k + 1]! - a1, d2 = Q[k + 2]! - a2;
  const len = d0 * d0 + d1 * d1 + d2 * d2;
  if (!len) return false;
  let t = ((P[i]! - a0) * d0 + (P[i + 1]! - a1) * d1 + (P[i + 2]! - a2) * d2) / len;
  t = t < 0 ? 0 : t > 1 ? 1 : t;
  return Math.max(Math.abs(P[i]! - (a0 + t * d0)), Math.abs(P[i + 1]! - (a1 + t * d1)), Math.abs(P[i + 2]! - (a2 + t * d2))) <= T;
}

/** Has colour i of P a match among the 3x3 neighbourhood of (x, y) in Q: within T of one of its pixels, or of a blend
 * of two of them? */
function matched(P: Uint8Array, i: number, Q: Uint8Array, qw: number, x: number, y: number, sw: number, sh: number, T: number, blend: boolean, nb: Int32Array): boolean {
  let n = 0;
  for (let dy = -1; dy <= 1; dy++) {
    const yy = y + dy;
    if (yy < 0 || yy >= sh) continue;
    for (let dx = -1; dx <= 1; dx++) {
      const xx = x + dx;
      if (xx < 0 || xx >= sw) continue;
      const j = (yy * qw + xx) * 3;
      if (dmax(P, i, Q, j) <= T) return true;
      nb[n++] = j;
    }
  }
  if (!blend) return false;
  for (let a = 0; a < n; a++) for (let b = a + 1; b < n; b++) if (blendOf(P, i, Q, nb[a]!, nb[b]!, T)) return true;
  return false;
}

/** Is the pixel at (x, y) of P part of a hairline (its two neighbours across it, left and right or above and below,
 * match each other: the background) whose ink Q draws as the same amount over the three pixels across it? A hairline
 * one side draws crisp in one column and the other splits over two partly covered columns (a fractional position)
 * keeps its ink: (p - bg) equals the sum of (q - bg) over the three Q pixels across the line, within T per channel, and
 * the sum of their sizes |q - bg| is no more than |p - bg| + T (no ink cancelling out). */
function conserved(P: Uint8Array, pw: number, Q: Uint8Array, qw: number, x: number, y: number, sw: number, sh: number, T: number): boolean {
  for (const [dx, dy] of [[1, 0], [0, 1]] as const) {
    if (x - dx < 0 || y - dy < 0 || x + dx >= sw || y + dy >= sh) continue;
    const a = ((y - dy) * pw + x - dx) * 3, b = ((y + dy) * pw + x + dx) * 3, i = (y * pw + x) * 3;
    if (dmax(P, a, P, b) > T) continue;
    let ok = true;
    for (let ch = 0; ch < 3 && ok; ch++) {
      const bg = (P[a + ch]! + P[b + ch]!) / 2;
      // the same ink, and none of it cancelling out (lighter on one side, darker on the other)
      let s = 0, sa = 0;
      for (let k = -1; k <= 1; k++) { const d = Q[((y + k * dy) * qw + x + k * dx) * 3 + ch]! - bg; s += d; sa += Math.abs(d); }
      if (Math.abs(P[i + ch]! - bg - s) > T || sa > Math.abs(P[i + ch]! - bg) + T) ok = false;
    }
    if (ok) return true;
  }
  return false;
}

/** The off mask over the larger frame, its counts, and its regions of at least minArea pixels. */
export function offPixels(c: PNG, f: PNG, T: number, minArea: number, exclude: Rect[] = [], blend = true, lineMin = LINE_MIN, conserve = true): OffResult {
  const W = Math.max(c.width, f.width), H = Math.max(c.height, f.height);
  const sw = Math.min(c.width, f.width), sh = Math.min(c.height, f.height);
  const cw = c.width, fw = f.width;
  const C = flat(c), F = c === f ? C : flat(f);
  const mask = new Uint8Array(W * H);
  // excluded: 2 (never off, not counted)
  for (const [x0, y0, w, h] of exclude) {
    const xa = Math.max(0, Math.floor(x0)), ya = Math.max(0, Math.floor(y0));
    const xb = Math.min(W, Math.ceil(x0 + w)), yb = Math.min(H, Math.ceil(y0 + h));
    for (let y = ya; y < yb; y++) mask.fill(2, y * W + xa, y * W + Math.max(xa, xb));
  }
  let off = 0, extra = 0, excluded = 0;
  const nb = new Int32Array(9);
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const m = y * W + x;
      if (mask[m] === 2) { excluded++; continue; }
      if (x >= sw || y >= sh) { mask[m] = 1; off++; extra++; continue; }
      const ci = (y * cw + x) * 3, fi = (y * fw + x) * 3;
      if (dmax(C, ci, F, fi) <= T) continue;
      // Chrome's colour among Flutter's neighbours, and Flutter's among Chrome's
      if ((!matched(C, ci, F, fw, x, y, sw, sh, T, blend, nb) && !(conserve && conserved(C, cw, F, fw, x, y, sw, sh, T))) ||
          (!matched(F, fi, C, cw, x, y, sw, sh, T, blend, nb) && !(conserve && conserved(F, fw, C, cw, x, y, sw, sh, T)))) { mask[m] = 1; off++; }
    }
  }
  // 8-connected regions
  const seen = new Uint8Array(W * H);
  const stack = new Int32Array(W * H);
  const regions: RawRegion[] = [];
  let smallPx = 0, smallN = 0;
  for (let s = 0; s < W * H; s++) {
    if (mask[s] !== 1 || seen[s]) continue;
    let sp = 0, px = 0, x0 = W, y0 = H, x1 = -1, y1 = -1;
    stack[sp++] = s; seen[s] = 1;
    while (sp) {
      const p = stack[--sp]!, x = p % W, y = (p - x) / W;
      px++;
      if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
      for (let dy = -1; dy <= 1; dy++) {
        const yy = y + dy;
        if (yy < 0 || yy >= H) continue;
        for (let dx = -1; dx <= 1; dx++) {
          const xx = x + dx;
          if (xx < 0 || xx >= W) continue;
          const q = yy * W + xx;
          if (mask[q] === 1 && !seen[q]) { seen[q] = 1; stack[sp++] = q; }
        }
      }
    }
    const w = x1 - x0 + 1, h = y1 - y0 + 1;
    if (px >= minArea) regions.push({ x: x0, y: y0, w, h, px });
    else if (lineMin > 0 && ((h <= 2 && w >= lineMin) || (w <= 2 && h >= lineMin))) regions.push({ x: x0, y: y0, w, h, px, line: true });
    else { smallPx += px; smallN++; }
  }
  regions.sort((a, b) => b.px - a.px);
  return { width: W, height: H, total: W * H - excluded, off, extra, excluded, mask, regions, small_px: smallPx, small_regions: smallN };
}

/** The diff mask for the sheet: Chrome's shot faded to grey, off pixels red, excluded areas hatched blue. */
export function maskPicture(c: PNG, r: OffResult): PNG {
  const W = r.width, H = r.height, out = new PNG({ width: W, height: H });
  const C = flat(c);
  for (let y = 0; y < H; y++)
    for (let x = 0; x < W; x++) {
      const m = y * W + x, o = m * 4;
      let g = 255;
      if (x < c.width && y < c.height) { const i = (y * c.width + x) * 3; g = (C[i]! * 0.3 + C[i + 1]! * 0.59 + C[i + 2]! * 0.11) * 0.3 + 175; }
      if (r.mask[m] === 1) { out.data[o] = 230; out.data[o + 1] = 0; out.data[o + 2] = 0; }
      else if (r.mask[m] === 2 && (x + y) % 6 < 2) { out.data[o] = 120; out.data[o + 1] = 150; out.data[o + 2] = 230; }
      else { out.data[o] = g; out.data[o + 1] = g; out.data[o + 2] = g; }
      out.data[o + 3] = 255;
    }
  return out;
}
