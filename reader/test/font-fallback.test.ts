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
    const face = "/System/Library/Fonts/Supplemental/Courier New.ttf";
    const css = `<style>@font-face { font-family: "system-ui"; src: url("file://${face}"); }</style>`;
    const run = (ff: string) => {
      writeFileSync(
        join(dir, "page.html"),
        `<!doctype html><html><head><meta charset=utf-8>${css}</head><body><p style='font-family: ${ff}'>abc</p></body></html>`,
      );
      return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any)
        .page.fonts.map((f: any) => f.family);
    };
    expect(run('"system-ui", Arial')).toContain("system-ui");
    expect(run("BlinkMacSystemFont, Arial")).toContain("system-ui");
    // Unquoted `system-ui` is a CSS generic keyword and must not load @font-face "system-ui".
    expect(run("system-ui, Arial")).toEqual([]);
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
