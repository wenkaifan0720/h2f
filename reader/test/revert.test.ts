// revert and revert-layer (CSS Cascade 5, as Blink resolves them): the cascaded value of an earlier origin or layer
// stands in. Expectations are Chrome's answer for the same page (the resolver, Chrome 156).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-revert-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, widths: [390, 1440], states: false, scheme: "light" }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const byClass = (root: any) => { const o: Record<string, any> = {}; const w = (n: any) => { const c = n.attrs?.class; if (c) o[c] = n; for (const k of n.children ?? []) if (k.id) w(k); }; w(root); return o; };
const PAGE = "<!doctype html><html><head><meta name=viewport content=\"width=device-width\"><style>\n@layer base, theme;\n@layer base { .l1 { color: rgb(1, 1, 1) } .l2 { margin-top: 7px } }\n@layer theme { .l1 { color: revert-layer } .l2 { margin-top: revert-layer !important } }\n.x { display: none !important }\n@media (min-width: 1024px) { .x { display: revert !important } }\n.r1 { display: revert }\n.r2 { color: red; color: revert }\n.r3 { margin: 3px; margin-top: revert }\nul.r4 { padding-left: revert }\nli.r5 { display: revert-layer }\n.r6 { font-weight: revert }\n.r7 { color: revert-layer }\n.p { color: green }\n.r8 { border: 2px solid; border-width: revert }\n.l3 { margin-top: 9px } @layer theme { .l3 { margin-top: revert-layer } }\n</style></head><body>\n<div class=wrap><div style=\"display:flex\">a</div><div class=x>hidden</div><div>b</div></div>\n<span class=r1>s</span><div class=r2>c</div><p class=r3>p</p><ul class=r4><li class=r5>li</li></ul><h1 class=r6>h</h1>\n<div class=p><span class=r7>inh</span></div><div class=r8>b</div>\n<div class=l1>l1</div><div class=l2>l2</div><div class=l3>l3</div>\n<img width=50 style=\"width: revert\" alt=\"\" class=r9><table><tr><td bgcolor=red style=\"background-color: revert\">t</td></tr></table>\n</body></html>";

test("display: revert !important in a range shows a hidden div as the browser's block; its parent gets no text", () => {
  const n = byClass(read(PAGE).root);
  expect(n.x.style.display).toBe("none");
  expect(n.x.ranges.map((r: any) => r.style.display)).toEqual(["block"]);
  expect(n.wrap.text ?? null).toBe(null);
  expect(n.wrap.ranges.filter((r: any) => r.text)).toEqual([]);
});

test("revert goes back to the browser's value (or unset); revert-layer to the layer below, else the origin below", () => {
  const n = byClass(read(PAGE).root);
  const got: Record<string, Record<string, string | null>> = {};
  const want: Record<string, Record<string, string | null>> = {"r1":{"display":"inline"},"r2":{"color":"rgb(0, 0, 0)"},"r3":{"margin-top":"16px","margin-bottom":"3px"},"r4":{"padding-left":"40px"},"r6":{"font-weight":"700"},"r7":{"color":"rgb(0, 128, 0)"},"r8":{"border-top-width":"3px"},"l1":{"color":"rgb(1, 1, 1)"},"l2":{"margin-top":"7px"},"l3":{"margin-top":"9px"}};
  for (const [c, props] of Object.entries(want)) got[c] = Object.fromEntries(Object.keys(props).map((p) => [p, n[c]?.style?.[p] ?? null]));
  expect(got).toEqual(want);
});
