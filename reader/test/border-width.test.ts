// A border side's width: initial medium (3px); computed 0 when that side's style is none or hidden. Outline and
// column-rule widths are not zeroed (probed, Chrome 156).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

test("keyword border widths compute as Chrome does", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-bw-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><div style=\"border: 2px solid; border-width: initial\">a</div><div style=\"border: 2px solid; border-top-width: unset\">b</div><div style=\"border-style: solid\">c</div><style>.p{border:5px solid}</style>\n<div style=\"outline: 2px solid; outline-width: initial\">o1</div>\n<div style=\"outline-width: initial\">o2</div>\n<div style=\"column-rule: 2px solid; column-rule-width: initial; columns: 2\">c1</div>\n<div style=\"column-rule-width: initial\">c2</div>\n<div class=p><div style=\"border-top-width: inherit\">i1</div><div style=\"border-top-width: inherit; border-top-style: dashed\">i2</div></div>\n<div style=\"border-top: 4px none; border-top-width: unset\">n1</div>\n<div style=\"border: 2px hidden; border-left-width: initial\">h1</div>");
    const page = (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any).page;
    const got: string[] = [];
    const w = (n: any) => { if (n.tag === "div") got.push(Object.entries(n.style).filter(([k]) => /width$/.test(k)).map(([k, v]) => k + ":" + v).join(" ")); for (const c of n.children ?? []) if (c.id) w(c); };
    w(page.root);
    expect(got).toEqual([
      "border-top-width:3px border-right-width:3px border-bottom-width:3px border-left-width:3px",
      "border-right-width:2px border-bottom-width:2px border-left-width:2px border-top-width:3px",
      "",
      "outline-width:3px",
      "outline-width:3px",
      "column-rule-width:3px column-width:auto",
      "column-rule-width:3px",
      "border-top-width:5px border-right-width:5px border-bottom-width:5px border-left-width:5px",
      "border-top-width:0px",
      "border-top-width:5px",
      "border-top-width:0px",
      "border-top-width:2px border-right-width:2px border-bottom-width:2px border-left-width:0px",
    ]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
