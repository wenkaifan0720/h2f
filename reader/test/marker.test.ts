// ::marker: Blink's marker sheet (ua-marker.css), its style adjustment for an outside marker, and the faces a marker's
// text loads. Every expectation was probed in Chrome 156 through the resolver (page.json).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (head: string, body: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-mk-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><head><meta charset=utf-8>" + head + "</head><body>" + body + "</body></html>");
    return readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const markers = (page: any): any[] => {
  const out: any[] = [];
  const walk = (n: any) => { if (!n || typeof n !== "object") return; if (n.tag === "::marker") out.push(n); for (const v of Object.values(n)) if (v && typeof v === "object") (Array.isArray(v) ? v.forEach(walk) : walk(v)); };
  walk(page.root);
  return out;
};

test("the marker sheet's declarations are in a marker's style", () => {
  const [m] = markers(read("", "<ul><li>a</li></ul>").page);
  expect(m.style).toEqual({ "unicode-bidi": "isolate", "font-variant-numeric": "tabular-nums", "text-transform": "none", "text-indent": "0px", "text-align": "start", "text-align-last": "auto" });
  expect(m.text["font-variant-numeric"]).toBe("tabular-nums");
});

test("an outside marker is white-space: pre, over the author's value; an inside one inherits", () => {
  const css = "<style>.c li::marker { white-space: normal; text-indent: 5px; text-align: end } .in { list-style-position: inside }</style>";
  const [outside, inside, author] = markers(read(css, "<ol><li>a</li></ol><ol class=in><li>b</li></ol><ul class=c><li>c</li></ul>").page);
  expect([outside.text["white-space"], outside.text["white-space-collapse"], outside.text["text-wrap-mode"]]).toEqual(["pre", "preserve", "nowrap"]);
  expect([inside.text["white-space"], inside.text["white-space-collapse"], inside.text["text-wrap-mode"]]).toEqual(["normal", "collapse", "wrap"]);
  expect(author.text["white-space"]).toBe("pre");
  // text-indent and text-align are !important in the marker sheet
  expect([author.text["text-indent"], author.text["text-align"]]).toEqual(["0px", "start"]);
});

test("a marker's text loads faces; the symbols are painted as shapes", () => {
  const fonts = (body: string) => (read("", body).page.fonts as any[]).map((f) => f.family + " " + f.weight).sort().join(" | ");
  expect(fonts("<ul style=\"list-style-type: '→ '\"><li>a</li></ul>")).toBe("Times 400 | Times New Roman 400");
  expect(fonts('<ul style="list-style-type: square"><li>a</li></ul>')).toBe("Times 400");
  expect(fonts('<ul style="list-style-type: disclosure-closed"><li>a</li></ul>')).toBe("Times 400");
});
