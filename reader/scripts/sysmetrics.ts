// Records, once, what the reader needs from each face in src/sysfonts.json, from the face files on the machine the table
// was recorded on: the metrics font-relative units need (ch: the advance of "0"; ex: the x-height; per em), kept in
// sysfonts.json, and the characters each face has glyphs for, kept in src/sysfonts-cmap.json. The reader reads the
// tables only, never the machine's font files.
// and the family name Chrome reports for each face (name, when it is not the family CSS matches by).
//   bun h2f/reader/scripts/sysmetrics.ts [--add <faces.json>] [--names <family-names.json>]
// --add: faces from h2f/resolver/src/sysfaces.py over more folders (the font assets macOS downloads, under
// /System/Library/AssetsV2, which the resolver's system face index reads after the other folders), appended where their
// PostScript name is new.
// --names: Chrome's answers from scripts/family-probe.ts, taken over the rule (familyNameOf) for the faces it loaded.
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { familyNameOf, fontInfo, rangesOf } from "../src/cmap.ts";
import { encodeRanges } from "../src/fallback.ts";

const path = fileURLToPath(new URL("../src/sysfonts.json", import.meta.url));
const cmapPath = fileURLToPath(new URL("../src/sysfonts-cmap.json", import.meta.url));
const table = JSON.parse(readFileSync(path, "utf8"));
const addAt = process.argv.indexOf("--add");
let added = 0;
if (addAt > 0) {
  const have = new Set(table.faces.map((f: any) => f.ps));
  for (const f of JSON.parse(readFileSync(process.argv[addAt + 1]!, "utf8"))) if (f.ps && !have.has(f.ps)) { have.add(f.ps); table.faces.push({ ps: f.ps, family: f.family, weight: f.weight, style: f.style, file: f.file, index: f.index }); added++; }
}
const namesAt = process.argv.indexOf("--names");
const probed = new Map<string, string>();
if (namesAt > 0) for (const row of JSON.parse(readFileSync(process.argv[namesAt + 1]!, "utf8"))) { const hit = String(row.chrome ?? "").split("+").find((x: string) => x.endsWith("/" + row.ps)); if (hit) probed.set(row.ps, hit.slice(0, hit.lastIndexOf("/"))); }
let named = 0, fromProbe = 0;
const r = (x: number | null) => (x === null ? null : Math.round(x * 1e6) / 1e6);
let n = 0, missing = 0;
const cmaps: string[] = [], seen = new Map<string, number>(), of: Record<string, number> = {};
for (const f of table.faces) {
  const info = fontInfo(f.file, f.index ?? 0);
  const ranges = rangesOf(f.file, f.index ?? 0);
  const reported = probed.get(f.ps) ?? familyNameOf(f.file, f.index ?? 0);
  if (probed.has(f.ps) && probed.get(f.ps) !== familyNameOf(f.file, f.index ?? 0)) fromProbe++;
  if (reported && reported !== f.family) { f.name = reported; named++; } else delete f.name;
  if (!info || !ranges) { missing++; f.zero = null; f.xHeight = null; continue; }
  f.zero = r(info.zero);
  f.xHeight = r(info.xHeight);
  if (info.fixed) f.fixed = true; else delete f.fixed;
  const enc = encodeRanges(ranges);
  let k = seen.get(enc);
  if (k === undefined) { k = cmaps.length; cmaps.push(enc); seen.set(enc, k); }
  of[f.ps] = k;
  n++;
}
table.about = String(table.about).replace(/ zero and xHeight:.*$/, "").replace(/ Faces from \/System\/Library\/AssetsV2.*$/, "") +
  (addAt > 0 || /AssetsV2/.test(String(table.about)) ? " Faces from /System/Library/AssetsV2 (the font assets macOS downloads) follow, as the resolver's index reads them last." : "") +
  " zero and xHeight: the advance of \"0\" and the x-height per em (ch, ex); fixed: post.isFixedPitch; name: the family Chrome reports for the face (CDP familyName, name ID 1), where it is not family; recorded with h2f/reader/scripts/sysmetrics.ts.";
writeFileSync(path, JSON.stringify(table) + "\n");
const cmapTable = {
  about: "The characters each face of sysfonts.json has glyphs for (its cmap's Unicode subtable), recorded once with h2f/reader/scripts/sysmetrics.ts: cmaps[of[PostScript name]], as ranges, each written gap.length in base 36 (gap: from the end of the range before; length: last minus first, left out when 0).",
  of,
  cmaps,
};
writeFileSync(cmapPath, JSON.stringify(cmapTable) + "\n");
console.log(JSON.stringify({ faces: table.faces.length, added, read: n, missing, cmaps: cmaps.length, named, fromProbe }));
