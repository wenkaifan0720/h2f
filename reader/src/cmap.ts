/**
 * What the reader needs from a font file (TrueType/OpenType sfnt, or one face of a collection): which characters it has
 * glyphs for (cmap formats 12, 4, 6, 0) and the metrics font-relative units use (the advance of "0" for ch, the
 * x-height for ex), per em.
 * Chrome falls back character by character: a face that lacks a character passes it to the next family in the list,
 * and that family's face is loaded too (document.fonts lists it loaded).
 */
import { readFileSync } from "node:fs";
import { inflateSync } from "node:zlib";

export type Coverage = (cp: number) => boolean;
export type FontInfo = { glyph: (cp: number) => number; zero: number | null; xHeight: number | null; line: { ascent: number; descent: number; gap: number } | null; fixed: boolean };
const cache = new Map<string, FontInfo | null>();

/** null when the file has no readable font tables: coverage is unknown */
export function fontInfo(file: string, index = 0): FontInfo | null {
  const key = file + "#" + index;
  if (cache.has(key)) return cache.get(key)!;
  let info: FontInfo | null = null;
  try { info = parse(readFileSync(file), index); } catch { info = null; }
  cache.set(key, info);
  return info;
}
export function coverageOf(file: string, index = 0): Coverage | null {
  const info = fontInfo(file, index);
  return info ? (cp) => info.glyph(cp) !== 0 : null;
}

/** Mac OS Roman, 0x80 to 0xff */
const MAC_ROMAN = [
  0xc4, 0xc5, 0xc7, 0xc9, 0xd1, 0xd6, 0xdc, 0xe1, 0xe0, 0xe2, 0xe4, 0xe3, 0xe5, 0xe7, 0xe9, 0xe8,
  0xea, 0xeb, 0xed, 0xec, 0xee, 0xef, 0xf1, 0xf3, 0xf2, 0xf4, 0xf6, 0xf5, 0xfa, 0xf9, 0xfb, 0xfc,
  0x2020, 0xb0, 0xa2, 0xa3, 0xa7, 0x2022, 0xb6, 0xdf, 0xae, 0xa9, 0x2122, 0xb4, 0xa8, 0x2260, 0xc6, 0xd8,
  0x221e, 0xb1, 0x2264, 0x2265, 0xa5, 0xb5, 0x2202, 0x2211, 0x220f, 0x3c0, 0x222b, 0xaa, 0xba, 0x3a9, 0xe6, 0xf8,
  0xbf, 0xa1, 0xac, 0x221a, 0x192, 0x2248, 0x2206, 0xab, 0xbb, 0x2026, 0xa0, 0xc0, 0xc3, 0xd5, 0x152, 0x153,
  0x2013, 0x2014, 0x201c, 0x201d, 0x2018, 0x2019, 0xf7, 0x25ca, 0xff, 0x178, 0x2044, 0x20ac, 0x2039, 0x203a, 0xfb01, 0xfb02,
  0x2021, 0xb7, 0x201a, 0x201e, 0x2030, 0xc2, 0xca, 0xc1, 0xcb, 0xc8, 0xcd, 0xce, 0xcf, 0xcc, 0xd3, 0xd4,
  0xf8ff, 0xd2, 0xda, 0xdb, 0xd9, 0x131, 0x2c6, 0x2dc, 0xaf, 0x2d8, 0x2d9, 0x2da, 0xb8, 0x2dd, 0x2db, 0x2c7,
];
/** The family name Chrome reports for a face (CDP's familyName, page.json fonts): CoreText's, which is the face's name
 * ID 1 (its legacy family, "Avenir Next Medium") from the Macintosh English record, else from the Windows English one,
 * and only what follows a "+" ("YuMincho +36p Kana" is "36p Kana"). Probed in Chrome 156 over every system face it
 * loads (scripts/family-probe.ts): 800 of 802. null when the file is not an sfnt read here. */
export function familyNameOf(file: string, index = 0): string | null {
  let b: Buffer;
  try { b = readFileSync(file); } catch { return null; }
  let base = 0;
  if (b.toString("latin1", 0, 4) === "ttcf") {
    if (index >= b.readUInt32BE(8)) return null;
    base = b.readUInt32BE(12 + index * 4);
  }
  let name: number | undefined;
  for (let i = 0, n = b.readUInt16BE(base + 4); i < n; i++) { const r = base + 12 + i * 16; if (b.toString("latin1", r, r + 4) === "name") name = b.readUInt32BE(r + 8); }
  if (name === undefined) return null;
  const count = b.readUInt16BE(name + 2), strings = name + b.readUInt16BE(name + 4);
  let mac: string | null = null, win: string | null = null;
  for (let i = 0; i < count; i++) {
    const r = name + 6 + i * 12;
    const pid = b.readUInt16BE(r), eid = b.readUInt16BE(r + 2), lang = b.readUInt16BE(r + 4), id = b.readUInt16BE(r + 6), len = b.readUInt16BE(r + 8), off = b.readUInt16BE(r + 10);
    if (id !== 1) continue;
    const bytes = b.subarray(strings + off, strings + off + len);
    if (pid === 1 && eid === 0 && lang === 0 && mac === null) mac = String.fromCodePoint(...[...bytes].map((x) => (x < 0x80 ? x : MAC_ROMAN[x - 0x80]!)));
    else if (pid === 3 && (eid === 1 || eid === 10) && lang === 0x409 && win === null) win = Buffer.from(bytes).swap16().toString("utf16le");
  }
  const v = mac ?? win;
  return v === null ? null : v.includes("+") ? v.slice(v.lastIndexOf("+") + 1).trim() : v;
}

/** The characters a face has glyphs for, as sorted, merged [first, last] ranges: what the reader records once per system
 * face (scripts/sysmetrics.ts), read from the cmap subtable directly. null when the file is not an sfnt read here. */
export function rangesOf(file: string, index = 0): [number, number][] | null {
  let b: Buffer;
  try { b = readFileSync(file); } catch { return null; }
  let base = 0;
  if (b.toString("latin1", 0, 4) === "ttcf") {
    if (index >= b.readUInt32BE(8)) return null;
    base = b.readUInt32BE(12 + index * 4);
  }
  const tag = b.toString("latin1", base, base + 4);
  if (!(tag === "\x00\x01\x00\x00" || tag === "OTTO" || tag === "true")) return null;
  let cmap: number | undefined;
  for (let i = 0, n = b.readUInt16BE(base + 4); i < n; i++) { const r = base + 12 + i * 16; if (b.toString("latin1", r, r + 4) === "cmap") cmap = b.readUInt32BE(r + 8); }
  if (cmap === undefined) return null;
  const sub = subtableOf(b, cmap);
  if (!sub) return null;
  const out: [number, number][] = [];
  const add = (a: number, z: number) => {
    if (z < a) return;
    const last = out[out.length - 1];
    if (last && a <= last[1] + 1) last[1] = Math.max(last[1], z);
    else out.push([a, z]);
  };
  const o = sub.off;
  if (sub.fmt === 12) {
    for (let i = 0, ng = b.readUInt32BE(o + 12); i < ng; i++) {
      const r = o + 16 + i * 12, s = b.readUInt32BE(r), e = b.readUInt32BE(r + 4), g = b.readUInt32BE(r + 8);
      add(g === 0 ? s + 1 : s, e);
    }
  } else if (sub.fmt === 4) {
    const segX2 = b.readUInt16BE(o + 6);
    const ends = o + 14, starts = ends + segX2 + 2, deltas = starts + segX2, rofs = deltas + segX2;
    for (let i = 0; i < segX2 / 2; i++) {
      const end = b.readUInt16BE(ends + i * 2), start = b.readUInt16BE(starts + i * 2), delta = b.readInt16BE(deltas + i * 2), ro = b.readUInt16BE(rofs + i * 2);
      for (let cp = start; cp <= end && cp <= 0xfffe; cp++) {
        let g: number;
        if (ro === 0) g = (cp + delta) & 0xffff;
        else { const at = rofs + i * 2 + ro + (cp - start) * 2; g = at + 1 < b.length ? b.readUInt16BE(at) : 0; if (g) g = (g + delta) & 0xffff; }
        if (g) add(cp, cp);
      }
    }
  } else if (sub.fmt === 6) {
    const first = b.readUInt16BE(o + 6), cnt = b.readUInt16BE(o + 8);
    for (let k = 0; k < cnt; k++) if (b.readUInt16BE(o + 10 + k * 2)) add(first + k, first + k);
  } else if (sub.fmt === 0) {
    for (let cp = 0; cp < 256; cp++) if (b[o + 6 + cp]) add(cp, cp);
  } else return null;
  return out;
}

function parse(b: Buffer, index: number): FontInfo | null {
  const tables = new Map<string, Buffer>();
  const needed = new Set(["cmap", "head", "hhea", "hmtx", "OS/2", "post"]);
  const woff = b.toString("latin1", 0, 4) === "wOFF";
  let base = 0;
  if (b.toString("latin1", 0, 4) === "ttcf") {
    if (index >= b.readUInt32BE(8)) return null;
    base = b.readUInt32BE(12 + index * 4);
  }
  const flavor = woff ? 4 : base;
  const tag = b.toString("latin1", flavor, flavor + 4);
  if (!(tag === "\x00\x01\x00\x00" || tag === "OTTO" || tag === "true")) return null;
  const count = b.readUInt16BE(woff ? 12 : base + 4);
  for (let i = 0; i < count; i++) {
    const entry = woff ? 44 + i * 20 : base + 12 + i * 16;
    const name = b.toString("latin1", entry, entry + 4);
    if (!needed.has(name)) continue;
    const offset = b.readUInt32BE(entry + (woff ? 4 : 8));
    const length = b.readUInt32BE(entry + 12);
    const stored = woff ? b.readUInt32BE(entry + 8) : length;
    if (stored > length || offset + stored > b.length) return null;
    const bytes = b.subarray(offset, offset + stored);
    if (stored === length) tables.set(name, bytes);
    else {
      if (length > 32 * 1024 * 1024) return null;
      const unpacked = inflateSync(bytes, { maxOutputLength: length });
      if (unpacked.length !== length) return null;
      tables.set(name, unpacked);
    }
  }
  const cmap = tables.get("cmap"), glyph = cmap && cmapOf(cmap, 0);
  if (!glyph) return null;
  let zero: number | null = null, xHeight: number | null = null;
  const head = tables.get("head"), hhea = tables.get("hhea"), hmtx = tables.get("hmtx"), os2 = tables.get("OS/2");
  if (head) {
    const upm = head.readUInt16BE(18);
    if (hhea && hmtx) {
      const g = glyph(0x30), numH = hhea.readUInt16BE(34);
      if (g) zero = hmtx.readUInt16BE(Math.min(g, numH - 1) * 4) / upm;
    }
    if (os2 && os2.readUInt16BE(0) >= 2) { const xh = os2.readInt16BE(86); if (xh > 0) xHeight = xh / upm; }
  }
  const post = tables.get("post");
  const fixed = !!post && post.readUInt32BE(12) !== 0;
  const upm = head?.readUInt16BE(18);
  const line = upm && hhea ? { ascent: hhea.readInt16BE(4) / upm, descent: -hhea.readInt16BE(6) / upm, gap: hhea.readInt16BE(8) / upm } : null;
  return { glyph, zero, xHeight, line, fixed };
}

/** the Unicode subtable of a cmap, full repertoire first */
function subtableOf(b: Buffer, cmap: number): { pid: number; eid: number; off: number; fmt: number } | null {
  const subs: { pid: number; eid: number; off: number; fmt: number }[] = [];
  const count = b.readUInt16BE(cmap + 2);
  for (let i = 0; i < count; i++) {
    const r = cmap + 4 + i * 8;
    const off = cmap + b.readUInt32BE(r + 4);
    subs.push({ pid: b.readUInt16BE(r), eid: b.readUInt16BE(r + 2), off, fmt: b.readUInt16BE(off) });
  }
  const rank = (s: (typeof subs)[0]) => (s.fmt === 12 ? 0 : s.fmt === 4 ? 1 : s.fmt === 6 ? 2 : s.fmt === 0 ? 3 : 9) + (s.pid === 0 || (s.pid === 3 && (s.eid === 1 || s.eid === 10)) ? 0 : 10);
  return subs.filter((s) => s.pid === 0 || s.pid === 3).sort((a, c) => rank(a) - rank(c))[0] ?? null;
}

function cmapOf(b: Buffer, cmap: number): ((cp: number) => number) | null {
  const sub = subtableOf(b, cmap);
  if (!sub) return null;
  const o = sub.off;
  if (sub.fmt === 12) {
    const groups: [number, number, number][] = [];
    const ng = b.readUInt32BE(o + 12);
    for (let i = 0; i < ng; i++) { const r = o + 16 + i * 12; groups.push([b.readUInt32BE(r), b.readUInt32BE(r + 4), b.readUInt32BE(r + 8)]); }
    return (cp) => { for (const [s, e, g] of groups) if (cp >= s && cp <= e) return g + (cp - s); return 0; };
  }
  if (sub.fmt === 4) {
    const segX2 = b.readUInt16BE(o + 6);
    const ends = o + 14, starts = ends + segX2 + 2, deltas = starts + segX2, ranges = deltas + segX2;
    return (cp) => {
      if (cp > 0xffff) return 0;
      for (let i = 0; i < segX2 / 2; i++) {
        const end = b.readUInt16BE(ends + i * 2);
        if (cp > end) continue;
        const start = b.readUInt16BE(starts + i * 2);
        if (cp < start) return 0;
        const delta = b.readInt16BE(deltas + i * 2), ro = b.readUInt16BE(ranges + i * 2);
        if (ro === 0) return (cp + delta) & 0xffff;
        const g = b.readUInt16BE(ranges + i * 2 + ro + (cp - start) * 2);
        return g === 0 ? 0 : (g + delta) & 0xffff;
      }
      return 0;
    };
  }
  if (sub.fmt === 6) {
    const first = b.readUInt16BE(o + 6), cnt = b.readUInt16BE(o + 8);
    return (cp) => (cp >= first && cp < first + cnt ? b.readUInt16BE(o + 10 + (cp - first) * 2) : 0);
  }
  if (sub.fmt === 0) return (cp) => (cp < 256 ? b[o + 6 + cp]! : 0);
  return null;
}
