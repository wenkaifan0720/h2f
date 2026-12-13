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
export type FontInfo = {
  glyph: (cp: number) => number;
  zero: number | null;
  xHeight: number | null;
  line: { ascent: number; descent: number; gap: number } | null;
  fixed: boolean;
  /** Advance width of "0" per em at the given OpenType variation coordinates (HVAR). */
  zeroAt?: (axes: Record<string, number>) => number | null;
};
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
  const needed = new Set(["cmap", "head", "hhea", "hmtx", "OS/2", "post", "fvar", "avar", "HVAR"]);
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
  let zeroAt: ((axes: Record<string, number>) => number | null) | undefined;
  const head = tables.get("head"), hhea = tables.get("hhea"), hmtx = tables.get("hmtx"), os2 = tables.get("OS/2");
  if (head) {
    const upm = head.readUInt16BE(18);
    if (hhea && hmtx) {
      const g = glyph(0x30), numH = hhea.readUInt16BE(34);
      if (g) {
        const baseAdv = hmtx.readUInt16BE(Math.min(g, numH - 1) * 4);
        zero = baseAdv / upm;
        const fvar = tables.get("fvar"), hvar = tables.get("HVAR"), avar = tables.get("avar");
        if (fvar && hvar) {
          const deltaFn = hvarDeltaOf(fvar, hvar, avar, g);
          if (deltaFn) zeroAt = (axes) => (baseAdv + deltaFn(axes)) / upm;
        }
      }
    }
    if (os2 && os2.readUInt16BE(0) >= 2) { const xh = os2.readInt16BE(86); if (xh > 0) xHeight = xh / upm; }
  }
  const post = tables.get("post");
  const fixed = !!post && post.readUInt32BE(12) !== 0;
  const upm = head?.readUInt16BE(18);
  const line = upm && hhea ? { ascent: hhea.readInt16BE(4) / upm, descent: -hhea.readInt16BE(6) / upm, gap: hhea.readInt16BE(8) / upm } : null;
  return { glyph, zero, xHeight, line, fixed, zeroAt };
}

/** OpenType fvar + avar + HVAR advance-width delta evaluator for one glyph ID (OpenType 1.9). */
function hvarDeltaOf(fvar: Buffer, hvar: Buffer, avar: Buffer | undefined, gid: number): ((axes: Record<string, number>) => number) | null {
  try {
    if (fvar.length < 16 || hvar.length < 20) return null;
    const axesOff = fvar.readUInt16BE(4);
    const axisCount = fvar.readUInt16BE(8);
    const axisSize = fvar.readUInt16BE(10);
    if (axisCount === 0 || axisSize < 20 || axesOff + axisCount * axisSize > fvar.length) return null;
    const axes: { tag: string; min: number; def: number; max: number; map?: [number, number][] }[] = [];
    for (let i = 0; i < axisCount; i++) {
      const o = axesOff + i * axisSize;
      axes.push({
        tag: fvar.toString("latin1", o, o + 4),
        min: fvar.readInt32BE(o + 4) / 65536,
        def: fvar.readInt32BE(o + 8) / 65536,
        max: fvar.readInt32BE(o + 12) / 65536,
      });
    }
    if (avar && avar.length >= 8 && avar.readUInt16BE(0) === 1 && avar.readUInt16BE(6) === axisCount) {
      let o = 8;
      for (let i = 0; i < axisCount && o + 2 <= avar.length; i++) {
        const count = avar.readUInt16BE(o);
        o += 2;
        if (o + count * 4 > avar.length) break;
        const map: [number, number][] = [];
        for (let k = 0; k < count; k++, o += 4) {
          map.push([avar.readInt16BE(o) / 16384, avar.readInt16BE(o + 2) / 16384]);
        }
        if (map.length >= 2) axes[i]!.map = map;
      }
    }
    const ivsOff = hvar.readUInt32BE(4);
    const mapOff = hvar.readUInt32BE(8);
    if (!ivsOff || ivsOff + 8 > hvar.length) return null;
    let outer = 0, inner = gid;
    if (mapOff) {
      if (mapOff + 4 > hvar.length) return null;
      const fmt = hvar.readUInt8(mapOff);
      const entryFmt = hvar.readUInt8(mapOff + 1);
      const innerBits = (entryFmt & 0x0f) + 1;
      const entrySize = ((entryFmt & 0x30) >> 4) + 1;
      const mapCount = fmt === 0 ? hvar.readUInt16BE(mapOff + 2) : hvar.readUInt32BE(mapOff + 2);
      const dataStart = mapOff + (fmt === 0 ? 4 : 6);
      if (mapCount === 0) return null;
      const idx = Math.min(gid, mapCount - 1);
      const eo = dataStart + idx * entrySize;
      if (eo + entrySize > hvar.length) return null;
      let entry = 0;
      for (let k = 0; k < entrySize; k++) entry = (entry << 8) | hvar.readUInt8(eo + k);
      outer = entry >>> innerBits;
      inner = entry & ((1 << innerBits) - 1);
    }
    const regListOff = ivsOff + hvar.readUInt32BE(ivsOff + 2);
    const dataCount = hvar.readUInt16BE(ivsOff + 6);
    if (outer >= dataCount || regListOff + 4 > hvar.length) return null;
    const regAxisCount = hvar.readUInt16BE(regListOff);
    const regCount = hvar.readUInt16BE(regListOff + 2);
    const dataOff = ivsOff + hvar.readUInt32BE(ivsOff + 8 + outer * 4);
    if (dataOff + 6 > hvar.length) return null;
    const itemCount = hvar.readUInt16BE(dataOff);
    if (inner >= itemCount) return null;
    const rawWordCount = hvar.readUInt16BE(dataOff + 2);
    const longWords = (rawWordCount & 0x8000) !== 0;
    const wordCount = rawWordCount & 0x7fff;
    const regIdxCount = hvar.readUInt16BE(dataOff + 4);
    const rowSize = longWords ? wordCount * 4 + (regIdxCount - wordCount) * 2 : wordCount * 2 + (regIdxCount - wordCount);
    const rowOff = dataOff + 6 + regIdxCount * 2 + inner * rowSize;
    if (rowOff + rowSize > hvar.length) return null;
    const terms: { regions: [number, number, number][]; delta: number }[] = [];
    let cur = rowOff;
    for (let j = 0; j < regIdxCount; j++) {
      let delta: number;
      if (longWords) {
        if (j < wordCount) { delta = hvar.readInt32BE(cur); cur += 4; }
        else { delta = hvar.readInt16BE(cur); cur += 2; }
      } else {
        if (j < wordCount) { delta = hvar.readInt16BE(cur); cur += 2; }
        else { delta = hvar.readInt8(cur); cur += 1; }
      }
      if (delta === 0) continue;
      const rIdx = hvar.readUInt16BE(dataOff + 6 + j * 2);
      if (rIdx >= regCount) continue;
      const ro = regListOff + 4 + rIdx * regAxisCount * 6;
      const regions: [number, number, number][] = [];
      for (let a = 0; a < regAxisCount; a++) {
        const ao = ro + a * 6;
        regions.push([hvar.readInt16BE(ao) / 16384, hvar.readInt16BE(ao + 2) / 16384, hvar.readInt16BE(ao + 4) / 16384]);
      }
      terms.push({ regions, delta });
    }
    if (!terms.length) return null;
    return (userAxes: Record<string, number>) => {
      const coords = axes.map((a) => {
        const raw = userAxes[a.tag];
        if (raw == null) return 0;
        const v = Math.max(a.min, Math.min(a.max, raw));
        let c = 0;
        if (v < a.def) c = a.def === a.min ? 0 : (v - a.def) / (a.def - a.min);
        else if (v > a.def) c = a.max === a.def ? 0 : (v - a.def) / (a.max - a.def);
        if (a.map) {
          const m = a.map;
          if (c <= m[0]![0]) return m[0]![1];
          if (c >= m[m.length - 1]![0]) return m[m.length - 1]![1];
          for (let k = 1; k < m.length; k++) {
            const [x0, y0] = m[k - 1]!, [x1, y1] = m[k]!;
            if (c <= x1) return x1 === x0 ? y1 : y0 + ((c - x0) / (x1 - x0)) * (y1 - y0);
          }
        }
        return c;
      });
      let sum = 0;
      for (const t of terms) {
        let scalar = 1;
        for (let a = 0; a < t.regions.length && a < coords.length; a++) {
          const [start, peak, end] = t.regions[a]!;
          const c = coords[a]!;
          if (peak === 0 || c === peak) continue;
          if (start > peak || peak > end || (start < 0 && end > 0 && peak !== 0)) continue;
          if (c < start || c > end) { scalar = 0; break; }
          scalar *= c < peak ? (c - start) / (peak - start) : (end - c) / (end - peak);
        }
        if (scalar !== 0) sum += scalar * t.delta;
      }
      return sum;
    };
  } catch {
    return null;
  }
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
