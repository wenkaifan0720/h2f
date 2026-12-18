// Characters no family of the list has: the face of a system family covers a character only if its cmap has it
// (sysfonts-cmap.json), and the rest go to Chrome's macOS system fallback (sysfallback.json), from the primary face, by
// paragraph and script run. Every expectation was probed in Chrome 156 through the resolver (fonts of page.json).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (body: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-fb-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><head><meta charset=utf-8></head><body>" + body + "</body></html>");
    return readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const fonts = (body: string) => (read(body).page.fonts as any[]).map((f) => f.family + " " + f.weight).sort().join(" | ");

test("control characters in generated strings and spacing glyphs reach system fallback", () => {
  expect(fonts('<style>span::before { content: "\\4"; font-family: Times }</style><span></span>')).toContain("Hiragino Mincho ProN");
  const control = read('<style>span::before { content: "\\90"; font-family: Times }</style><span></span>');
  expect(JSON.stringify([control.page.fonts, control.messages.list])).toMatch(/Songti SC|STSongti-SC-Black/);
  expect(fonts('<p style="font-family: Courier">x y</p>')).toContain("Apple Symbols");
});

test("a character the listed system faces lack is drawn by the system fallback's face", () => {
  expect(fonts('<p style="font-family: Helvetica">Key ⌘ here</p>')).toBe("Helvetica 400 | Lucida Grande 500");
  expect(fonts('<p style="font-family: Times">Ԁ test</p>')).toBe("Times 400 | Times New Roman 400");
  expect(fonts('<p style="font-family: Helvetica">⌘→⇧</p>')).toBe("Lucida Grande 500");
  expect(fonts('<p style="font-family: Helvetica">hi 😀</p>')).toBe("Apple Color Emoji 1 1000 | Helvetica 400");
});

test("a later system family in the list that has the character draws it", () => {
  expect(fonts("<p style=\"font-family: Helvetica, 'Apple Symbols'\">⌘ x</p>")).toBe("Apple Symbols 400 | Helvetica 400");
});

test("the fallback follows the primary face: Courier's differs from Helvetica's", () => {
  expect(fonts('<p style="font-family: Courier">→</p>')).toBe("Menlo 400");
  expect(fonts('<p style="font-family: Courier">→ Ж</p>')).toBe("Courier 400 | Menlo 400 | Times 400");
});

test("within a script run the face given for the run's own script draws the rest it has", () => {
  // Ȣ is asked for first (→ is Common): Monaco, which has → too
  expect(fonts('<p style="font-family: Courier">→Ȣ</p>')).toBe("Monaco 400");
  expect(fonts('<p style="font-family: Courier">Ȣ→</p>')).toBe("Monaco 400");
  // Ж is asked for first: Times, which lacks →; then → alone: Menlo
  expect(fonts('<p style="font-family: Courier">→Ж</p>')).toBe("Menlo 400 | Times 400");
  // ȣ first: Courier New, which has Ȣ; Ȣ first: Monaco, which lacks ȣ
  expect(fonts('<p style="font-family: Courier">ȣȢ</p>')).toBe("Courier New 400");
  expect(fonts('<p style="font-family: Courier">Ȣȣ</p>')).toBe("Courier New 400 | Monaco 400");
});

test("the chain runs across a paragraph's inline boxes, not across blocks", () => {
  expect(fonts('<p style="font-family: Courier"><span>ȣ</span><span>Ȣ</span></p>')).toBe("Courier New 400");
  expect(fonts('<p style="font-family: Courier">ȣ</p><p style="font-family: Courier">Ȣ</p>')).toBe("Courier New 400 | Monaco 400");
});

test("the face for the weight: Lucida Grande Bold at 700 (face 1 of its collection: a message without a fonts folder)", () => {
  const r = read('<p style="font-family: Helvetica; font-weight: 700">Key ⌘</p>');
  const msgs = JSON.stringify(r.messages.list);
  expect(msgs).toContain("LucidaGrande-Bold is face 1");
  expect(msgs).toContain("Helvetica-Bold is face 1");
});

test("an emoji sequence draws in Apple Color Emoji; a single emoji character goes through the list", () => {
  const E = "Apple Color Emoji 1 1000";
  expect(fonts('<p style="font-family: Helvetica">❤️</p>')).toBe(E);
  expect(fonts("<p style=\"font-family: 'Apple Symbols'\">☀️</p>")).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">©️</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">©</p>')).toBe("Helvetica 400");
  expect(fonts('<p style="font-family: Helvetica">#️⃣</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">1⃣</p>')).toBe("Helvetica 400");
  expect(fonts('<p style="font-family: Helvetica">🇺🇸</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">👨‍👩‍👧</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">👍🏽</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">🏳️‍🌈</p>')).toBe(E);
  expect(fonts("<p style=\"font-family: 'Apple Symbols'\">⌚</p>")).toBe("Apple Symbols 400");
  expect(fonts('<p style="font-family: Helvetica">⌚</p>')).toBe(E);
  expect(fonts('<p style="font-family: Helvetica">❤</p>')).toBe("Zapf Dingbats 400");
  expect(fonts("<p style=\"font-family: 'Apple Color Emoji', Helvetica\">A😀</p>")).toBe(E + " | Helvetica 400");
});

test("text presentation (VS15) on an emoji character: CoreText's text fallback", () => {
  expect(fonts('<p style="font-family: Helvetica">⌚︎</p>')).toBe("Apple Symbols 400");
  expect(fonts('<p style="font-family: Helvetica">😀︎</p>')).toBe("Apple Color Emoji 1 1000");
});

test("a system UI family passes on a character its face lacks", () => {
  // 'SF Pro', system-ui as the catalog pages write it: the emoji is no face's of the list; system-ui does not stop it
  expect(fonts("<p style=\"font-family: system-ui\">👋</p>")).toContain("Apple Color Emoji 1 1000");
});

test("unavailable UI families fall through to the next installed family", () => {
  for (const family of ["ui-monospace", "ui-sans-serif", "ui-serif", "ui-rounded", "-apple-system"]) {
    expect(fonts('<p style="font-family:' + family + ', Arial">abc</p>')).toBe("Arial 400");
  }
});

test("BlinkMacSystemFont resolves to system-ui ahead of later fallback families", () => {
  expect(fonts('<p style="font-family: -apple-system, BlinkMacSystemFont, Arial">abc</p>')).toBe("");
  expect(fonts('<p style="font-family: -apple-system, BlinkMacSystemFont, Arial">👋</p>')).toBe(
    "Apple Color Emoji 1 1000",
  );
  expect(fonts('<p style="font-family: system-ui, Arial">abc</p>')).toBe("");
});

test("quoted system-ui and BlinkMacSystemFont honor author @font-face while unquoted system-ui stays generic", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-sysui-ff-"));
  try {
    // Minimal portable SFNT font (head upem=1000, hhea, maxp, hmtx, OS/2 v2 xHeight=600, cmap format 4 for ASCII).
    const makePortableTtf = () => {
      const tables: Array<[string, Uint8Array]> = [];
      const u16 = (v: number) => [(v >> 8) & 0xff, v & 0xff];
      const u32 = (v: number) => [(v >>> 24) & 0xff, (v >>> 16) & 0xff, (v >>> 8) & 0xff, v & 0xff];
      // OS/2 v2 (96 bytes, sxHeight at +86 = 600)
      const os2 = new Uint8Array(96);
      const os2v = new DataView(os2.buffer);
      os2v.setUint16(0, 2); // version 2
      os2v.setInt16(86, 600); // sxHeight
      tables.push(["OS/2", os2]);
      // cmap format 4 mapping U+0020..U+007E -> glyph 1
      const cmap = new Uint8Array(48);
      const cv = new DataView(cmap.buffer);
      cv.setUint16(2, 1); // numTables = 1
      cv.setUint16(4, 3); cv.setUint16(6, 1); cv.setUint32(8, 12); // platform 3, enc 1, off 12
      cv.setUint16(12, 4); cv.setUint16(14, 36); // format 4, length 36
      cv.setUint16(18, 4); // segCountX2 = 4 (2 segments)
      cv.setUint16(26, 0x007e); cv.setUint16(28, 0xffff); // endCode
      cv.setUint16(32, 0x0020); cv.setUint16(34, 0xffff); // startCode
      cv.setInt16(36, 1 - 0x20); cv.setInt16(38, 1); // idDelta
      tables.push(["cmap", cmap]);
      // head (54 bytes, upem=1000 at +18)
      const head = new Uint8Array(54);
      new DataView(head.buffer).setUint16(18, 1000);
      tables.push(["head", head]);
      // hhea (36 bytes, ascent=800, descent=-200, numberOfHMetrics=2)
      const hhea = new Uint8Array(36);
      const hv = new DataView(hhea.buffer);
      hv.setInt16(4, 800); hv.setInt16(6, -200); hv.setUint16(34, 2);
      tables.push(["hhea", hhea]);
      // hmtx (2 glyphs * 4 bytes, advance=600)
      const hmtx = new Uint8Array(8);
      const mv = new DataView(hmtx.buffer);
      mv.setUint16(0, 600); mv.setUint16(4, 600);
      tables.push(["hmtx", hmtx]);
      // maxp (6 bytes, numGlyphs=2)
      const maxp = new Uint8Array(6);
      new DataView(maxp.buffer).setUint16(4, 2);
      tables.push(["maxp", maxp]);
      tables.sort((a, b) => (a[0] < b[0] ? -1 : 1));
      const headerLen = 12 + tables.length * 16;
      let off = headerLen;
      const bodyLen = tables.reduce((s, [, d]) => s + ((d.length + 3) & ~3), 0);
      const out = new Uint8Array(headerLen + bodyLen);
      const ov = new DataView(out.buffer);
      ov.setUint32(0, 0x00010000);
      ov.setUint16(4, tables.length);
      tables.forEach(([tag, data], i) => {
        const rec = 12 + i * 16;
        for (let k = 0; k < 4; k++) out[rec + k] = tag.charCodeAt(k);
        ov.setUint32(rec + 8, off);
        ov.setUint32(rec + 12, data.length);
        out.set(data, off);
        off += (data.length + 3) & ~3;
      });
      void u16; void u32;
      return out;
    };
    writeFileSync(join(dir, "author.ttf"), makePortableTtf());
    const css = `<style>@font-face { font-family: "system-ui"; src: url("author.ttf"); }</style>`;
    const run = (ff: string, extraStyle = "") => {
      writeFileSync(
        join(dir, "page.html"),
        `<!doctype html><html><head><meta charset=utf-8>${css}</head><body><p id="p" style='font-family: ${ff}; font-size: 10px; ${extraStyle}'>abc</p></body></html>`,
      );
      return readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any;
    };
    expect(run('"system-ui", Arial').page.fonts.map((f: any) => f.family)).toContain("system-ui");
    expect(run("BlinkMacSystemFont, Arial").page.fonts.map((f: any) => f.family)).toContain("system-ui");
    // faceMetrics also resolves ex/ch against the loaded quoted author @font-face (10ex = 10 * 10px * 600/1000 = 60px).
    const withEx = run('"system-ui", Arial', "height: 10ex");
    const pNode = withEx.page.root.children[0].children[0];
    expect(pNode.style.height).toBe("60px");
    // Unquoted `system-ui` is a CSS generic keyword and must not load @font-face "system-ui".
    expect(run("system-ui, Arial").page.fonts.map((f: any) => f.family)).toEqual([]);

    // When @font-face "system-ui" fails to load, Chrome falls through to .SF NS (not Arial).
    writeFileSync(
      join(dir, "missing.html"),
      `<!doctype html><html><head><meta charset=utf-8><style>@font-face { font-family: "system-ui"; src: url("missing.woff2"); }</style></head><body><p style='font-family: "system-ui", Arial'>abc</p></body></html>`,
    );
    const missingRes = readPage(join(dir, "missing.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any;
    expect(missingRes.page.fonts.map((f: any) => f.family)).not.toContain("Arial");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the initial family and generic fallback use the inherited CJK language", () => {
  // Secondary TTC faces need the extracted file before the reader can include them. Its diagnostic still names the face.
  const readFace = (body: string) => {
    const result = read(body);
    return JSON.stringify([result.page.fonts, result.messages.list]);
  };
  expect(readFace('<div lang="ja"><p>日本語</p></div>')).toContain("HiraKakuProN-W3");
  expect(readFace('<p lang="ja" style="font-family:serif">日本語</p>')).toContain("Hiragino Mincho ProN");
  expect(readFace('<p lang="zh-HK" style="font-family:Missing, sans-serif">ABC</p>')).toContain("PingFangTC-Regular");
  expect(readFace('<p lang="zh-CN" style="font-family:Missing">ABC</p>')).toContain("PingFangSC-Regular");
  expect(fonts('<p lang="ko">ABC</p>')).toBe("Apple SD Gothic Neo 400");
  expect(fonts('<p lang="ja-Latn">ABC</p>')).toBe("Times 400");
  expect(fonts('<p lang="ja" style="font-family:Times">ABC</p>')).toBe("Times 400");
});
