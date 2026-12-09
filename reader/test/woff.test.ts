// FORMAT lists TrueType/OpenType: a WOFF/WOFF2 face is listed as the resolver's converted copy in the fonts directory,
// <fonts-dir>/files/<sha1 of the WOFF, 12 digits>-<name>.ttf, and as the WOFF itself when there is none.
import { test, expect } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { deflateSync } from "node:zlib";
import { fontInfo } from "../src/cmap.ts";

test("a WOFF's compressed Unicode cmap defines its glyph coverage", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-woff-cmap-"));
  try {
    const cmap = Buffer.alloc(274);
    cmap.writeUInt16BE(1, 2); // one encoding record
    cmap.writeUInt16BE(3, 4);
    cmap.writeUInt16BE(1, 6);
    cmap.writeUInt32BE(12, 8); // format 0: header and 256 glyph IDs
    cmap.writeUInt16BE(262, 14);
    cmap[18 + 65] = 7;
    const compressed = deflateSync(cmap);
    const woff = Buffer.alloc(64 + compressed.length);
    woff.write("wOFF"); woff.writeUInt32BE(0x10000, 4);
    woff.writeUInt32BE(woff.length, 8); woff.writeUInt16BE(1, 12);
    woff.write("cmap", 44); woff.writeUInt32BE(64, 48);
    woff.writeUInt32BE(compressed.length, 52); woff.writeUInt32BE(cmap.length, 56);
    compressed.copy(woff, 64);
    const path = join(dir, "face.woff");
    writeFileSync(path, woff);
    expect(fontInfo(path)?.glyph(65)).toBe(7);
    expect(fontInfo(path)?.glyph(66)).toBe(0);
    const html = join(dir, "page.html");
    writeFileSync(html, '<!doctype html><style>@font-face{font-family:F;src:url(face.woff)}</style><p lang="ja" style="font-family:F">￠</p>');
    const result = readPage(html, { viewport: { width: 390, height: 844 }, states: false, ranges: false });
    expect(JSON.stringify(result.messages.list)).toContain("HiraKakuProN-W3");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("a WOFF face is listed as its TrueType copy in the fonts directory, else as it is", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-woff-"));
  try {
    const woff = Buffer.concat([Buffer.from("wOFF"), Buffer.alloc(40)]);
    writeFileSync(join(dir, "My Face.woff"), woff);
    writeFileSync(join(dir, "page.html"), "<!doctype html><style>@font-face { font-family: F; src: url('My Face.woff') }</style><p style='font-family: F'>Hello</p>");
    const listed = (fontsDir?: string) => ((readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false, fontsDir } as any) as any).page.fonts as any[]).find((f) => f.family === "F")?.file;
    const fontsDir = join(dir, "fonts");
    mkdirSync(join(fontsDir, "files"), { recursive: true });
    expect(listed(fontsDir)).toBe(join(dir, "My Face.woff"));
    const copy = join(fontsDir, "files", createHash("sha1").update(woff).digest("hex").slice(0, 12) + "-My_Face.ttf");
    writeFileSync(copy, "\0\x01\0\0");
    expect(listed(fontsDir)).toBe(copy);
    expect(listed()).toBe(join(dir, "My Face.woff"));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
