// A web face whose file is not there fails to load in Chrome: it draws nothing, and the next family in font-family
// draws (with none left, the default face, Times). Expectations probed in Chrome 156 through the resolver.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const fonts = (body: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-fall-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><body>" + body + "</body></html>");
    const page = (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any).page;
    return page.fonts.map((f: any) => f.family + " " + f.weight).join(" | ");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const GONE = "<style>@font-face{font-family:Gone;src:url(gone.woff2)}@font-face{font-family:Gone2;src:url(gone2.woff2)}</style>";

test("a failed web face passes to the next family; with none left, Times", () => {
  expect(fonts(GONE + "<p style='font-family:Gone, \"Lucida Grande\", sans-serif'>Hello</p>")).toBe("Lucida Grande 500");
  expect(fonts(GONE + "<p style='font-family:Gone, Gone2, \"Lucida Grande\", Arial'>Hello</p>")).toBe("Lucida Grande 500");
  expect(fonts(GONE + "<p style='font-family:Gone, sans-serif'>Hello</p>")).toBe("Helvetica 400");
  expect(fonts(GONE + "<p style='font-family:Gone'>Hello</p>")).toBe("Times 400");
  expect(fonts("<p style='font-family:Gone'>Hello</p>")).toBe("Times 400");
});
