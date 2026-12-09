// Values Chrome 156 drops at parse time (step 8, WPT): a negative value where a longhand takes none (keywords.json
// nonNegative), and a
// display it does not take (grid-lanes; the three-keyword list-item values are the only three-word ones it does).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const styles = (css: string, ids: string[]) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-nonneg-"));
  try {
    writeFileSync(join(dir, "p.html"), "<!doctype html><style>" + css + "</style>" + ids.map((i) => '<div id="' + i + '"></div>').join(""));
    const page = (readPage(join(dir, "p.html"), { viewport: { width: 800, height: 600 }, states: false }) as any).page;
    const out: Record<string, any> = {};
    const walk = (n: any) => { if (n.tag === "div") out[ids[Object.keys(out).length]!] = n.style; for (const c of n.children ?? []) walk(c); };
    walk(page.root);
    return out;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("a negative length, number or percentage is dropped where Chrome takes none; the earlier declaration stays", () => {
  const s = styles("#a { min-width: 10px; min-width: -1px; max-height: -2%; padding-left: -3px; line-height: -1; margin-left: -4px; text-indent: -5px; } #b { width: calc(10px - 20px); flex-grow: -1; z-index: -2; }", ["a", "b"]);
  expect(s.a["min-width"]).toBe("10px");
  expect(s.a["max-height"]).toBeUndefined();
  expect(s.a["padding-left"]).toBeUndefined();
  expect(s.a["line-height"]).toBeUndefined();
  expect(s.a["margin-left"]).toBe("-4px");
  expect(s.a["text-indent"]).toBe("-5px");
  expect(s.b.width).toBeDefined(); // calc() is clamped at use, never dropped
  expect(s.b["flex-grow"]).toBeUndefined();
  expect(s.b["z-index"]).toBe("-2");
});

test("a whitespace run kept between inline-level boxes draws a space in its parent's face; one beside a <br> draws none", () => {
  const fontsOf = (body: string) => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-wsfont-"));
    try {
      writeFileSync(join(dir, "p.html"), "<!doctype html><style>body { font: 10px monospace } span { display: inline-block; width: 10px; height: 10px }</style>" + body);
      return ((readPage(join(dir, "p.html"), { viewport: { width: 800, height: 600 }, states: false }) as any).page.fonts as any[]).map((f) => f.family);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  expect(fontsOf("<div><span></span>\n<span></span></div>")).toEqual(["Courier"]);
  expect(fontsOf('<div style="font-size: 0"><span></span> <span></span></div>')).toEqual(["Courier"]);
  expect(fontsOf("<div><span></span><br>\n<span></span></div>")).toEqual([]);
  expect(fontsOf('<div style="display: flex"><span></span> <span></span></div>')).toEqual([]);
});

test("display: grid-lanes in any form is dropped; the three-keyword list-item values are kept the way Chrome writes them", () => {
  const s = styles("#a { display: flex; display: inline grid-lanes; } #b { display: grid-lanes; } #c { display: inline flow-root list-item; } #d { display: list-item block flow; } #e { display: flow list-item inline; } #f { display: block flex list-item; }", ["a", "b", "c", "d", "e", "f"]);
  expect(s.a.display).toBe("flex");
  expect(s.b.display).toBe("block");
  expect(s.c.display).toBe("inline flow-root list-item");
  expect(s.d.display).toBe("list-item");
  expect(s.e.display).toBe("inline list-item");
  expect(s.f.display).toBe("block");
});
