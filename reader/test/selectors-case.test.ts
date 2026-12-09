// Attribute and type selectors on foreign (SVG) elements in an HTML document: Chrome compares the names ASCII
// case-insensitively against parse5's adjusted names (viewBox, preserveAspectRatio, foreignObject); values keep their
// own case rule. Expectations probed in Chrome 156 through the resolver.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-case-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const all = (root: any) => { const out: any[] = []; const w = (n: any) => { out.push(n); for (const c of n.children ?? []) if (c.id) w(c); }; w(root); return out; };

test("svg attribute selectors match the name in any case; values stay case-sensitive", () => {
  const page = read("<!doctype html><html><head><style>\n.a svg[preserveAspectRatio] { width: 11px }\n.b svg[preserveaspectratio] { width: 12px }\n.c svg[PRESERVEASPECTRATIO] { width: 13px }\n.d svg[viewBox=\"0 0 10 10\"] { width: 14px }\n.e svg[viewbox] { width: 15px }\n.f div[DATA-X] { width: 16px }\n.g svg[preserveAspectRatio=xMidYMid] { width: 17px }\n.h svg[preserveAspectRatio=\"XMIDYMID\" i] { width: 18px }\n.i svg[preserveAspectRatio=\"XMIDYMID\"] { width: 19px }\n</style></head><body>\n<div class=a><svg preserveAspectRatio=\"none\" height=5></svg></div>\n<div class=b><svg preserveAspectRatio=\"none\" height=5></svg></div>\n<div class=c><svg preserveAspectRatio=\"none\" height=5></svg></div>\n<div class=d><svg viewBox=\"0 0 10 10\" height=5></svg></div>\n<div class=e><svg viewBox=\"0 0 10 10\" height=5></svg></div>\n<div class=f><div data-x=\"1\">x</div></div>\n<div class=g><svg preserveAspectRatio=\"xMidYMid\" height=5></svg></div>\n<div class=h><svg preserveAspectRatio=\"xMidYMid\" height=5></svg></div>\n<div class=i><svg preserveAspectRatio=\"xMidYMid\" height=5></svg></div>\n</body></html>");
  const widths = all(page.root).filter((n) => n.tag === "svg" || (n.tag === "div" && !(n.children ?? []).some((c: any) => c.id))).map((n) => n.style?.width ?? null);
  expect(widths).toEqual(["11px", "12px", "13px", "14px", "15px", "16px", "17px", "18px", null]);
});

test("svg type selectors match the name in any case (foreignObject, foreignobject, FOREIGNOBJECT)", () => {
  const page = read("<!doctype html><html><head><style>\n.j foreignObject { display: none }\n.k foreignobject { display: none }\n.l FOREIGNOBJECT { display: none }\n</style></head><body>\n<div class=j><svg width=20 height=20><foreignObject width=10 height=10><div>J</div></foreignObject></svg></div>\n<div class=k><svg width=20 height=20><foreignObject width=10 height=10><div>K</div></foreignObject></svg></div>\n<div class=l><svg width=20 height=20><foreignObject width=10 height=10><div>L</div></foreignObject></svg></div>\n</body></html>");
  const svgs = all(page.root).filter((n) => n.tag === "svg").map((n) => /<foreignObject[^>]*display="none"/.test(n.svg));
  expect(svgs).toEqual([true, true, true]);
});
