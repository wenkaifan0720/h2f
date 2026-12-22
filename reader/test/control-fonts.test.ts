// Text that draws outside an element's own text nodes, as CSS.getPlatformFontsForNode counts it (probed, Chrome 156):
// ::before/::after content, an input's value or placeholder, a button input's label; never a textarea's text.
import { test, expect } from "bun:test";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const fonts = (body: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-ctlfont-"));
  try {
    writeFileSync(join(dir, "p.html"), "<!doctype html><style>body { font-family: Helvetica }</style>" + body);
    return ((readPage(join(dir, "p.html"), { viewport: { width: 800, height: 600 }, states: false }) as any).page.fonts as any[]).map((f) => f.family + " " + f.weight).sort().join(" | ");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("::before/::after content draws in the pseudo-element's face", () => {
  expect(fonts("<style>div::after { content: 'xx'; font-family: Times }</style><div></div>")).toBe("Times 400");
  expect(fonts("<style>div::before { content: 'xx'; font-family: Courier; display: block }</style><div></div>")).toBe("Courier 400");
  expect(fonts("<style>div::before { content: ' '; font-family: Courier }</style><div></div>")).toBe("");
});

test("an input's value, else its placeholder, and a submit input's label draw; a textarea's text does not", () => {
  expect(fonts("<input value='abc'>")).toBe("Arial 400");
  expect(fonts("<style>input::placeholder { font-family: Courier }</style><input placeholder='ph'>")).toBe("Courier 400");
  expect(fonts("<input type=submit>")).toBe("Arial 400");
  expect(fonts("<textarea>abc</textarea>")).toBe("");
  expect(fonts("<textarea placeholder='ph'></textarea>")).toBe("Courier 400");
});

test.skipIf(!existsSync("/System/Library/Fonts/Helvetica.ttc"))("the textarea editor loads a web face even though its system glyphs are absent from CDP", () => {
  const face = "@font-face { font-family: Editor; src: url('file:///System/Library/Fonts/Helvetica.ttc') }";
  expect(fonts(`<style>${face} textarea { font-family: Editor }</style><textarea>abc</textarea>`)).toBe("Editor 400");
});
