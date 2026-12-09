// Text blocks in width ranges (FORMAT ranges): a node with no base text gets the range's text when it has text there
// (Chrome's answer: a flex container hidden in a range); display: -webkit-flex is a flex container, as Chrome computes it
// (probed, Chrome 156), so its inline children are flex items and it has no text, at the base or in a range.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-rt-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, widths: [390, 1440], states: false, scheme: "light" }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const byClass = (root: any) => { const o: Record<string, any> = {}; const w = (n: any) => { const c = n.attrs?.class; if (c) o[c] = n; for (const k of n.children ?? []) if (k.id) w(k); }; w(root); return o; };

test("spacing glyphs survive CSS whitespace collapsing, including in anonymous flex items", () => {
  const n = byClass(read("<!doctype html><p class=a>&nbsp;</p><div class=b style='display:flex'>　</div><p class=c> \n </p><div hidden><p class=d>&nbsp;</p></div>").root);
  expect(n.a.children).toEqual([{ text: "\u00a0" }]);
  expect(n.a.text["font-size"]).toBe("16px");
  expect(n.b.children).toEqual([{ text: "　" }]);
  expect(n.c.children).toEqual([]);
  expect(n.d.children).toEqual([]);
});

test("a full-width replaced element leaves no advance for a trailing space", () => {
  const n = byClass(read("<!doctype html><div style='width:90px'><a class=a><svg width='90' height='10'></svg> </a><span>next</span></div>").root);
  expect(n.a.children.at(-1).tag).toBe("svg");
});

test("a trailing whitespace run in an inline can separate it from the next inline", () => {
  const n = byClass(read("<!doctype html><div><span class=a><b>X</b> </span> <span class=b><b>Y</b> </span><div>Z</div></div>").root);
  expect(n.a.children.at(-1)).toEqual({ text: " " });
  expect(n.b.children.at(-1).tag).toBe("b");
});

test("native selects keep the options without rendering their light-DOM indentation", () => {
  const n = byClass(read("<!doctype html><select class=a style='white-space:pre'>\n<option>A</option>\n<optgroup class=b label=B>\n<option>C</option>\n</optgroup>\n</select>").root);
  expect(n.a.children.map((child: any) => child.tag)).toEqual(["option", "optgroup"]);
  expect(n.b.children.map((child: any) => child.tag)).toEqual(["option"]);
  expect(n.b.text).toBeUndefined();
});

test("trailing space stops at an orthogonal inline or a wrap opportunity in nowrap text", () => {
  const n = byClass(read("<!doctype html><div><span class=a style='writing-mode:vertical-lr'><b>X</b> </span>Y</div><div style='white-space:nowrap;width:10ch'><span class=b style='white-space:normal'><b>12345</b> </span>67890</div>").root);
  expect(n.a.children.at(-1).tag).toBe("b");
  expect(n.b.children.at(-1).tag).toBe("b");
});

test("-webkit-flex and -webkit-inline-flex are flex containers: no text at the base or in a range; style keeps the word", () => {
  const n = byClass(read("<!doctype html><html><head><meta name=viewport content=\"width=device-width\"><style>\n.a { display: -webkit-flex }\n.b { display: flex }\n@media (min-width: 1000px) { .b { display: -webkit-flex } .c { display: -webkit-inline-flex } }\n.c { display: grid }\n.i > span { display: inline }\n</style></head><body>\n<div class=\"a i\"><span>a</span> <span>b</span></div>\n<div class=\"b i\"><span>a</span> <span>b</span></div>\n<div class=\"c i\"><span>a</span> <span>b</span></div>\n<div class=a><span style=\"position:static\">x</span><span>y</span></div>\n</body></html>").root);
  expect(n["a i"].text ?? null).toBe(null);
  expect(n["a i"].style.display).toBe("-webkit-flex");
  expect(n["b i"].text ?? null).toBe(null);
  expect(n["b i"].ranges.some((r: any) => r.text)).toBe(false);
  expect(n["c i"].ranges.some((r: any) => r.text)).toBe(false);
});

test("a flex container hidden in a range: its inline children lay out in lines there, so the range has its text", () => {
  const n = byClass(read("<!doctype html><style>.f { display: flex } @media (min-width: 1000px) { .f { display: none } }</style><div class=f><span>a</span><span>b</span></div>").root);
  expect(n.f.text ?? null).toBe(null);
  expect(n.f.ranges.find((r: any) => r.text)?.text?.["font-size"]).toBe("16px");
});
