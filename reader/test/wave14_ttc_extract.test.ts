import { afterAll, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { extractTtcFace, readPage } from "../src/build.ts";

// A face of a TrueType collection as a font file of its own: what loads a font takes one face, not a collection.

const dir = mkdtempSync(join(tmpdir(), "h2f-ttc-"));
afterAll(() => rmSync(dir, { recursive: true, force: true }));

type Tables = Record<string, Buffer>;
/** A collection of `faces`, a table two of them name by one Buffer stored once, as collections share them. */
function collection(faces: Tables[]): Buffer {
  const header = Buffer.alloc(12 + 4 * faces.length);
  header.write("ttcf", 0, "latin1"); header.writeUInt32BE(0x00010000, 4); header.writeUInt32BE(faces.length, 8);
  let at = header.length;
  const dirs = faces.map((f, i) => {
    header.writeUInt32BE(at, 12 + 4 * i);
    const d = Buffer.alloc(12 + 16 * Object.keys(f).length);
    d.writeUInt32BE(0x00010000, 0); d.writeUInt16BE(Object.keys(f).length, 4);
    at += d.length;
    return d;
  });
  const body: Buffer[] = [], stored = new Map<Buffer, number>();
  faces.forEach((f, i) => Object.entries(f).forEach(([tag, b], k) => {
    if (!stored.has(b)) {
      const whole = Buffer.alloc((b.length + 3) & ~3);
      b.copy(whole);
      stored.set(b, at); body.push(whole); at += whole.length;
    }
    const r = 12 + 16 * k;
    dirs[i].write(tag, r, "latin1");
    dirs[i].writeUInt32BE(stored.get(b)!, r + 8); dirs[i].writeUInt32BE(b.length, r + 12);
  }));
  return Buffer.concat([header, ...dirs, ...body]);
}
const tablesOf = (font: Buffer): Tables => Object.fromEntries(Array.from({ length: font.readUInt16BE(4) }, (_, i) => {
  const r = 12 + 16 * i, from = font.readUInt32BE(r + 8);
  expect(from % 4).toBe(0);
  return [font.toString("latin1", r, r + 4), font.subarray(from, from + font.readUInt32BE(r + 12))];
}));
const sum = (font: Buffer) => { let n = 0; for (let i = 0; i < font.length; i += 4) n = (n + font.readUInt32BE(i)) >>> 0; return n; };

const head = () => { const h = Buffer.alloc(54); h.writeUInt32BE(0x00010000, 0); h.writeUInt32BE(0xdeadbeef, 8); h.writeUInt16BE(1000, 18); return h; };
const shared = Buffer.from("outlines both faces draw with"); // 29 bytes: not a multiple of four
const regular: Tables = { glyf: shared, head: head(), name: Buffer.from("Regular") };
const bold: Tables = { glyf: shared, head: head(), name: Buffer.from("Bold!") };
const bare: Tables = { head: head(), hvgl: Buffer.from("curves"), name: Buffer.from("Medium") };

test("each face of a collection, the first too, is a whole font of its own", () => {
  const path = join(dir, "pair.ttc");
  writeFileSync(path, collection([regular, bold, bare]));
  for (const [index, face] of [regular, bold].entries()) {
    const font = extractTtcFace(path, index)!;
    expect(font.readUInt32BE(0)).toBe(0x00010000);
    expect(font.length % 4).toBe(0);
    const tables = tablesOf(font);
    expect(Object.keys(tables)).toEqual(["glyf", "head", "name"]);
    expect(tables.glyf.equals(shared)).toBe(true);
    expect(tables.name.equals(face.name)).toBe(true);
    // The checksum of the whole is this file's, not the collection's.
    expect(sum(font)).toBe(0xb1b0afba);
  }
});

test("no font for a face without outlines a loader draws, for one the collection has not, or from another file", () => {
  const path = join(dir, "pair.ttc");
  writeFileSync(path, collection([regular, bold, bare]));
  expect(extractTtcFace(path, 2)).toBeNull();
  expect(extractTtcFace(path, 3)).toBeNull();
  expect(extractTtcFace(path, -1)).toBeNull();
  const single = join(dir, "single.ttf");
  writeFileSync(single, extractTtcFace(path, 0)!);
  expect(extractTtcFace(single, 0)).toBeNull();
});

const COURIER = "/System/Library/Fonts/Courier.ttc";
const page = join(dir, "site", "page.html");
mkdirSync(join(dir, "site"));
writeFileSync(page, `<!doctype html><p style="font-family:monospace">33 RPM</p><p style="font-family:monospace;font-weight:700">Side A</p>`);
const files = (fontsDir?: string) => (readPage(page, { viewport: { width: 390, height: 844 }, fontsDir }) as any).page.fonts.map((f: any) => f.file).sort();

test.skipIf(!existsSync(COURIER))("the system's collections are listed as files in the fonts directory, written there once", () => {
  const fonts = join(dir, "fonts");
  mkdirSync(fonts);
  const own = [join(fonts, "sys", "Courier-Bold.ttf"), join(fonts, "sys", "Courier.ttf")];
  expect(files(fonts)).toEqual(own);
  expect(readdirSync(join(fonts, "sys")).sort()).toEqual(["Courier-Bold.ttf", "Courier.ttf"]);
  for (const f of own) {
    const font = readFileSync(f);
    expect(sum(font)).toBe(0xb1b0afba);
    expect(Object.keys(tablesOf(font))).toContain("glyf");
  }
  const written = own.map((f) => statSync(f).mtimeMs);
  expect(files(fonts)).toEqual(own);
  expect(own.map((f) => statSync(f).mtimeMs)).toEqual(written);
});

test.skipIf(!existsSync(COURIER))("without a fonts directory nothing is written, and the first face alone is listed", () => {
  expect(files()).toEqual([COURIER]);
});
