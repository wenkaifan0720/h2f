// font-variant-numeric and -ligatures computed values in the grammar's order, whatever order the author wrote
// (probed, Chrome 156).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { keywordOrder } from "../src/computed.ts";

test("keywordOrder: the canonical order Chrome computes", () => {
  expect(keywordOrder("font-variant-numeric", "tabular-nums lining-nums")).toBe("lining-nums tabular-nums");
  expect(keywordOrder("font-variant-numeric", "slashed-zero ordinal diagonal-fractions proportional-nums oldstyle-nums")).toBe("oldstyle-nums proportional-nums diagonal-fractions ordinal slashed-zero");
  expect(keywordOrder("font-variant-numeric", "stacked-fractions tabular-nums")).toBe("tabular-nums stacked-fractions");
  expect(keywordOrder("font-variant-ligatures", "contextual historical-ligatures discretionary-ligatures common-ligatures")).toBe("common-ligatures discretionary-ligatures historical-ligatures contextual");
  expect(keywordOrder("font-variant-ligatures", "no-contextual no-common-ligatures")).toBe("no-common-ligatures no-contextual");
  expect(keywordOrder("font-variant-east-asian", "ruby full-width jis83")).toBe("jis83 full-width ruby");
  expect(keywordOrder("font-variant-numeric", "normal")).toBe("normal");
});

test("the text block keeps Chrome's order; the node style keeps the author's", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-fv-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><p style='font-variant-numeric: tabular-nums lining-nums'>1</p><p style='font-variant: tabular-nums small-caps lining-nums'>2</p>");
    const page = (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false }) as any).page;
    const ps: any[] = [];
    const w = (n: any) => { if (n.tag === "p") ps.push(n); for (const c of n.children ?? []) if (c.id) w(c); };
    w(page.root);
    expect(ps[0].style["font-variant-numeric"]).toBe("tabular-nums lining-nums");
    expect(ps[0].text["font-variant-numeric"]).toBe("lining-nums tabular-nums");
    expect(ps[1].text["font-variant-numeric"]).toBe("lining-nums tabular-nums");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
