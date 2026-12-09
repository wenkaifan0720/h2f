/**
 * One-time: turns the raw answers of scripts/fallback-probe.ts into src/sysfallback.json.
 *   bun scripts/fallback-table.ts <raw.json>...
 * Bases read from the raw answers:
 * - web: a web face that has one character only (a subset), so Chrome asks the system fallback for every other one;
 *   web faces with fuller repertoires agree except for a few dozen rare characters, where CoreText's answer depends on
 *   the base face's own repertoire;
 * - web-mono: the same for a monospace web face (post.isFixedPitch);
 * - <family>: a system family at 400 normal, written where it differs from web (its own characters left out);
 * - web@<weight>[italic]: the weight and style variants: the map from the 400 face to the face at that weight and style
 *   (the most common, over all characters), and the characters where a web face's answer differs from that map.
 */
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { encodeRanges } from "../src/fallback.ts";

const raws = process.argv.slice(2).map((p) => JSON.parse(readFileSync(p, "utf8")));
const all: Record<string, Record<string, string>> = {};
for (const r of raws) {
  for (const [key, answers] of Object.entries(r.result)) Object.assign(all[key] ??= {}, answers);
}
const WEB = Object.keys(all).find((k) => /^web:jost-min$/.test(k))!, MONO = Object.keys(all).find((k) => /^web:mono-min$/.test(k))!;
if (!WEB || !MONO) throw new Error("the raw answers need web:jost-min and web:mono-min");
const sys = JSON.parse(readFileSync(fileURLToPath(new URL("../src/sysfonts.json", import.meta.url)), "utf8"));
const famOf = new Map<string, string>(sys.faces.map((f: any) => [f.ps, f.family.toLowerCase()]));
const keysAll = [...new Set(Object.values(all).flatMap((r) => Object.keys(r)))];
const sweep = keysAll.filter((h) => !h.endsWith("t")).map((h) => parseInt(h, 16)).sort((a, b) => a - b);
const textSweep = keysAll.filter((h) => h.endsWith("t")).map((h) => parseInt(h, 16)).sort((a, b) => a - b);
let textKeys = false;
const answer = (k: string, cp: number): string | null => {
  const v = all[k]?.[cp.toString(16) + (textKeys ? "t" : "")];
  if (!v || v === "-") return null;
  return v.split("+").find((p) => p !== "@web") ?? null;
};
const ps: string[] = [], psIdx = new Map<string, number>();
const idx = (p: string) => { let i = psIdx.get(p); if (i === undefined) { i = ps.length; ps.push(p); psIdx.set(p, i); } return i; };
/** runs over the sweep: a run takes the characters between two swept ones with the same answer */
const runsOf = (ans: (cp: number) => string | null) => {
  const ranges: [number, number][] = [], tags: number[] = [];
  let open = false;
  for (const cp of textKeys ? textSweep : sweep) {
    const a = ans(cp);
    if (a === null) { open = false; continue; }
    const t = idx(a);
    if (open && tags[tags.length - 1] === t) ranges[ranges.length - 1]![1] = cp;
    else { ranges.push([cp, cp]); tags.push(t); }
    open = true;
  }
  return encodeRanges(ranges, tags);
};
const web = (cp: number) => answer(WEB, cp);
const classes: Record<string, string> = { web: runsOf(web) };
classes["web-mono"] = runsOf((cp) => { const a = answer(MONO, cp); return a !== null && a !== web(cp) ? a : null; });
for (const k of Object.keys(all)) {
  if (k.startsWith("web:") || k.includes("@")) continue;
  classes[k] = runsOf((cp) => { const a = answer(k, cp); return a !== null && famOf.get(a) !== k && a !== web(cp) ? a : null; });
}
// text presentation (VS15) on an Emoji_Presentation character: the same classes over those characters
textKeys = true;
const textClasses: Record<string, string> = { web: runsOf(web) };
textClasses["web-mono"] = runsOf((cp) => { const a = answer(MONO, cp); return a !== null && a !== web(cp) ? a : null; });
for (const k of Object.keys(all)) {
  if (k.startsWith("web:") || k.includes("@")) continue;
  textClasses[k] = runsOf((cp) => { const a = answer(k, cp); return a !== null && famOf.get(a) !== k && a !== web(cp) ? a : null; });
}
textKeys = false;
const variants: Record<string, Record<string, number>> = {}, exceptions: Record<string, string> = {};
for (const k of Object.keys(all)) {
  const m = /^web:jost-min@(\d+)?(italic)?$/.exec(k);
  if (!m) continue;
  const key = (m[1] ?? "400") + (m[2] ? "i" : "");
  const count = new Map<string, Map<string, number>>();
  for (const cp of sweep) { const a = web(cp), b = answer(k, cp); if (a === null || b === null) continue; const c = count.get(a) ?? new Map(); c.set(b, (c.get(b) ?? 0) + 1); count.set(a, c); }
  const map: Record<string, number> = {};
  for (const [a, c] of count) { const best = [...c].sort((x, y) => y[1] - x[1])[0]![0]; map[idx(a)] = idx(best); }
  variants[key] = map;
  exceptions[key] = runsOf((cp) => { const a = web(cp), b = answer(k, cp); if (a === null || b === null) return null; const via = ps[map[idx(a)] ?? idx(a)]; return via === b ? null : b; });
}
const out = {
  about: "Chrome's macOS system fallback (FontCache::PlatformFallbackFontForCharacter: CoreText's CTFontCreateForString from the primary face, then the face of that family nearest the weight and style): the face that draws a character no family of the list has, by PostScript name (ps[i]). Recorded once from Chrome probes (h2f/reader/scripts/fallback-probe.ts, one span per character of a sweep of common blocks, CDP CSS.getPlatformFontsForNode; then scripts/fallback-table.ts). classes.web: runs gap.length:i (base 36, as sysfonts-cmap.json) for a web face; classes.web-mono for a monospace web face and classes.<family> for a system family, where they differ from web; variants[weight + i for italic]: the 400 face's index to the face's at that weight and style (a face not in it: the face of its family nearest by CoreText weight); exceptions[...]: characters where a web face's answer differs from that map (taken for any class whose 400 answer is web's); textClasses: as classes, for an Emoji_Presentation character followed by VS15 (text presentation).",
  chrome: raws[0].chrome,
  ps,
  classes,
  textClasses,
  variants,
  exceptions,
};
writeFileSync(fileURLToPath(new URL("../src/sysfallback.json", import.meta.url)), JSON.stringify(out) + "\n");
console.log(JSON.stringify({ sweep: sweep.length, ps: ps.length, classes: Object.fromEntries(Object.entries(classes).map(([k, v]) => [k, v ? v.split(",").length : 0])), bytes: JSON.stringify(out).length }));
