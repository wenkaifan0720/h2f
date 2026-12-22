// A system face is listed under the family name Chrome reports for it (CDP familyName): its legacy family, name ID 1
// (sysfonts.json name), not the family CSS matches by. Probed in Chrome 156 through the resolver and over every system
// face Chrome loads (scripts/family-probe.ts).
import { test, expect } from "bun:test";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { familyNameOf } from "../src/cmap.ts";

const fonts = (body: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-fn-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><head><meta charset=utf-8></head><body>" + body + "</body></html>");
    const r: any = readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false });
    return (r.page.fonts as any[]).map((f) => f.family + " " + f.weight).sort().join(" | ");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("a system face is listed under its legacy family name", () => {
  expect(fonts("<p style=\"font-family: Avenir\">a</p>")).toBe("Avenir Book 400");
  expect(fonts("<p style=\"font-family: 'Hiragino Sans'; font-weight: 300\">a</p>")).toBe("Hiragino Sans 300");
});

test("CSS matches a face's legacy family name too", () => {
  // AvenirNext-DemiBold is face 2 of its collection: without an extracted file the reader names it in a message
  const dir = mkdtempSync(join(tmpdir(), "h2f-fn-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><head><meta charset=utf-8></head><body><p style=\"font-family: 'Avenir Next Demi Bold'\">a</p></body></html>");
    const r: any = readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false });
    expect(r.messages.list.some((m: any) => /system face AvenirNext-DemiBold is face 2 of/.test(m.what))).toBe(true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test.skipIf(!existsSync("/System/Library/Fonts/MuktaMahee.ttc"))("the name rule: the Macintosh English record of name ID 1, after a +", () => {
  expect(familyNameOf("/System/Library/Fonts/MuktaMahee.ttc", 0)).toBe("MuktaMahee Regular");
  expect(familyNameOf("/System/Library/Fonts/Helvetica.ttc", 0)).toBe("Helvetica");
});
