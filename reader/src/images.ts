// Local pictures: an image file as picture:h2f-<sha1 of its bytes, 16 hex> (the resolver's id), and its natural size.
import { createHash, randomUUID } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { extname, join } from "node:path";

export type Natural = { width: number | null; height: number | null; ratio: number | null };
const r4 = (x: number) => Math.round(x * 10000) / 10000;

export function naturalOf(bytes: Buffer, ext: string): Natural | null {
  const b = bytes;
  const u32 = (o: number) => b.readUInt32BE(o), u16 = (o: number) => b.readUInt16BE(o);
  let w = 0, h = 0;
  if (b.length >= 24 && b.subarray(1, 4).toString("latin1") === "PNG") { w = u32(16); h = u32(20); }
  else if (b.length > 10 && b[0] === 0xff && b[1] === 0xd8) {
    let o = 2;
    while (o + 9 < b.length) {
      if (b[o] !== 0xff) { o++; continue; }
      const m = b[o + 1]!;
      if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) { h = u16(o + 5); w = u16(o + 7); break; }
      if (m === 0xd8 || m === 0x01 || (m >= 0xd0 && m <= 0xd7)) { o += 2; continue; }
      o += 2 + u16(o + 2);
    }
    // EXIF orientation 5-8 swaps the axes (Chrome applies it)
    const exif = b.indexOf("Exif");
    if (exif > 0 && exif < 64) {
      const t = exif + 6, le = b.subarray(t, t + 2).toString("latin1") === "II";
      const r16 = (o: number) => (le ? b.readUInt16LE(o) : b.readUInt16BE(o)), r32 = (o: number) => (le ? b.readUInt32LE(o) : b.readUInt32BE(o));
      try {
        const ifd = t + r32(t + 4), n = r16(ifd);
        for (let i = 0; i < n; i++) { const e = ifd + 2 + i * 12; if (r16(e) === 0x112) { const or = r16(e + 8); if (or >= 5 && or <= 8) [w, h] = [h, w]; } }
      } catch { /* no orientation */ }
    }
  }
  else if (b.length > 10 && b.subarray(0, 3).toString("latin1") === "GIF") { w = b.readUInt16LE(6); h = b.readUInt16LE(8); }
  else if (b.length >= 30 && b.subarray(0, 4).toString("latin1") === "RIFF" && b.subarray(8, 12).toString("latin1") === "WEBP") {
    const k = b.subarray(12, 16).toString("latin1");
    if (k === "VP8 ") { w = b.readUInt16LE(26) & 0x3fff; h = b.readUInt16LE(28) & 0x3fff; }
    else if (k === "VP8L") { const v = b.readUInt32LE(21); w = (v & 0x3fff) + 1; h = ((v >> 14) & 0x3fff) + 1; }
    else if (k === "VP8X") { w = 1 + b.readUIntLE(24, 3); h = 1 + b.readUIntLE(27, 3); }
  }
  else if (ext === ".svg" || /<svg[\s>]/i.test(b.subarray(0, 2048).toString("utf8"))) {
    const tag = /<svg\b[^>]*>/i.exec(b.toString("utf8"))?.[0] ?? "";
    const at = (n: string) => new RegExp("\\s" + n + "\\s*=\\s*[\"']([^\"']*)[\"']", "i").exec(tag)?.[1] ?? null;
    const len = (v: string | null) => { if (v === null) return null; const m = /^\s*([\d.]+)\s*(px)?\s*$/.exec(v); return m ? parseFloat(m[1]!) : null; };
    const vb = at("viewBox")?.trim().split(/[\s,]+/).map(Number);
    const sw = len(at("width")), sh = len(at("height"));
    const vr = vb && vb.length === 4 && vb[2]! > 0 && vb[3]! > 0 ? vb[2]! / vb[3]! : null;
    return { width: sw, height: sh, ratio: vr ? r4(vr) : sw && sh ? r4(sw / sh) : null };
  }
  if (!(w > 0 && h > 0)) return null;
  return { width: w, height: h, ratio: r4(w / h) };
}

/** Percent escapes encode bytes, while unescaped Unicode in an inline SVG is UTF-8. */
function dataBytes(url: string): Buffer | null {
  const comma = url.indexOf(",");
  if (comma === -1) return null;
  const bytes = Buffer.from(url.slice(comma + 1));
  let end = 0;
  for (let i = 0; i < bytes.length; i++) {
    if (bytes[i] === 0x25 && i + 2 < bytes.length) {
      const pair = bytes.toString("latin1", i + 1, i + 3);
      if (/^[0-9a-f]{2}$/i.test(pair)) {
        bytes[end++] = parseInt(pair, 16);
        i += 2;
        continue;
      }
    }
    bytes[end++] = bytes[i]!;
  }
  const payload = bytes.subarray(0, end);
  if (!/;base64$/i.test(url.slice(0, comma))) return payload;
  try { return Buffer.from(atob(payload.toString("latin1")), "latin1"); } catch { return null; }
}

function imageExtension(b: Buffer): string | null {
  if (b.length >= 24 && b[0] === 0x89 && b.toString("latin1", 1, 4) === "PNG") return ".png";
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return ".jpg";
  if (/^GIF8[79]a/.test(b.toString("ascii", 0, 6))) return ".gif";
  if (b.toString("ascii", 0, 4) === "RIFF" && b.toString("ascii", 8, 12) === "WEBP") return ".webp";
  if (/^\s*(<\?xml[^>]*>\s*)?(<!--[\s\S]*?-->\s*|<!DOCTYPE[^>]*>\s*)*<svg[\s>]/i.test(b.toString("utf8", 0, 4096))) return ".svg";
  if (b.toString("ascii", 0, 2) === "BM") return ".bmp";
  if (b.length >= 6 && b.readUInt32LE(0) === 0x10000) return ".ico";
  if (b.toString("latin1", 0, 4) === "II*\0" || b.toString("latin1", 0, 4) === "MM\0*") return ".tiff";
  if (b.toString("ascii", 4, 8) === "ftyp") {
    const brand = b.toString("ascii", 8, 12);
    if (/^avi[fs]$/.test(brand)) return ".avif";
    if (/^(heic|heix|mif1)$/.test(brand)) return ".heic";
  }
  return null;
}

const DIRECT = new Set([".png", ".jpg", ".gif", ".webp", ".svg"]);
function asPng(bytes: Buffer, ext: string): Buffer | null {
  const dir = mkdtempSync(join(tmpdir(), "h2f-reader-image-"));
  try {
    const source = join(dir, "image" + ext), output = join(dir, "image.png");
    writeFileSync(source, bytes);
    const run = spawnSync("sips", ["-s", "format", "png", source, "--out", output], { timeout: 60000 });
    return run.status === 0 && existsSync(output) ? readFileSync(output) : null;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

export class Pictures {
  map: Record<string, Natural> = Object.create(null);
  /** stores: where picture:<id> references are found, as <id>.<png|jpg|gif|webp|svg> (the site's pics folder, where
   * the resolver kept them and reader-compare stages them; then picsDir) */
  constructor(readonly picsDir: string | null, readonly stores: string[] = picsDir ? [picsDir] : []) {}
  /** A picture:<id> the page names: its natural size from the store, listed in pictures; null when no file has it. */
  named(id: string): Natural | null {
    if (id in this.map) return this.map[id]!;
    if (!/^[\w-]+$/.test(id)) return null;
    for (const store of this.stores) for (const ext of [".png", ".jpg", ".gif", ".webp", ".svg"]) {
      const file = join(store, id + ext);
      if (!existsSync(file)) continue;
      if (this.picsDir && store !== this.picsDir) {
        const dest = join(this.picsDir, id + ext);
        if (!existsSync(dest)) { mkdirSync(this.picsDir, { recursive: true }); copyFileSync(file, dest); }
      }
      const natural = naturalOf(readFileSync(file), ext) ?? { width: null, height: null, ratio: null };
      this.map[id] = natural;
      return natural;
    }
    return null;
  }
  data(url: string) {
    const bytes = dataBytes(url);
    return bytes && this.store(bytes, imageExtension(bytes));
  }
  idOf(file: string) {
    if (!existsSync(file) || !statSync(file).isFile()) return null;
    const bytes = readFileSync(file);
    return this.store(bytes, imageExtension(bytes) ?? extname(file).toLowerCase().replace(/^\.jpeg$/, ".jpg"));
  }
  private store(bytes: Buffer, ext: string | null) {
    if (!ext) return null;
    const id = "h2f-" + createHash("sha1").update(bytes).digest("hex").slice(0, 16);
    const ref = "picture:" + id;
    if (this.map[id]) return { ref, natural: this.map[id]! };
    let body = bytes;
    if (!DIRECT.has(ext)) {
      if (![".bmp", ".ico", ".tiff", ".avif", ".heic"].includes(ext)) return null;
      const png = asPng(bytes, ext);
      if (!png) return null;
      body = png;
      ext = ".png";
    }
    const natural = naturalOf(body, ext);
    if (!natural) return null;
    if (this.picsDir) {
      const dest = join(this.picsDir, id + ext);
      if (!existsSync(dest)) {
        mkdirSync(this.picsDir, { recursive: true });
        const part = dest + "." + randomUUID() + ".tmp";
        try { writeFileSync(part, body); renameSync(part, dest); }
        finally { rmSync(part, { force: true }); }
      }
    }
    this.map[id] = natural;
    return { ref, natural };
  }
}
