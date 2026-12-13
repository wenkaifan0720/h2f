#!/usr/bin/env bun
/**
 * h2f guard score (FORMAT "Score"): Chrome's oracle against the Flutter side, per page and width.
 *
 *   bun score.ts <set folder> [--widths 375,390,430] [--out <dir>] [--self] [--sheet-widths 390] [--tol 2]
 *
 * For each page folder under <set folder> and each width it reads boxes.chrome.<w>.json and boxes.flutter.<w>.json
 * (and shot.*.<w>.png) and scores:
 *   edges_ok  the share of elements present on both sides whose four edges (x, y, x+w, y+h) are within --tol px (2)
 *   missing   ids on one side only (chrome_only, flutter_only)
 *   mae       mean absolute difference over RGB (0-255) of the two screenshots, each composited over white
 *   pixels_ok (M6) 1 - off/total over the pair of shots (pixels.ts): a pixel is off when its largest channel
 *             difference is over T (--pix-t, 16) and its colour has no match within distance 1 on the other side
 *             (either way; a blend of two neighbours matches); only off pixels in 8-connected regions of at least
 *             A px (--pix-a, 25) count, smaller groups are speckle. Where the sizes differ the extra area is off;
 *             tag-hooked elements' boxes are left out. Each region is attributed to the smallest Chrome box holding
 *             it (or the box-shadow reaching it) and a likely family: svg, image, text, border, shadow, filter,
 *             background, opacity (size: past Chrome's shot; canvas: no painting box covers it; unpainted: the box
 *             holding it paints nothing there).
 *   masked_mae RGB MAE outside the reference hook boxes, applied at identical coordinates in both renders (excluded_px
 *             pixels). For information only: a mask hid what Flutter drew in an empty placeholder (lead, 11-30).
 *   pass      matching shot dimensions, the unrounded full-frame mae < 2, and no off-pixel region (the pixels_ok rule,
 *             T=16) of REGION_FAIL_PX (100) px or more (owner, 12-01: a mean under 2 passed a visibly wrong underline).
 *             pass_mean is the mean alone; largest_region_px the largest region's area (0: none).
 * A page-width with no boxes.flutter file is counted as missing, not scored. --self scores Chrome against Chrome
 * (the guard's self-check: 100%, mae 0). Descendants of tag-hooked elements (status-bar, home-indicator: the OS draws
 * them) are left out on both sides; the hooked element's own box counts (FORMAT v1.1). A br is left out too: a line break
 * with no visible box (FORMAT, M3). Both counts are in report.json (excluded_hooked_ids, excluded_br_ids).
 *
 * FORMAT v2: a page with an oracle.json is also scored per state (boxes.<side>.<w>@<key>.json, shot.…png; the key with
 * ":" → "_" and " " → "+") and per motion frame (…@<key>@t0|25|50|75|100), with the same measures: report.json gets
 * states {edges_ok, mae, frames, worst} and motion {edges_ok, mae, per_time}, and each page its per-key numbers.
 *
 * Each failing element gets a likely cause, from page.json and the two boxes, first match wins:
 *   root/frame       e0 or the frame
 *   carried: parent  its own size and its offset in its parent are right; the parent is off
 *   carried: sibling its size is right, its offset in its parent is off, and an earlier sibling has the wrong size or is missing
 *   svg/img          an svg, img, picture, video or canvas, or a picture: background
 *   text height | text width | text position   an element with direct text
 *   absolute/relative  position absolute, fixed, sticky or relative
 *   flex item | grid item   its parent is a flex or grid container
 *   block flow       anything else
 * and an id Chrome has and Flutter lacks is "missing". report.json groups them (counts, examples) and names the top causes
 * of the worst pages; the sheet shows the same.
 *
 * Writes <out>/report.json (aggregate, per width, per page with its worst 20 elements) and <out>/sheet.html
 * (self-contained: Chrome | Flutter | diff per page at --sheet-widths, worst pages first). <out> defaults to the set
 * folder.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import jpeg from "jpeg-js";
import { PNG } from "pngjs";
import { maskPicture, offPixels, type RawRegion, type Rect } from "./pixels.ts";

type Box = [number, number, number, number];
type Boxes = Record<string, Box>;
type ElementErr = { id: string; width: number; chrome: Box; flutter: Box; err: number; edges: number[]; tag?: string; cause?: string };
type Info = { tag: string; style: Record<string, string>; text: boolean; parent: string | null; prev: string[] };
const HOOKS = new Set(["status-bar", "home-indicator", "tab-bar", "icon"]);
const CAUSES = ["missing", "text height", "text width", "text position", "flex item", "grid item", "absolute/relative", "svg/img", "root/frame", "carried: parent", "carried: sibling", "block flow"];

/** Per element: tag, style, direct text, parent, earlier siblings; and the ids left out of the score: those under a tag
 * hook (FORMAT v1.1), and br, a line break with no visible box (lead, M3). */
export function pageInfo(dir: string): { info: Map<string, Info>; skip: Set<string>; frame: string | null; hooked: number; brs: number; hookIds: string[] } {
  const info = new Map<string, Info>();
  const skip = new Set<string>();
  const hookIds: string[] = [];
  let frame: string | null = null;
  let hooked = 0, brs = 0;
  const f = join(dir, "page.json");
  if (!existsSync(f)) return { info, skip, frame, hooked, brs, hookIds };
  const pj = JSON.parse(readFileSync(f, "utf8"));
  frame = pj.frame ?? null;
  const walk = (el: any, parent: string | null, prev: string[], under0: boolean, throughContents = false) => {
    const hooked = under0;
    if (hooked) { skip.add(el.id); hooked0++; }
    else if (el.tag === "br") { skip.add(el.id); brs++; }
    const direct = (el.children ?? []).some((k: any) => !k.id && typeof k.text === "string" && k.text.trim() !== "");
    info.set(el.id, { tag: el.tag, style: el.style ?? {}, text: direct, parent, prev });
    // (v2.2) tag hooks match hook.tag as well as tag: an element its host expanded from a placeholder (status-bar,
    // home-indicator, tab-bar, icon) is hooked. A region hook (screen, screen-head, …: where the shell made the screen's
    // regions) only marks the region: its content is the design and is scored.
    const under = hooked || HOOKS.has(el.tag) || HOOKS.has(el.hook?.tag);
    // A display:contents placeholder delegates its painted box to its children (e.g. a catalog icon).
    // Once a placeholder has a principal box, clipped children must not extend its mask.
    const maskBox = (under && !hooked) || throughContents;
    const contents = maskBox && el.style?.display === "contents";
    if (maskBox) hookIds.push(el.id);
    for (const p of Object.values(el.pseudo ?? {}) as any[]) {
      if (contents) hookIds.push(p.id);
      if (under) { skip.add(p.id); hooked0++; }
      info.set(p.id, { tag: p.tag, style: p.style ?? {}, text: (p.children ?? []).some((k: any) => (k.text ?? "").trim() !== ""), parent: el.id, prev: [] });
    }
    const seen: string[] = [];
    for (const k of el.children ?? []) {
      if (!k.id) continue;
      walk(k, el.id, seen.slice(), under, contents);
      seen.push(k.id);
    }
  };
  let hooked0 = 0;
  walk(pj.root, null, [], false);
  hooked = hooked0;
  return { info, skip, frame, hooked, brs, hookIds };
}

function causeOf(e: ElementErr, info: Map<string, Info>, frame: string | null, chrome: Boxes, flutter: Boxes, tol: number): string {
  const n = info.get(e.id);
  if (!n) return "block flow";
  if (e.id === "e0" || e.id === frame) return "root/frame";
  const [c, f] = [e.chrome, e.flutter];
  const sizeOk = Math.abs(f[2] - c[2]) <= tol && Math.abs(f[3] - c[3]) <= tol;
  const cp = n.parent ? chrome[n.parent] : undefined, fp = n.parent ? flutter[n.parent] : undefined;
  if (sizeOk && cp && fp) {
    const relOk = Math.abs(f[0] - fp[0] - (c[0] - cp[0])) <= tol && Math.abs(f[1] - fp[1] - (c[1] - cp[1])) <= tol;
    if (relOk) return "carried: parent";
    const sibOff = n.prev.some((s) => {
      const a = chrome[s], b = flutter[s];
      if (a && !b) return true;
      return !!(a && b) && (Math.abs(a[2] - b[2]) > tol || Math.abs(a[3] - b[3]) > tol);
    });
    if (sibOff) return "carried: sibling";
  }
  if (["svg", "img", "picture", "video", "canvas"].includes(n.tag) || /picture:/.test(n.style["background-image"] ?? "")) return "svg/img";
  if (n.text) return Math.abs(f[3] - c[3]) > tol ? "text height" : Math.abs(f[2] - c[2]) > tol ? "text width" : "text position";
  if (["absolute", "fixed", "sticky", "relative"].includes(n.style.position ?? "")) return "absolute/relative";
  const pd = n.parent ? (info.get(n.parent)?.style.display ?? "") : "";
  if (/flex/.test(pd)) return "flex item";
  if (/grid/.test(pd)) return "grid item";
  return "block flow";
}
type Region = { x: number; y: number; w: number; h: number; px: number; id: string | null; tag?: string; family: string | null };
type PixScore = { pixels_ok: number; off: number; total: number; extra: number; excluded: number; speckle_px: number; regions_n: number; regions: Region[] };
type WidthScore =
  | { status: "missing"; reason: string; pass: false }
  | {
      status: "scored";
      compared: number;
      ok: number;
      edges_ok: number;
      /** (non-cascading) count/share of compared elements whose own width & height are within tol */
      size_ok_count: number;
      size_ok: number;
      /** (non-cascading) failing elements attributed to carried: parent / carried: sibling vs own root failure */
      carried_fails: number;
      root_fails: number;
      own_edges_ok: number;
      chrome_elements: number;
      missing: { chrome_only: string[]; flutter_only: string[] };
      mae: number | null;
      masked_mae: number | null;
      excluded_px: number | null;
      shot_status: "ok" | "missing" | "size_mismatch" | "fully_masked";
      /** (M6) null: no pair of shots */
      pixels_ok: number | null;
      pixels: Omit<PixScore, "pixels_ok" | "regions"> | null;
      regions: Region[];
      pass_boxes: boolean;
      /** null: no Flutter shot for this frame (lane E draws boxes only for state and motion frames), so not judged */
      pass_pixels: boolean | null;
      /** the largest off-pixel region's area in px (0: none; null: no pair of shots) */
      largest_region_px: number | null;
      /** the full-frame mean alone under 2 (the pass before the region check) */
      pass_mean: boolean;
      pass: boolean;
    };

/** (M6) the pixel score's constants: T (largest channel difference), A (smallest region, px), P (pass bar on
 * pixels_ok). Calibrated in M6 on dev, general and bench pairs (lane R NOTES, "M6: the pixel score"). */
type PixOpts = { T: number; A: number; P: number };
export const PIX_DEFAULT: PixOpts = { T: 16, A: 25, P: 1 };
const REGIONS_KEPT = 20;
/** A frame fails when an off-pixel region is this large or larger, whatever its mean. */
export const REGION_FAIL_PX = 100;

/** Paint families an element can own, from its page.json style. */
const parsePx = (v: string | undefined) => (v ? parseFloat(v) || 0 : 0);
function familiesOf(n: Info | undefined, info: Map<string, Info>): Set<string> {
  const out = new Set<string>();
  if (!n) return out;
  const s = n.style;
  for (let p: Info | undefined = n, k = 0; p && k < 64; p = p.parent ? info.get(p.parent) : undefined, k++) {
    if (p.tag === "svg") { out.add("svg"); break; }
  }
  if (["img", "picture", "video", "canvas", "iframe", "embed", "object"].includes(n.tag) || /picture:|url\(/.test(s["background-image"] ?? "") || /picture:/.test(s["list-style-image"] ?? "") || /picture:|url\(/.test(s["border-image-source"] ?? "")) out.add("image");
  if (n.text) out.add("text");
  if (["top", "right", "bottom", "left"].some((e) => parsePx(s[`border-${e}-width`]) > 0 && (s[`border-${e}-style`] ?? "none") !== "none") || (s["outline-style"] && s["outline-style"] !== "none" && parsePx(s["outline-width"]) > 0)) out.add("border");
  if ((s["box-shadow"] ?? "none") !== "none") out.add("shadow");
  const bg = s["background-color"];
  if ((bg && !/^(transparent|rgba\([^)]*,\s*0\))$/.test(bg)) || /gradient/.test(s["background-image"] ?? "")) out.add("background");
  if (["filter", "backdrop-filter", "-webkit-backdrop-filter", "mix-blend-mode", "mask-image", "-webkit-mask-image", "clip-path"].some((k) => s[k] && !["none", "normal"].includes(s[k]!))) out.add("filter");
  for (let p: Info | undefined = n, k = 0; p && k < 64; p = p.parent ? info.get(p.parent) : undefined, k++) {
    if (p.style.opacity !== undefined && parseFloat(p.style.opacity) < 1) { out.add("opacity"); break; }
  }
  return out;
}

/** How far a box-shadow can paint outside its box (offset + blur + spread, the largest of the layers). */
function shadowReach(v: string | undefined): number {
  if (!v || v === "none") return 0;
  let reach = 0;
  for (const layer of v.split(/,(?![^(]*\))/)) {
    if (/\binset\b/.test(layer)) continue;
    const nums = (layer.replace(/(rgba?|hsla?|color|oklch|oklab|lab|lch)\([^)]*\)/g, "").match(/-?[\d.]+px/g) ?? []).map((x) => Math.abs(parseFloat(x)));
    const [ox = 0, oy = 0, blur = 0, spread = 0] = nums;
    reach = Math.max(reach, Math.max(ox, oy) + blur + spread);
  }
  return reach;
}

/** (M6) a region's element: the smallest Chrome box holding it, or the element whose box-shadow reaches it when the
 * region lies mostly outside that element's box; and its likely family, first match: svg, image, text, border (the
 * region within the border band), shadow, filter (filter, backdrop-filter, blend, mask, clip), background, opacity. A
 * region past Chrome's shot is "size". A region no box holds goes to the painting box it overlaps most, else "canvas"
 * (no Chrome box with paint covers it: overflowing paint, or the canvas past the root's box).
 * A holder with no paint takes its nearest painting ancestor's family, else that of the painting box the region
 * overlaps most, else "unpainted" (Chrome paints nothing there). */
function attribute(g: RawRegion, chrome: Boxes, info: Map<string, Info>, shotW: number, shotH: number): Region {
  const base = { x: g.x, y: g.y, w: g.w, h: g.h, px: g.px };
  if (g.x >= shotW || g.y >= shotH) return { ...base, id: null, family: "size" };
  const x1 = g.x + g.w, y1 = g.y + g.h;
  let best: string | null = null, bestA = Infinity;
  let shadow: string | null = null, shadowA = Infinity;
  for (const [id, b] of Object.entries(chrome)) {
    const [bx, by, bw, bh] = b;
    const a = bw * bh;
    if (bx <= g.x + 0.5 && by <= g.y + 0.5 && bx + bw >= x1 - 0.5 && by + bh >= y1 - 0.5) { if (a < bestA) { best = id; bestA = a; } continue; }
    const n = info.get(id);
    const reach = shadowReach(n?.style["box-shadow"]);
    if (!reach) continue;
    if (bx - reach <= g.x && by - reach <= g.y && bx + bw + reach >= x1 && by + bh + reach >= y1) {
      const ix = Math.max(0, Math.min(x1, bx + bw) - Math.max(g.x, bx)), iy = Math.max(0, Math.min(y1, by + bh) - Math.max(g.y, by));
      if (ix * iy < 0.5 * g.w * g.h && a < shadowA) { shadow = id; shadowA = a; }
    }
  }
  if (!best && shadow) return { ...base, id: shadow, tag: info.get(shadow)?.tag, family: "shadow" };
  if (!best) {
    // held by no box (it crosses the root's box, or lies past it): the painting box it overlaps most, else the canvas
    const c = crossing(g, chrome, info, null);
    return c ? { ...base, id: c.id, tag: info.get(c.id)?.tag, family: c.family } : { ...base, id: null, family: "canvas" };
  }
  const n = info.get(best);
  const fam = familiesOf(n, info);
  // a box-shadow reaching the region beats the holder's own border, background, filter or opacity, not its text,
  // image or svg (a shadow falls on its neighbours)
  if (shadow && !["svg", "image", "text"].some((f) => fam.has(f))) return { ...base, id: shadow, tag: info.get(shadow)?.tag, family: "shadow" };
  let family: string | null = null;
  if (fam.has("svg")) family = "svg";
  else if (fam.has("image")) family = "image";
  else if (fam.has("text")) family = "text";
  else if (fam.has("border")) {
    const [bx, by, bw, bh] = chrome[best]!;
    const s = n!.style;
    const band = Math.max(parsePx(s["border-top-width"]), parsePx(s["border-right-width"]), parsePx(s["border-bottom-width"]), parsePx(s["border-left-width"]), parsePx(s["outline-width"])) + 2;
    // the region lies within the border strip along one edge
    const inBand = y1 <= by + band || g.y >= by + bh - band || x1 <= bx + band || g.x >= bx + bw - band;
    if (inBand) family = "border";
  }
  // inside its box an outer box-shadow paints nothing; an inset one does
  if (!family) family = fam.has("filter") ? "filter" : fam.has("background") ? "background" : /\binset\b/.test(n?.style["box-shadow"] ?? "") ? "shadow" : fam.has("opacity") ? "opacity" : null;
  if (!family) {
    // no paint of its own: the nearest ancestor's, else the text of a descendant the region crosses
    for (let p = n?.parent ? info.get(n.parent) : undefined, k = 0; p && k < 64; p = p.parent ? info.get(p.parent) : undefined, k++) {
      const pf = familiesOf(p, info);
      const pick = ["svg", "image", "filter", "background", "opacity"].find((f) => pf.has(f));
      if (pick) { family = pick; break; }
    }
  }
  // still none: the paint of the box the region overlaps most among those it crosses, else "unpainted" (Chrome
  // paints nothing there: paint the Flutter side added)
  if (!family) family = crossing(g, chrome, info, best)?.family ?? "unpainted";
  return { ...base, id: best, tag: n?.tag, family };
}

/** the box with paint of its own that a region overlaps most (other than `skip`), and that paint's family */
function crossing(g: RawRegion, chrome: Boxes, info: Map<string, Info>, skip: string | null): { id: string; family: string } | null {
  const x1 = g.x + g.w, y1 = g.y + g.h;
  let out: { id: string; family: string } | null = null, ov = 0;
  for (const [id, b] of Object.entries(chrome)) {
    if (id === skip) continue;
    const ix = Math.max(0, Math.min(x1, b[0] + b[2]) - Math.max(g.x, b[0])), iy = Math.max(0, Math.min(y1, b[1] + b[3]) - Math.max(g.y, b[1]));
    if (ix * iy <= ov) continue;
    const cf = familiesOf(info.get(id), info);
    const pick = ["svg", "image", "text", "border", "filter", "background", "opacity"].find((f) => cf.has(f));
    if (pick) { out = { id, family: pick }; ov = ix * iy; }
  }
  return out;
}

function flag(args: string[], name: string, fallback?: string): string | undefined {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : fallback;
}

const readBoxes = (f: string): Boxes | null => (existsSync(f) ? (JSON.parse(readFileSync(f, "utf8")).boxes as Boxes) : null);
const readPng = (f: string): PNG | null => (existsSync(f) ? PNG.sync.read(readFileSync(f)) : null);
const r4 = (x: number) => Math.round(x * 10000) / 10000;

/** RGB over white, at (x, y); white outside the image. */
function rgbAt(png: PNG | null, x: number, y: number): [number, number, number] {
  if (!png || x >= png.width || y >= png.height) return [255, 255, 255];
  const i = (y * png.width + x) * 4;
  const a = png.data[i + 3]! / 255;
  return [png.data[i]! * a + 255 * (1 - a), png.data[i + 1]! * a + 255 * (1 - a), png.data[i + 2]! * a + 255 * (1 - a)];
}

/** Absolute RGB error after compositing over white. Keep the channel sum in integer units
 * of 1/255 until the final division, including for partially transparent pixels at the gate. */
function means(c: PNG, f: PNG, mask: Uint8Array, stride: number, kept: number) {
  let fullSum = 0, keptSum = 0;
  for (let y = 0; y < c.height; y++) {
    for (let x = 0; x < c.width; x++) {
      const ci = 4 * (y * c.width + x), fi = 4 * (y * f.width + x);
      const ca = c.data[ci + 3]!, fa = x < f.width && y < f.height ? f.data[fi + 3]! : 0;
      let difference = 0;
      for (let k = 0; k < 3; k++) {
        const a = ca * (255 - c.data[ci + k]!);
        const b = fa ? fa * (255 - f.data[fi + k]!) : 0;
        difference += Math.abs(a - b);
      }
      fullSum += difference;
      if (mask[y * stride + x] !== 2) keptSum += difference;
    }
  }
  const sameSize = c.width === f.width && c.height === f.height;
  const full = fullSum / (255 * 3 * c.width * c.height);
  return {
    mae: r4(full),
    /** the unrounded full-frame mean, which decides pass (only when the sizes match) */
    full_mae: sameSize ? full : null,
    masked_mae: sameSize && kept ? keptSum / (255 * 3 * kept) : null,
    shot_status: !sameSize ? "size_mismatch" as const : kept ? "ok" as const : "fully_masked" as const,
  };
}

// (M4) a wild set has ~70k oracle frames, most of them hard links to a few thousand files: the mae of a pair of files
// is computed once (keyed by inode), and garbage is collected every 100 decodes (Bun let 5 MB buffers pile up to a
// 65 GB footprint without it)
// (M6) the pixel score of the same pair is cached with it (keyed by the exclusions too: they come from the page's boxes)
type ShotCmp = ReturnType<typeof means> & { pix: { off: number; total: number; extra: number; excluded: number; small_px: number; regions: RawRegion[]; cw: number; ch: number } };
const maeCache = new Map<string, ShotCmp | null>();
let decodes = 0;
function shotCompare(chromeFile: string, flutterFile: string, px: PixOpts, exclude: Rect[]): ShotCmp | null {
  if (!existsSync(chromeFile) || !existsSync(flutterFile)) return null;
  const sa = statSync(chromeFile), sb = statSync(flutterFile);
  const key = `${sa.dev}:${sa.ino}:${sa.mtimeMs}|${sb.dev}:${sb.ino}:${sb.mtimeMs}|${px.T},${px.A}|${JSON.stringify(exclude)}`;
  if (maeCache.has(key)) return maeCache.get(key)!;
  const c = readPng(chromeFile)!;
  const f = chromeFile === flutterFile ? c : readPng(flutterFile)!;
  const r = offPixels(c, f, px.T, px.A, exclude);
  const out: ShotCmp = { ...means(c, f, r.mask, r.width, r.total), pix: { off: r.off, total: r.total, extra: r.extra, excluded: r.excluded, small_px: r.small_px, regions: r.regions, cw: c.width, ch: c.height } };
  maeCache.set(key, out);
  if (++decodes % 100 === 0) (globalThis as any).Bun?.gc?.(true);
  return out;
}

/** (M6) pixels_ok counts the off pixels in regions of at least A px; a smaller group is speckle (photo resampling,
 * glyph rasterization) and is reported apart. */
function pixScore(cmp: ShotCmp, chrome: Boxes, info: Map<string, Info>): PixScore {
  const p = cmp.pix;
  const inRegions = p.off - p.small_px;
  return {
    pixels_ok: p.total ? r4(1 - inRegions / p.total) : 1,
    off: inRegions, total: p.total, extra: p.extra, excluded: p.excluded, speckle_px: p.small_px, regions_n: p.regions.length,
    regions: p.regions.slice(0, REGIONS_KEPT).map((g) => attribute(g, chrome, info, p.cw, p.ch)),
  };
}
function hookRects(pi: { hookIds: string[] }, boxes: Boxes | null): Rect[] {
  return pi.hookIds.map(id => boxes?.[id]).filter((b): b is Box => !!b && b[2] > 0 && b[3] > 0);
}

/** Mean absolute difference over RGB on Chrome's frame, and a diff picture (the Chrome shot dimmed, differences red). */
function compareShots(c: PNG, f: PNG | null): { mae: number; diff: PNG } {
  const w = c.width, h = c.height;
  const diff = new PNG({ width: w, height: h });
  let sum = 0;
  for (let y = 0; y < h; y++)
    for (let x = 0; x < w; x++) {
      const a = rgbAt(c, x, y), b = rgbAt(f, x, y);
      const d = (Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) + Math.abs(a[2] - b[2])) / 3;
      sum += d;
      const g = (a[0] * 0.3 + a[1] * 0.59 + a[2] * 0.11) * 0.35 + 150;
      const i = (y * w + x) * 4;
      const k = Math.min(1, d / 48);
      diff.data[i] = g * (1 - k) + 255 * k;
      diff.data[i + 1] = g * (1 - k);
      diff.data[i + 2] = g * (1 - k);
      diff.data[i + 3] = 255;
    }
  return { mae: sum / (w * h), diff };
}

function strokeRect(png: PNG, r: Box, rgb: [number, number, number]) {
  const [x0, y0, bw, bh] = r.map(Math.round) as Box;
  const put = (x: number, y: number) => {
    if (x < 0 || y < 0 || x >= png.width || y >= png.height) return;
    const i = (y * png.width + x) * 4;
    png.data[i] = rgb[0]; png.data[i + 1] = rgb[1]; png.data[i + 2] = rgb[2]; png.data[i + 3] = 255;
  };
  for (let x = x0; x <= x0 + bw; x++) { put(x, y0); put(x, y0 + bh); }
  for (let y = y0; y <= y0 + bh; y++) { put(x0, y); put(x0 + bw, y); }
}

const jpg = (png: PNG, q = 72) =>
  "data:image/jpeg;base64," + Buffer.from(jpeg.encode({ data: png.data, width: png.width, height: png.height }, q).data).toString("base64");

const without = (b: Boxes | null, skip: Set<string>): Boxes | null => (b ? Object.fromEntries(Object.entries(b).filter(([id]) => !skip.has(id))) : null);

/** One oracle frame: name is the width ("390"), a state ("390@e12_hover") or a motion frame ("390@e12_hover@t50"). */
export function scoreWidth(dir: string, name: number | string, tol: number, self: boolean, pi: ReturnType<typeof pageInfo>, px: PixOpts = PIX_DEFAULT): { score: WidthScore; errs: ElementErr[] } {
  const w = Number(String(name).split("@")[0]);
  const chromeAll = readBoxes(join(dir, `boxes.chrome.${name}.json`));
  const chrome = without(chromeAll, pi.skip);
  if (!chrome) return { score: { status: "missing", pass: false, reason: `no boxes.chrome.${name}.json` }, errs: [] };
  const flutterAll = self ? chromeAll : readBoxes(join(dir, `boxes.flutter.${name}.json`));
  const flutter = without(flutterAll, pi.skip);
  if (!flutter) return { score: { status: "missing", pass: false, reason: `no boxes.flutter.${name}.json` }, errs: [] };
  const errs: ElementErr[] = [];
  let compared = 0, ok = 0, sizeOkCount = 0;
  const chromeOnly: string[] = [], flutterOnly: string[] = [];
  for (const [id, c] of Object.entries(chrome)) {
    const f = flutter[id];
    if (!f) { chromeOnly.push(id); continue; }
    compared++;
    const edges = [f[0] - c[0], f[1] - c[1], f[0] + f[2] - (c[0] + c[2]), f[1] + f[3] - (c[1] + c[3])].map(r4);
    const err = Math.max(...edges.map(Math.abs));
    if (err <= tol) ok++;
    if (Math.abs(f[2] - c[2]) <= tol && Math.abs(f[3] - c[3]) <= tol) sizeOkCount++;
    errs.push({ id, width: w, chrome: c, flutter: f, err: r4(err), edges, tag: pi.info.get(id)?.tag });
  }
  let carriedFails = 0;
  for (const e of errs) {
    if (e.err > tol) {
      e.cause = causeOf(e, pi.info, pi.frame, chrome, flutter, tol);
      if (e.cause === "carried: parent" || e.cause === "carried: sibling") carriedFails++;
    }
  }
  const rootFails = Math.max(0, compared - ok - carriedFails);
  for (const id of Object.keys(flutter)) if (!(id in chrome)) flutterOnly.push(id);
  const chromeShot = join(dir, `shot.chrome.${name}.png`);
  const cmp = shotCompare(chromeShot, self ? chromeShot : join(dir, `shot.flutter.${name}.png`), px, hookRects(pi, chromeAll));
  const pix = cmp ? pixScore(cmp, chrome, pi.info) : null;
  const byNum = (a: string, b: string) => Number(a.slice(1)) - Number(b.slice(1));
  const passBoxes = ok === Object.keys(chrome).length;
  const passPixels = pix ? pix.pixels_ok >= px.P : null;
  const largest = cmp ? cmp.pix.regions.reduce((m, g) => Math.max(m, g.px), 0) : null;
  const passMean = cmp?.full_mae != null && cmp.full_mae < 2;
  return {
    score: {
      status: "scored",
      compared,
      ok,
      edges_ok: compared ? r4(ok / compared) : 0,
      size_ok_count: sizeOkCount,
      size_ok: compared ? r4(sizeOkCount / compared) : 0,
      carried_fails: carriedFails,
      root_fails: rootFails,
      own_edges_ok: compared ? r4((compared - rootFails) / compared) : 0,
      chrome_elements: Object.keys(chrome).length,
      missing: { chrome_only: chromeOnly.sort(byNum), flutter_only: flutterOnly.sort(byNum) },
      mae: cmp?.mae ?? null,
      masked_mae: cmp?.masked_mae ?? null,
      excluded_px: cmp?.pix.excluded ?? null,
      shot_status: cmp?.shot_status ?? "missing",
      pixels_ok: pix ? pix.pixels_ok : null,
      pixels: pix ? { off: pix.off, total: pix.total, extra: pix.extra, excluded: pix.excluded, speckle_px: pix.speckle_px, regions_n: pix.regions_n } : null,
      regions: pix ? pix.regions : [],
      pass_boxes: passBoxes,
      pass_pixels: passPixels,
      largest_region_px: largest,
      pass_mean: passMean,
      pass: passMean && largest !== null && largest < REGION_FAIL_PX,
    },
    errs,
  };
}

/** (M5) the width sweep: boxes.chrome.sweep.json against boxes.flutter.sweep.json ({widths, boxes: {"<w>": {id: box}}}),
 * edges only (no shots); hook descendants and br left out as at the oracle's widths. null: the page has no sweep */
type SweepWidth = { width: number; status: "scored"; compared: number; ok: number; edges_ok: number; chrome_elements: number; chrome_only: number; flutter_only: number } | { width: number; status: "missing"; chrome_elements: number };
function scoreSweep(dir: string, tol: number, self: boolean, pi: ReturnType<typeof pageInfo>): { status: "scored" | "missing"; reason?: string; widths: SweepWidth[] } | null {
  const cf = join(dir, "boxes.chrome.sweep.json");
  if (!existsSync(cf)) return null;
  const c = JSON.parse(readFileSync(cf, "utf8")) as { widths: number[]; boxes: Record<string, Boxes> };
  const ff = join(dir, "boxes.flutter.sweep.json");
  const f = self ? c : existsSync(ff) ? (JSON.parse(readFileSync(ff, "utf8")) as { boxes: Record<string, Boxes> }) : null;
  // a width Flutter has no boxes for counts its Chrome elements against edges_ok_of_chrome
  const chromeAt = (width: number) => Object.keys(without(c.boxes[String(width)] ?? {}, pi.skip) ?? {}).length;
  if (!f) return { status: "missing", reason: "no boxes.flutter.sweep.json", widths: c.widths.map((width) => ({ width, status: "missing" as const, chrome_elements: chromeAt(width) })) };
  const widths: SweepWidth[] = c.widths.map((width) => {
    const chrome = without(c.boxes[String(width)] ?? null, pi.skip);
    const flutter = without(f.boxes?.[String(width)] ?? null, pi.skip);
    if (!chrome || !flutter) return { width, status: "missing" as const, chrome_elements: chromeAt(width) };
    let compared = 0, ok = 0, chromeOnly = 0;
    for (const [id, cb] of Object.entries(chrome)) {
      const fb = flutter[id];
      if (!fb) { chromeOnly++; continue; }
      compared++;
      const err = Math.max(Math.abs(fb[0] - cb[0]), Math.abs(fb[1] - cb[1]), Math.abs(fb[0] + fb[2] - (cb[0] + cb[2])), Math.abs(fb[1] + fb[3] - (cb[1] + cb[3])));
      if (r4(err) <= tol) ok++;
    }
    const flutterOnly = Object.keys(flutter).filter((id) => !(id in chrome)).length;
    return { width, status: "scored" as const, compared, ok, edges_ok: compared ? r4(ok / compared) : 0, chrome_elements: Object.keys(chrome).length, chrome_only: chromeOnly, flutter_only: flutterOnly };
  });
  return { status: "scored", widths };
}

// FORMAT v2 oracle names
const fileKey = (key: string) => key.replace(/:/g, "_").replace(/ /g, "+");
const PCTS = [0, 25, 50, 75, 100];
// Frame means are averaged with equal weight in the existing full-frame summaries.
type MaskTotals = { masked_sum: number; masked_frames: number; excluded_px: number };
const maskTotals = (): MaskTotals => ({ masked_sum: 0, masked_frames: 0, excluded_px: 0 });
function addMasked(a: MaskTotals, s: Extract<WidthScore, { status: "scored" }>) {
  if (s.masked_mae !== null) { a.masked_sum += s.masked_mae; a.masked_frames++; }
  a.excluded_px += s.excluded_px ?? 0;
}
const maskSummary = (a: MaskTotals) => ({
  masked_mae: a.masked_frames ? a.masked_sum / a.masked_frames : null,
  masked_frames: a.masked_frames, excluded_px: a.excluded_px,
});
type Agg = MaskTotals & { frames_scored: number; frames_missing: number; compared: number; ok: number; chrome_elements: number; mae: number[]; pix_frames: number; pix_off: number; pix_total: number; pass_boxes: number; pass_pixels: number; pass: number; pass_mean: number };
const newAgg = (): Agg => ({ ...maskTotals(), frames_scored: 0, frames_missing: 0, compared: 0, ok: 0, chrome_elements: 0, mae: [], pix_frames: 0, pix_off: 0, pix_total: 0, pass_boxes: 0, pass_pixels: 0, pass: 0, pass_mean: 0 });
function addAgg(a: Agg, s: WidthScore) {
  if (s.status !== "scored") { a.frames_missing++; return; }
  a.frames_scored++;
  addMasked(a, s);
  a.compared += s.compared;
  a.ok += s.ok;
  a.chrome_elements += s.chrome_elements;
  if (s.mae !== null) a.mae.push(s.mae);
  if (s.pixels) { a.pix_frames++; a.pix_off += s.pixels.off; a.pix_total += s.pixels.total; }
  if (s.pass_boxes) a.pass_boxes++;
  if (s.pass_pixels) a.pass_pixels++;
  if (s.pass) a.pass++;
  if (s.pass_mean) a.pass_mean++;
}
const aggOut = (a: Agg) => ({
  ...maskSummary(a),
  frames_scored: a.frames_scored, frames_missing: a.frames_missing,
  edges_ok: a.compared ? r4(a.ok / a.compared) : null, edges_ok_of_chrome: a.chrome_elements ? r4(a.ok / a.chrome_elements) : null,
  compared: a.compared, ok: a.ok, mae: a.mae.length ? r4(a.mae.reduce((x, y) => x + y, 0) / a.mae.length) : null,
  // (M6) pooled over the frames with a pair of shots; pass counts frames
  pixels_ok: a.pix_total ? r4(1 - a.pix_off / a.pix_total) : null, pixel_frames: a.pix_frames,
  frames_pass: a.pass, frames_pass_boxes: a.pass_boxes, frames_pass_pixels: a.pix_frames ? a.pass_pixels : null,
  // the frames the mean alone passes, and those of them a region of REGION_FAIL_PX or more fails
  frames_pass_mean: a.pass_mean, frames_region_fail: a.pass_mean - a.pass,
});
const briefOf = (s: WidthScore) => (s.status === "scored" ? { edges_ok: s.edges_ok, compared: s.compared, ok: s.ok, chrome_only: s.missing.chrome_only.length, flutter_only: s.missing.flutter_only.length, mae: s.mae, masked_mae: s.masked_mae, excluded_px: s.excluded_px, shot_status: s.shot_status, pixels_ok: s.pixels_ok, regions: s.pixels?.regions_n ?? null, largest_region_px: s.largest_region_px, pass_mean: s.pass_mean, pass: s.pass, pass_boxes: s.pass_boxes, ...(s.regions.length ? { top_regions: s.regions.slice(0, 5) } : {}) } : { status: "missing", reason: s.reason, pass: false });

function pageDirs(set: string): string[] {
  return readdirSync(set)
    .map((n) => join(set, n))
    .filter((d) => statSync(d).isDirectory() && existsSync(join(d, "page.json")))
    .sort();
}

const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const pct = (x: number | null | undefined) => (x === null || x === undefined ? "–" : `${(x * 100).toFixed(1)}%`);

function main() {
  const args = process.argv.slice(2);
  const set = args.find((a, i) => !a.startsWith("--") && !(i > 0 && args[i - 1]!.startsWith("--")));
  if (!set) throw new Error("usage: score.ts <set folder> [--widths 375,390,430] [--out dir] [--self] [--sheet-widths 390]");
  const setDir = resolve(set);
  const widths = flag(args, "--widths", "375,390,430")!.split(",").map(Number);
  const sheetWidths = flag(args, "--sheet-widths", "390")!.split(",").map(Number);
  const tol = Number(flag(args, "--tol", "2"));
  const self = args.includes("--self");
  const px: PixOpts = { T: Number(flag(args, "--pix-t", String(PIX_DEFAULT.T))), A: Number(flag(args, "--pix-a", String(PIX_DEFAULT.A))), P: Number(flag(args, "--pix-p", String(PIX_DEFAULT.P))) };
  const out = resolve(flag(args, "--out", setDir)!);
  mkdirSync(out, { recursive: true });

  const pages: any[] = [];
  const overallMask = maskTotals();
  const perWidth: Record<number, MaskTotals & { compared: number; ok: number; size_ok_count: number; carried_fails: number; root_fails: number; chrome_elements: number; chrome_only: number; flutter_only: number; mae: number[]; scored: number; missing: number; pix_off: number; pix_total: number; pix_frames: number; pass: number; pass_mean: number; pass_boxes: number }> = {};
  for (const w of widths) perWidth[w] = { ...maskTotals(), compared: 0, ok: 0, size_ok_count: 0, carried_fails: 0, root_fails: 0, chrome_elements: 0, chrome_only: 0, flutter_only: 0, mae: [], scored: 0, missing: 0, pix_off: 0, pix_total: 0, pix_frames: 0, pass: 0, pass_mean: 0, pass_boxes: 0 };
  // (M6) regions by family over the set's base frames
  const families: Record<string, { regions: number; px: number; pages: Set<string>; examples: any[] }> = {};
  const sheetRows: Array<{ page: any; imgs: string }> = [];
  const causes: Record<string, { count: number; examples: any[] }> = Object.fromEntries(CAUSES.map((c) => [c, { count: 0, examples: [] }]));
  let excludedHooked = 0, excludedBr = 0;
  // (v2) states and motion frames, where the page has an oracle.json
  const stateAgg = newAgg(), motionAgg = newAgg();
  const motionAt: Record<string, Agg> = Object.fromEntries(PCTS.map((t) => [`t${t}`, newAgg()]));
  const stateFrames: any[] = [];
  let withOracle = 0;
  // (M5) the width sweep, over the pages that have one
  const sweepAgg = { pages: 0, pages_missing: 0, widths_scored: 0, widths_missing: 0, compared: 0, ok: 0, chrome_elements: 0 };
  const sweepAt: Record<number, { compared: number; ok: number; chrome_elements: number; pages: number }> = {};

  for (const dir of pageDirs(setDir)) {
    const id = basename(dir);
    const pageMask = maskTotals();
    const byWidth: Record<string, WidthScore> = {};
    let errs: ElementErr[] = [];
    const pi = pageInfo(dir);
    excludedHooked += pi.hooked;
    excludedBr += pi.brs;
    const pageCauses: Record<string, number> = {};
    for (const w of widths) {
      const s = scoreWidth(dir, w, tol, self, pi, px);
      if (s.score.status === "scored") {
        for (const e of s.errs) if (e.cause) pageCauses[e.cause] = (pageCauses[e.cause] ?? 0) + 1;
        if (s.score.missing.chrome_only.length) pageCauses.missing = (pageCauses.missing ?? 0) + s.score.missing.chrome_only.length;
        for (const m of s.score.missing.chrome_only.slice(0, 3)) causes.missing!.examples.push({ page: id, id: m, tag: pi.info.get(m)?.tag, width: w });
      }
      byWidth[w] = s.score;
      errs.push(...s.errs);
      const pw = perWidth[w]!;
      if (s.score.status === "scored") {
        pw.scored++;
        addMasked(pw, s.score);
        addMasked(overallMask, s.score);
        addMasked(pageMask, s.score);
        pw.compared += s.score.compared;
        pw.ok += s.score.ok;
        pw.size_ok_count += s.score.size_ok_count;
        pw.carried_fails += s.score.carried_fails;
        pw.root_fails += s.score.root_fails;
        pw.chrome_elements += s.score.chrome_elements;
        pw.chrome_only += s.score.missing.chrome_only.length;
        pw.flutter_only += s.score.missing.flutter_only.length;
        if (s.score.mae !== null) pw.mae.push(s.score.mae);
        if (s.score.pixels) { pw.pix_frames++; pw.pix_off += s.score.pixels.off; pw.pix_total += s.score.pixels.total; }
        if (s.score.pass) pw.pass++;
        if (s.score.pass_mean) pw.pass_mean++;
        if (s.score.pass_boxes) pw.pass_boxes++;
        for (const g of s.score.regions) {
          const f = (families[g.family ?? "unattributed"] ??= { regions: 0, px: 0, pages: new Set(), examples: [] });
          f.regions++; f.px += g.px; f.pages.add(id);
          f.examples.push({ page: id, width: w, id: g.id, tag: g.tag, px: g.px, box: [g.x, g.y, g.w, g.h] });
        }
      } else pw.missing++;
    }
    const scored = Object.values(byWidth).filter((s) => s.status === "scored") as Extract<WidthScore, { status: "scored" }>[];
    const compared = scored.reduce((a, s) => a + s.compared, 0);
    const ok = scored.reduce((a, s) => a + s.ok, 0);
    const sizeOkCount = scored.reduce((a, s) => a + s.size_ok_count, 0);
    const carriedFails = scored.reduce((a, s) => a + s.carried_fails, 0);
    const rootFails = scored.reduce((a, s) => a + s.root_fails, 0);
    const maes = scored.map((s) => s.mae).filter((m): m is number => m !== null);
    errs = errs.filter((e) => e.err > tol).sort((a, b) => b.err - a.err);
    for (const [c, n] of Object.entries(pageCauses)) causes[c]!.count += n;
    for (const e of errs) causes[e.cause!]!.examples.push({ page: id, id: e.id, tag: e.tag, width: e.width, err: e.err, edges: e.edges, chrome: e.chrome, flutter: e.flutter });
    const states: Record<string, Record<string, any>> = {};
    const motion: Record<string, Record<string, Record<string, any>>> = {};
    let otherFramesPass = true;
    const oj = join(dir, "oracle.json");
    if (existsSync(oj)) {
      withOracle++;
      const o = JSON.parse(readFileSync(oj, "utf8"));
      for (const k of o.states ?? []) {
        for (const w of widths) {
          const s = scoreWidth(dir, `${w}@${fileKey(k)}`, tol, self, pi, px).score;
          (states[k] ??= {})[w] = briefOf(s);
          otherFramesPass &&= s.pass;
          addAgg(stateAgg, s);
          if (s.status === "scored") stateFrames.push({ page: id, key: k, width: w, edges_ok: s.edges_ok, mae: s.mae, masked_mae: s.masked_mae, excluded_px: s.excluded_px, shot_status: s.shot_status, pixels_ok: s.pixels_ok });
        }
      }
      for (const m of o.motion ?? []) {
        for (const w of widths) {
          for (const t of PCTS) {
            const s = scoreWidth(dir, `${w}@${fileKey(m.key)}@t${t}`, tol, self, pi, px).score;
            ((motion[m.key] ??= {})[w] ??= {})[`t${t}`] = briefOf(s);
            otherFramesPass &&= s.pass;
            addAgg(motionAgg, s);
            addAgg(motionAt[`t${t}`]!, s);
          }
        }
      }
    }
    let sweep: any;
    const sw = scoreSweep(dir, tol, self, pi);
    if (sw) {
      sweepAgg.pages++;
      if (sw.status === "missing") sweepAgg.pages_missing++;
      let pc = 0, pok = 0, pch = 0;
      for (const s of sw.widths) {
        if (s.status !== "scored") { sweepAgg.widths_missing++; pch += s.chrome_elements; sweepAgg.chrome_elements += s.chrome_elements; continue; }
        sweepAgg.widths_scored++;
        pc += s.compared; pok += s.ok; pch += s.chrome_elements;
        const a = (sweepAt[s.width] ??= { compared: 0, ok: 0, chrome_elements: 0, pages: 0 });
        a.compared += s.compared; a.ok += s.ok; a.chrome_elements += s.chrome_elements; a.pages++;
      }
      sweepAgg.compared += pc; sweepAgg.ok += pok;
      for (const s of sw.widths) if (s.status === "scored") sweepAgg.chrome_elements += s.chrome_elements;
      const scoredW = sw.widths.filter((s): s is Extract<SweepWidth, { status: "scored" }> => s.status === "scored");
      sweep = {
        status: sw.status, ...(sw.reason ? { reason: sw.reason } : {}),
        widths: sw.widths.length, widths_scored: scoredW.length,
        edges_ok: pc ? r4(pok / pc) : null, edges_ok_of_chrome: pch ? r4(pok / pch) : null, compared: pc, ok: pok,
        // the 10 worst widths: fewest Chrome elements right (a missing one counts against), then the narrower
        worst_widths: scoredW
          .slice()
          .sort((a, b) => a.ok / (a.chrome_elements || 1) - b.ok / (b.chrome_elements || 1) || a.width - b.width)
          .slice(0, 10)
          .map((s) => ({ width: s.width, edges_ok: s.edges_ok, edges_ok_of_chrome: s.chrome_elements ? r4(s.ok / s.chrome_elements) : null, compared: s.compared, ok: s.ok, chrome_only: s.chrome_only, flutter_only: s.flutter_only })),
      };
    }
    const pixOff = scored.reduce((a, s) => a + (s.pixels?.off ?? 0), 0), pixTotal = scored.reduce((a, s) => a + (s.pixels?.total ?? 0), 0);
    const allScored = scored.length === widths.length;
    const page = {
      id,
      status: allScored ? "scored" : scored.length ? "partial" : "missing",
      // Base pass covers the requested widths. State and motion frames have their own pass counts.
      pass: allScored && scored.every((s) => s.pass),
      pass_all_frames: allScored && scored.every((s) => s.pass) && otherFramesPass,
      ...maskSummary(pageMask),
      pass_boxes: allScored && scored.every((s) => s.pass_boxes),
      pixels_ok: pixTotal ? r4(1 - pixOff / pixTotal) : null,
      regions_n: scored.reduce((a, s) => a + (s.pixels?.regions_n ?? 0), 0),
      edges_ok: compared ? r4(ok / compared) : null,
      edges_ok_of_chrome: scored.reduce((a, s) => a + s.chrome_elements, 0) ? r4(ok / scored.reduce((a, s) => a + s.chrome_elements, 0)) : null,
      own_edges_ok: compared ? r4((compared - rootFails) / compared) : null,
      size_ok: compared ? r4(sizeOkCount / compared) : null,
      root_fails: rootFails,
      carried_fails: carriedFails,
      compared,
      ok,
      mae: maes.length ? r4(maes.reduce((a, b) => a + b, 0) / maes.length) : null,
      causes: Object.fromEntries(Object.entries(pageCauses).sort((a, b) => b[1] - a[1])),
      widths: byWidth,
      ...(existsSync(oj) ? { states, motion } : {}),
      ...(sweep ? { sweep } : {}),
      worst: errs.slice(0, 20),
    };
    pages.push(page);

    // sheet images
    let imgs = "";
    for (const w of sheetWidths) {
      const cs = readPng(join(dir, `shot.chrome.${w}.png`));
      if (!cs) continue;
      const fs = self ? cs : readPng(join(dir, `shot.flutter.${w}.png`));
      let cells = `<figure><figcaption>Chrome ${w}</figcaption><img src="${jpg(cs)}"></figure>`;
      if (fs) {
        const { diff } = compareShots(cs, fs);
        for (const e of errs.filter((x) => x.width === w).slice(0, 5)) {
          strokeRect(diff, e.chrome, [0, 170, 0]);
          strokeRect(diff, e.flutter, [200, 0, 200]);
        }
        cells += `<figure><figcaption>Flutter ${w}</figcaption><img src="${jpg(fs)}"></figure>`;
        cells += `<figure><figcaption>diff ${w} (red: pixels; worst 5 boxes: green Chrome, magenta Flutter)</figcaption><img src="${jpg(diff)}"></figure>`;
        // (M6) the off mask: off pixels red, excluded (hooked) areas hatched blue, regions of A px or more outlined and
        // labelled with their element and family
        const ws = page.widths[w] as WidthScore;
        const cbAll = readBoxes(join(dir, `boxes.chrome.${w}.json`));
        const om = offPixels(cs, fs, px.T, px.A, hookRects(pi, cbAll));
        const mpic = maskPicture(cs, om);
        const regs = ws.status === "scored" ? ws.regions.slice(0, 12) : [];
        const fz = Math.max(10, Math.round(om.width / 32));
        const svg = `<svg viewBox="0 0 ${om.width} ${om.height}" preserveAspectRatio="none">${regs.map((g, k) => `<rect x="${g.x - 2}" y="${g.y - 2}" width="${g.w + 4}" height="${g.h + 4}" fill="none" stroke="#0a84ff" stroke-width="${Math.max(1.5, om.width / 260)}"/><text x="${g.x > om.width * 0.6 ? g.x + g.w : g.x}" text-anchor="${g.x > om.width * 0.6 ? "end" : "start"}" y="${Math.max(fz, g.y - 4)}" font-size="${fz}" fill="#0a50c0" stroke="#fff" stroke-width="${fz / 5}" paint-order="stroke">${k + 1} ${esc(g.id ?? "–")} ${esc(g.family ?? "?")}</text>`).join("")}</svg>`;
        const pxLine = ws.status === "scored" && ws.pixels ? `pixels_ok ${pct(ws.pixels_ok)} · ${ws.pixels.regions_n} regions · ${ws.pixels.off} px off` : "";
        cells += `<figure><figcaption>pixels ${w}: ${pxLine}</figcaption><div class="mask"><img src="${jpg(mpic)}">${svg}</div>${regs.length ? `<ol class="regs">${regs.map((g) => `<li>${esc(g.id ?? "–")} ${esc(g.tag ?? "")} · ${esc(g.family ?? "?")} · ${g.px} px at ${g.x},${g.y} ${g.w}×${g.h}</li>`).join("")}</ol>` : ""}</figure>`;
      } else cells += `<figure class="none"><figcaption>Flutter ${w}</figcaption><div>missing</div></figure>`;
      imgs += `<div class="shots">${cells}</div>`;
    }
    sheetRows.push({ page, imgs });
  }

  const sum = (k: "compared" | "ok" | "size_ok_count" | "carried_fails" | "root_fails" | "chrome_elements" | "chrome_only" | "flutter_only" | "scored" | "missing") =>
    widths.reduce((a, w) => a + perWidth[w]![k], 0);
  const allMae = widths.flatMap((w) => perWidth[w]!.mae);
  const scoredPages = pages.filter((p) => p.status !== "missing");
  const overall = {
    ...maskSummary(overallMask),
    pages_pass_all_frames: pages.filter(p => p.pass_all_frames).length,
    edges_ok: sum("compared") ? r4(sum("ok") / sum("compared")) : null,
    edges_ok_page_mean: scoredPages.length ? r4(scoredPages.reduce((a, p) => a + (p.edges_ok ?? 0), 0) / scoredPages.length) : null,
    edges_ok_of_chrome: sum("chrome_elements") ? r4(sum("ok") / sum("chrome_elements")) : null,
    own_edges_ok: sum("compared") ? r4((sum("compared") - sum("root_fails")) / sum("compared")) : null,
    size_ok: sum("compared") ? r4(sum("size_ok_count") / sum("compared")) : null,
    root_fails: sum("root_fails"),
    carried_fails: sum("carried_fails"),
    compared: sum("compared"),
    ok: sum("ok"),
    chrome_elements: sum("chrome_elements"),
    missing_ids: { chrome_only: sum("chrome_only"), flutter_only: sum("flutter_only") },
    mae: allMae.length ? r4(allMae.reduce((a, b) => a + b, 0) / allMae.length) : null,
    page_widths_scored: sum("scored"),
    page_widths_missing: sum("missing"),
    // Base frames at every requested width.
    pages_pass: scoredPages.filter((p) => p.pass).length,
    pages_pass_boxes: scoredPages.filter((p) => p.pass_boxes).length,
    pass_pct: pages.length ? r4(scoredPages.filter((p) => p.pass).length / pages.length) : null,
    pass_boxes_pct: pages.length ? r4(scoredPages.filter((p) => p.pass_boxes).length / pages.length) : null,
    pixels_ok: widths.reduce((a, w) => a + perWidth[w]!.pix_total, 0) ? r4(1 - widths.reduce((a, w) => a + perWidth[w]!.pix_off, 0) / widths.reduce((a, w) => a + perWidth[w]!.pix_total, 0)) : null,
    pixels_ok_page_mean: scoredPages.filter((p) => p.pixels_ok !== null).length ? r4(scoredPages.filter((p) => p.pixels_ok !== null).reduce((a, p) => a + p.pixels_ok, 0) / scoredPages.filter((p) => p.pixels_ok !== null).length) : null,
    page_widths_with_shots: widths.reduce((a, w) => a + perWidth[w]!.pix_frames, 0),
    page_widths_pass: widths.reduce((a, w) => a + perWidth[w]!.pass, 0),
    page_widths_pass_mean: widths.reduce((a, w) => a + perWidth[w]!.pass_mean, 0),
    page_widths_region_fail: widths.reduce((a, w) => a + perWidth[w]!.pass_mean - perWidth[w]!.pass, 0),
    page_widths_pass_boxes: widths.reduce((a, w) => a + perWidth[w]!.pass_boxes, 0),
  };
  // causes: element-widths failing (or missing) per cause, with the worst examples spread over pages
  const failing = Object.values(causes).reduce((a, c) => a + c.count, 0);
  const causeReport = Object.fromEntries(
    Object.entries(causes)
      .filter(([, c]) => c.count)
      .sort((a, b) => b[1].count - a[1].count)
      .map(([name, c]) => {
        const ex = c.examples.slice().sort((a, b) => (b.err ?? 0) - (a.err ?? 0));
        const picked: any[] = [];
        const pages = new Set<string>();
        for (const e of ex) if (picked.length < 8 && !pages.has(e.page)) { picked.push(e); pages.add(e.page); }
        return [name, { count: c.count, share: failing ? r4(c.count / failing) : 0, pages: new Set(c.examples.map((e) => e.page)).size, examples: picked }];
      }),
  );
  const report = {
    format: "h2f.report/1",
    set: setDir,
    generated: new Date().toISOString(),
    self,
    tolerance_px: tol,
    // (M6) the pixel score's constants
    pixel: { T: px.T, A: px.A, P: px.P, neighbourhood: "3x3, both ways, a blend of two neighbours matches" },
    widths,
    pages_total: pages.length,
    pages_scored: pages.filter((p) => p.status === "scored").length,
    pages_partial: pages.filter((p) => p.status === "partial").map((p) => p.id),
    pages_missing: pages.filter((p) => p.status === "missing").map((p) => p.id),
    overall,
    per_width: Object.fromEntries(
      widths.map((w) => {
        const pw = perWidth[w]!;
        return [w, {
          ...maskSummary(pw),
          edges_ok: pw.compared ? r4(pw.ok / pw.compared) : null,
          own_edges_ok: pw.compared ? r4((pw.compared - pw.root_fails) / pw.compared) : null,
          size_ok: pw.compared ? r4(pw.size_ok_count / pw.compared) : null,
          root_fails: pw.root_fails,
          carried_fails: pw.carried_fails,
          compared: pw.compared, ok: pw.ok, chrome_elements: pw.chrome_elements,
          missing_ids: { chrome_only: pw.chrome_only, flutter_only: pw.flutter_only },
          mae: pw.mae.length ? r4(pw.mae.reduce((a, b) => a + b, 0) / pw.mae.length) : null,
          pixels_ok: pw.pix_total ? r4(1 - pw.pix_off / pw.pix_total) : null, pass: pw.pass, pass_mean: pw.pass_mean, region_fail: pw.pass_mean - pw.pass, pass_boxes: pw.pass_boxes,
          pages_scored: pw.scored, pages_missing: pw.missing,
        }];
      }),
    ),
    excluded_hooked_ids: excludedHooked,
    excluded_br_ids: excludedBr,
    ...(withOracle
      ? {
          // (v2) the same measures per state frame and per motion frame (pages with an oracle.json)
          states: { pages: withOracle, ...aggOut(stateAgg), worst: stateFrames.sort((a, b) => (a.edges_ok ?? 0) - (b.edges_ok ?? 0) || (b.mae ?? 0) - (a.mae ?? 0)).slice(0, 20) },
          motion: { pages: withOracle, ...aggOut(motionAgg), per_time: Object.fromEntries(Object.entries(motionAt).map(([t, a]) => [t, aggOut(a)])) },
        }
      : {}),
    ...(sweepAgg.pages
      ? {
          // (M5) edges_ok over every sweep width of every page with a sweep; per width across the set
          sweep: {
            pages: sweepAgg.pages, pages_missing: sweepAgg.pages_missing, widths_scored: sweepAgg.widths_scored, widths_missing: sweepAgg.widths_missing,
            edges_ok: sweepAgg.compared ? r4(sweepAgg.ok / sweepAgg.compared) : null,
            edges_ok_of_chrome: sweepAgg.chrome_elements ? r4(sweepAgg.ok / sweepAgg.chrome_elements) : null,
            compared: sweepAgg.compared, ok: sweepAgg.ok, chrome_elements: sweepAgg.chrome_elements,
            worst_pages: pages.filter((p) => p.sweep?.edges_ok_of_chrome !== undefined && p.sweep.edges_ok_of_chrome !== null).sort((a, b) => a.sweep.edges_ok_of_chrome - b.sweep.edges_ok_of_chrome).slice(0, 10).map((p) => ({ id: p.id, edges_ok_of_chrome: p.sweep.edges_ok_of_chrome, worst_widths: p.sweep.worst_widths.slice(0, 3).map((x: any) => x.width) })),
            per_width: Object.fromEntries(Object.entries(sweepAt).sort((a, b) => Number(a[0]) - Number(b[0])).map(([w, a]) => [w, { edges_ok: a.compared ? r4(a.ok / a.compared) : null, edges_ok_of_chrome: a.chrome_elements ? r4(a.ok / a.chrome_elements) : null, pages: a.pages }])),
          },
        }
      : {}),
    causes: causeReport,
    // (M6) regions by likely family (base frames; each page-width's 20 largest regions), with the largest examples
    families: Object.fromEntries(Object.entries(families).sort((a, b) => b[1].px - a[1].px).map(([k, f]) => {
      const seen = new Set<string>();
      const ex = f.examples.sort((a, b) => b.px - a.px).filter((e) => !seen.has(e.page) && seen.add(e.page)).slice(0, 8);
      return [k, { regions: f.regions, px: f.px, pages: f.pages.size, examples: ex }];
    })),
    worst_pixel_pages: scoredPages.filter((p) => p.pixels_ok !== null).sort((a, b) => a.pixels_ok - b.pixels_ok).slice(0, 10).map((p) => ({ id: p.id, pixels_ok: p.pixels_ok, regions: p.regions_n, pass_boxes: p.pass_boxes })),
    // worst: fewest Chrome elements right (a missing one counts against), then the larger pixel difference
    worst_pages: scoredPages.slice().sort((a, b) => (a.edges_ok_of_chrome ?? 0) - (b.edges_ok_of_chrome ?? 0) || (b.mae ?? 0) - (a.mae ?? 0)).slice(0, 10).map((p) => ({
      id: p.id, edges_ok: p.edges_ok, edges_ok_of_chrome: p.edges_ok_of_chrome, mae: p.mae,
      top_causes: Object.entries(p.causes as Record<string, number>).slice(0, 3).map(([cause, count]) => ({ cause, count })),
    })),
    pages,
  };
  const name = self ? "report.self.json" : "report.json";
  writeFileSync(join(out, name), JSON.stringify(report, null, 1) + "\n");

  // the sheet: worst pages first, then the missing ones
  sheetRows.sort((a, b) => {
    const ka = a.page.status === "missing" ? 2 : 1, kb = b.page.status === "missing" ? 2 : 1;
    return ka - kb || (a.page.edges_ok ?? 0) - (b.page.edges_ok ?? 0) || (a.page.pixels_ok ?? 1) - (b.page.pixels_ok ?? 1) || a.page.id.localeCompare(b.page.id);
  });
  const rows = sheetRows.map(({ page, imgs }) => {
    const widthsLine = widths
      .map((w) => {
        const s = page.widths[w] as WidthScore;
        return s.status === "scored"
          ? `<span>${w}: <b>${pct(s.edges_ok)}</b> of ${s.compared} · full MAE ${s.mae ?? "–"} · masked MAE ${s.masked_mae ?? "–"} (${s.excluded_px ?? "–"} px excluded; ${s.pass ? "pass" : "fail"}) · only Chrome ${s.missing.chrome_only.length}, only Flutter ${s.missing.flutter_only.length}</span>`
          : `<span class="miss">${w}: missing</span>`;
      })
      .join(" ");
    const worst = page.worst.length
      ? `<table><tr><th>id</th><th>tag</th><th>cause</th><th>w</th><th>err</th><th>Δ left, top, right, bottom</th><th>Chrome</th><th>Flutter</th></tr>${page.worst
          .slice(0, 10)
          .map((e: ElementErr) => `<tr><td>${e.id}</td><td>${esc(e.tag ?? "")}</td><td>${esc(e.cause ?? "")}</td><td>${e.width}</td><td>${e.err}</td><td>${e.edges.join(", ")}</td><td>${e.chrome.join(", ")}</td><td>${e.flutter.join(", ")}</td></tr>`)
          .join("")}</table>`
      : "";
    const stateLine = page.states && Object.keys(page.states).length
      ? `<p class="c">states: ${Object.entries(page.states as Record<string, Record<string, any>>).slice(0, 40).map(([k, ws]) => `<span>${esc(k)} ${widths.map((w) => (ws[w]?.status === "missing" ? "–" : pct(ws[w]?.edges_ok))).join("/")}</span>`).join(" · ")}</p>`
      : "";
    const motionLine = page.motion && Object.keys(page.motion).length
      ? `<p class="c">motion (lowest frame): ${Object.entries(page.motion as Record<string, Record<string, Record<string, any>>>).slice(0, 40).map(([k, ws]) => { const v = Object.values(ws).flatMap((f) => Object.values(f)).filter((x: any) => x.status !== "missing").map((x: any) => x.edges_ok as number); return `<span>${esc(k)} ${v.length ? pct(Math.min(...v)) : "–"}</span>`; }).join(" · ")}</p>`
      : "";
    const sweepLine = page.sweep
      ? `<p class="c">sweep: ${page.sweep.status === "missing" ? `<span class="miss">${esc(page.sweep.reason ?? "missing")}</span>` : `<b>${pct(page.sweep.edges_ok_of_chrome)}</b> over ${page.sweep.widths_scored} widths · worst ${page.sweep.worst_widths.map((x: any) => `${x.width}: ${pct(x.edges_ok_of_chrome)}`).join(", ")}`}</p>`
      : "";
    const causeLine = Object.keys(page.causes).length ? `<p class="c">causes: ${Object.entries(page.causes as Record<string, number>).map(([c, n]) => `<span>${esc(c)} <b>${n}</b></span>`).join(" · ")}</p>` : "";
    return `<section id="${esc(page.id)}"><h2>${esc(page.id)} <small>${page.status} · <b class="${page.pass ? "ok" : "no"}">${page.pass === null ? "pass –" : page.pass ? "pass" : "fail"}</b> (boxes ${page.pass_boxes ? "pass" : "fail"}) · edges_ok ${pct(page.edges_ok)} · pixels_ok ${page.pixels_ok === null ? "–" : pct(page.pixels_ok)} · ${page.regions_n} regions · full MAE ${page.mae ?? "–"} · masked MAE ${page.masked_mae?.toFixed(4) ?? "–"}</small></h2><p class="w">${widthsLine}</p>${causeLine}${sweepLine}${stateLine}${motionLine}${imgs}${worst}</section>`;
  });
  const o = report.overall;
  const html = `<!doctype html><html><head><meta charset="utf-8"><title>h2f guard: ${esc(basename(setDir))}${self ? " (self-check)" : ""}</title><style>
body{font:13px/1.4 -apple-system,system-ui,sans-serif;margin:24px;color:#222;background:#fafafa}
h1{font-size:20px} h2{font-size:15px;margin:28px 0 4px} small{color:#666;font-weight:normal}
.sum td,.sum th{padding:2px 10px;text-align:left} .w span{margin-right:14px} .miss{color:#b00}
.c span{margin-right:4px} .causes td,.causes th{padding:2px 8px} .shots{display:flex;gap:12px;align-items:flex-start} figure{margin:0} figcaption{color:#555;font-size:11px;margin-bottom:2px}
img{width:300px;border:1px solid #ccc;display:block} figure.none div{width:300px;height:120px;border:1px dashed #c99;color:#b00;display:flex;align-items:center;justify-content:center}
table{border-collapse:collapse;margin-top:6px;font-size:11px} td,th{border:1px solid #ddd;padding:1px 6px;text-align:left}
section{border-top:1px solid #ddd;padding-top:4px}
.mask{position:relative;width:300px} .mask img{width:300px} .mask svg{position:absolute;left:1px;top:1px;width:300px;height:calc(100% - 2px)}
ol.regs{margin:4px 0 0 0;padding-left:18px;font-size:11px;color:#333;max-width:300px} .ok{color:#080} .no{color:#b00}
</style></head><body>
<h1>h2f guard · ${esc(basename(setDir))}${self ? " · self-check (Chrome vs Chrome)" : ""}</h1>
<p>${esc(report.generated)} · tolerance ${tol} px · widths ${widths.join(", ")} · pages ${report.pages_total}: ${report.pages_scored} scored, ${report.pages_partial.length} partial, ${report.pages_missing.length} missing (no Flutter boxes)</p>
<table class="sum"><tr><th>pass (full-frame MAE &lt; 2, no region of ${REGION_FAIL_PX} px or more)</th><td><b>${o.pages_pass}/${report.pages_total}</b> pages (${pct(o.pass_pct)}) · boxes only ${o.pages_pass_boxes}/${report.pages_total} (${pct(o.pass_boxes_pct)})</td></tr>
<tr><th>pixels_ok (pooled)</th><td><b>${pct(o.pixels_ok)}</b> · page mean ${pct(o.pixels_ok_page_mean)} · ${o.page_widths_with_shots} page-widths with shots · T ${px.T}, A ${px.A} px, P ${px.P}</td></tr>
<tr><th>edges_ok (pooled)</th><td><b>${pct(o.edges_ok)}</b> (${o.ok}/${o.compared})</td></tr>
<tr><th>own_edges_ok (non-cascading)</th><td><b>${pct(o.own_edges_ok)}</b> (${o.root_fails} root fails · ${o.carried_fails} carried) · size_ok <b>${pct(o.size_ok)}</b></td></tr>
<tr><th>edges_ok (page mean)</th><td>${pct(o.edges_ok_page_mean)}</td></tr>
<tr><th>ok of all Chrome elements</th><td>${pct(o.edges_ok_of_chrome)} (${o.ok}/${o.chrome_elements})</td></tr>
<tr><th>missing ids</th><td>Chrome only ${o.missing_ids.chrome_only} · Flutter only ${o.missing_ids.flutter_only}</td></tr>
<tr><th>Base RGB MAE</th><td>full ${o.mae ?? "–"} · masked ${o.masked_mae?.toFixed(4) ?? "–"} · ${o.excluded_px} px excluded</td></tr>
${widths.map((w) => { const p = report.per_width[w]!; return `<tr><th>${w}</th><td>${pct(p.edges_ok)} · full MAE ${p.mae ?? "–"} · masked MAE ${p.masked_mae?.toFixed(4) ?? "–"} · ${p.excluded_px} px excluded · scored ${p.pages_scored}, missing ${p.pages_missing}</td></tr>`; }).join("")}
<tr><th>left out</th><td>${report.excluded_hooked_ids} ids under status-bar / home-indicator · ${report.excluded_br_ids} br</td></tr>
${(report as any).sweep ? `<tr><th>sweep (${(report as any).sweep.pages} pages, ${(report as any).sweep.widths_scored} page-widths, ${(report as any).sweep.widths_missing} missing)</th><td><b>${pct((report as any).sweep.edges_ok_of_chrome)}</b> of Chrome elements · ${pct((report as any).sweep.edges_ok)} of compared · worst ${Object.entries((report as any).sweep.per_width as Record<string, any>).sort((a, b) => (a[1].edges_ok_of_chrome ?? 0) - (b[1].edges_ok_of_chrome ?? 0)).slice(0, 5).map(([w, a]) => `${w}: ${pct(a.edges_ok_of_chrome)}`).join(", ")}</td></tr>` : ""}
${(report as any).states ? `<tr><th>states (${(report as any).states.frames_scored} frames, ${(report as any).states.frames_missing} missing)</th><td><b>${pct((report as any).states.edges_ok)}</b> · mae ${(report as any).states.mae ?? "–"}</td></tr><tr><th>motion (${(report as any).motion.frames_scored} frames, ${(report as any).motion.frames_missing} missing)</th><td><b>${pct((report as any).motion.edges_ok)}</b> · mae ${(report as any).motion.mae ?? "–"} · ${PCTS.map((t) => `t${t} ${pct((report as any).motion.per_time[`t${t}`].edges_ok)}`).join(" · ")}</td></tr>` : ""}
</table>
<h2>Failing elements by likely cause <small>(element-widths; first match: root/frame, carried by parent or sibling, svg/img, text, absolute/relative, flex/grid item, block flow; missing = Chrome only)</small></h2>
<table class="causes"><tr><th>cause</th><th>count</th><th>share</th><th>pages</th><th>examples (page id tag @width err)</th></tr>${Object.entries(report.causes).map(([c, v]: [string, any]) => `<tr><td>${esc(c)}</td><td>${v.count}</td><td>${pct(v.share)}</td><td>${v.pages}</td><td>${v.examples.slice(0, 4).map((e: any) => `<a href="#${esc(e.page)}">${esc(e.page)}</a> ${e.id} ${esc(e.tag ?? "")} @${e.width}${e.err !== undefined ? " " + e.err : ""}`).join("<br>")}</td></tr>`).join("")}</table>
<h2>Pixel regions by likely family <small>(base frames; up to 20 largest regions per page-width)</small></h2>
<table class="causes"><tr><th>family</th><th>regions</th><th>px</th><th>pages</th><th>largest (page element @width px)</th></tr>${Object.entries((report as any).families).map(([k, f]: [string, any]) => `<tr><td>${esc(k)}</td><td>${f.regions}</td><td>${f.px}</td><td>${f.pages}</td><td>${f.examples.slice(0, 4).map((e: any) => `<a href="#${esc(e.page)}">${esc(e.page)}</a> ${esc(e.id ?? "–")} ${esc(e.tag ?? "")} @${e.width} ${e.px}`).join("<br>")}</td></tr>`).join("")}</table>
<h2>Worst 10 pages and their top causes</h2>
<table class="causes"><tr><th>page</th><th>edges_ok</th><th>mae</th><th>top causes</th></tr>${report.worst_pages.map((p: any) => `<tr><td><a href="#${esc(p.id)}">${esc(p.id)}</a></td><td>${pct(p.edges_ok)} (of Chrome ${pct(p.edges_ok_of_chrome)})</td><td>${p.mae ?? "–"}</td><td>${p.top_causes.map((c: any) => `${esc(c.cause)} ${c.count}`).join(" · ")}</td></tr>`).join("")}</table>
${rows.join("\n")}
</body></html>`;
  writeFileSync(join(out, self ? "sheet.self.html" : "sheet.html"), html);
  console.log(JSON.stringify({ report: join(out, name), sheet: join(out, self ? "sheet.self.html" : "sheet.html"), pages: report.pages_total, scored: report.pages_scored, missing: report.pages_missing.length, overall }));
}

if (import.meta.main) main();
