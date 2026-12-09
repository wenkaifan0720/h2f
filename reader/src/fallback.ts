/**
 * Per-character faces for system families and Chrome's macOS system fallback, from tables recorded once (the reader
 * opens no font file of the machine):
 * - sysfonts-cmap.json: the characters each system face has glyphs for (scripts/sysmetrics.ts);
 * - sysfallback.json: the face Chrome's system fallback draws a character with when no family of the list has it
 *   (scripts/fallback-probe.ts, then scripts/fallback-table.ts), by the class of the primary face (a web face, a
 *   monospace web face, or a system family), and its weight and style.
 */
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** [first, last] ranges as written in the tables: gap.length in base 36, comma-separated (gap from the range before) */
export function encodeRanges(ranges: [number, number][], tags?: number[]): string {
  let prev = -1;
  return ranges.map(([a, z], i) => {
    const s = (a - prev - 1).toString(36) + (z > a ? "." + (z - a).toString(36) : "") + (tags ? ":" + tags[i]!.toString(36) : "");
    prev = z;
    return s;
  }).join(",");
}
type Runs = { lo: Int32Array; hi: Int32Array; tag: Int32Array };
export function decodeRanges(s: string): Runs {
  const parts = s ? s.split(",") : [];
  const lo = new Int32Array(parts.length), hi = new Int32Array(parts.length), tag = new Int32Array(parts.length);
  let prev = -1;
  parts.forEach((p, i) => {
    const [range, t] = p.split(":");
    const [g, l] = range!.split(".");
    lo[i] = prev + 1 + parseInt(g!, 36);
    hi[i] = lo[i]! + (l ? parseInt(l, 36) : 0);
    tag[i] = t ? parseInt(t, 36) : 0;
    prev = hi[i]!;
  });
  return { lo, hi, tag };
}
/** the index of the run holding cp, or -1 */
function find(r: Runs, cp: number): number {
  let a = 0, z = r.lo.length - 1;
  while (a <= z) {
    const m = (a + z) >> 1;
    if (cp < r.lo[m]!) z = m - 1;
    else if (cp > r.hi[m]!) a = m + 1;
    else return m;
  }
  return -1;
}
const own = (name: string) => JSON.parse(readFileSync(fileURLToPath(new URL("./" + name, import.meta.url)), "utf8"));

let cmapTable: { of: Record<string, number>; cmaps: string[] } | null = null;
const decoded = new Map<number, Runs>();
/** whether a system face (by PostScript name) has a glyph for cp; null when the table has no cmap for it */
export function sysCoverage(ps: string): ((cp: number) => boolean) | null {
  cmapTable ??= own("sysfonts-cmap.json");
  const k = cmapTable!.of[ps];
  if (k === undefined) return null;
  let r = decoded.get(k);
  if (!r) { r = decodeRanges(cmapTable!.cmaps[k]!); decoded.set(k, r); }
  const runs = r;
  return (cp) => find(runs, cp) >= 0;
}

type FallbackTable = { ps: string[]; classes: Record<string, string>; textClasses: Record<string, string>; variants: Record<string, Record<string, number>>; exceptions: Record<string, string> };
let fb: { t: FallbackTable; classes: Map<string, Runs>; textClasses: Map<string, Runs>; exceptions: Map<string, Runs> } | null = null;
const table = () => {
  if (fb) return fb;
  const t = own("sysfallback.json") as FallbackTable;
  fb = { t, classes: new Map(Object.entries(t.classes).map(([k, v]) => [k, decodeRanges(v)])), textClasses: new Map(Object.entries(t.textClasses ?? {}).map(([k, v]) => [k, decodeRanges(v)])), exceptions: new Map(Object.entries(t.exceptions).map(([k, v]) => [k, decodeRanges(v)])) };
  return fb;
};
/** the classes the fallback table has (system families lower case, "web", "web-mono") */
export const fallbackClass = (name: string) => (table().classes.has(name) ? name : null);
/** CoreText's weights for CSS's hundreds (NSFontWeight: ultra light -0.8 … black 0.62) */
const CT_WEIGHT: Record<number, number> = { 100: -0.8, 200: -0.6, 300: -0.4, 400: 0, 500: 0.23, 600: 0.3, 700: 0.4, 800: 0.56, 900: 0.62 };
const ctWeight = (w: number) => { const h = Math.min(900, Math.max(100, Math.round(w / 100) * 100)); return CT_WEIGHT[h]!; };
export type SiblingFace = { ps: string; weight: string; style: string };
/** The PostScript name of the face Chrome's system fallback draws cp with, for a primary face of this class at this
 * weight and style; null when the table has no answer for cp. A class other than web holds only where it differs from
 * web. The weight is taken to the nearest hundred. At a weight or style other than 400 normal: the characters recorded
 * for a web face there (where the class's 400 answer is web's), else the 400 face's variant from the table, else the
 * face of its family (siblings) nearest by style, then by CoreText weight, among those that have cp
 * (CreateCopyWithTraitsAndWeightFromFont). */
export function systemFallback(cls: string, cp: number, weight: number, italic: boolean, siblings?: (ps: string) => SiblingFace[], covers?: (ps: string, cp: number) => boolean, textPresentation = false): string | null {
  const { t, exceptions } = table();
  // text presentation asked for (VS15): the text classes where they hold the character
  const layer = textPresentation && find(table().textClasses.get("web")!, cp) >= 0 ? table().textClasses : table().classes;
  const classes = layer;
  const web = classes.get("web")!;
  const wi = find(web, cp);
  const webIdx = wi >= 0 ? web.tag[wi]! : -1;
  let idx = -1;
  const own = cls !== "web" ? classes.get(cls) : undefined;
  if (own) { const i = find(own, cp); if (i >= 0) idx = own.tag[i]!; }
  if (idx < 0) idx = webIdx;
  if (idx < 0) return null;
  const w = Math.min(900, Math.max(100, Math.round(weight / 100) * 100));
  const key = String(w) + (italic ? "i" : "");
  if (key === "400") return t.ps[idx] ?? null;
  if (idx === webIdx && layer === table().classes) {
    const ex = exceptions.get(key);
    if (ex) { const i = find(ex, cp); if (i >= 0) return t.ps[ex.tag[i]!] ?? null; }
  }
  const v = t.variants[key]?.[idx];
  if (v !== undefined) return t.ps[v] ?? null;
  const base = t.ps[idx]!;
  const sibs = siblings?.(base) ?? [];
  const want = ctWeight(weight);
  const span = (f: SiblingFace) => f.weight.split(/\s+/).map(Number);
  const dist = (f: SiblingFace) => { const [lo, hi = lo] = span(f); return weight >= lo! && weight <= hi! ? 0 : Math.min(Math.abs(ctWeight(lo!) - want), Math.abs(ctWeight(hi!) - want)); };
  const pool = sibs.filter((f) => !covers || covers(f.ps, cp));
  const same = pool.filter((f) => (f.style !== "normal") === italic);
  const best = [...(same.length ? same : pool)].sort((a, b) => dist(a) - dist(b))[0];
  return best?.ps ?? base;
}
