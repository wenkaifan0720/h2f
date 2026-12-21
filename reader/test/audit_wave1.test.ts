import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage, readPageAsync } from "../src/build.ts";
import { lowerJsxSource } from "../src/jsx/index.ts";

function readHtmlPage(html: string, opts?: { states?: boolean; ranges?: boolean; widths?: number[] }) {
  const dir = mkdtempSync(join(tmpdir(), "h2f-wave1-"));
  try {
    const file = join(dir, "page.html");
    writeFileSync(file, `<!doctype html><html><head><meta charset=utf-8></head><body>${html}</body></html>`);
    return readPage(file, {
      viewport: { width: 390, height: 844 },
      states: opts?.states ?? false,
      ranges: opts?.ranges ?? false,
      ...(opts?.widths ? { widths: opts.widths } : {}),
    }) as any;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function findById(node: any, id: string): any {
  if (!node) return null;
  if (node.attrs?.id === id) return node;
  for (const c of node.children ?? []) {
    const found = findById(c, id);
    if (found) return found;
  }
  return null;
}

describe("Audit Wave 1 — CSS cascade, selectors, states, sizing & DoS", () => {
  test("nested @layer uses hierarchy post-order (a.b < a.d < a < c, parent beats sublayer)", () => {
    const r1 = readHtmlPage(`
      <style>
        @layer a.b, c, a.d;
        @layer a.d { #t { color: red; } }
        @layer c { #t { color: green; } }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(r1.page.root, "t")?.style?.color).toBe("green");

    const r2 = readHtmlPage(`
      <style>
        @layer a {
          #t { color: green; }
          @layer b { #t { color: red; } }
        }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(r2.page.root, "t")?.style?.color).toBe("green");
  });

  test("@supports selector(...) and not selector(...) match Chromium", () => {
    const r = readHtmlPage(`
      <style>
        #a { color: red; }
        #b { color: green; }
        @supports selector(:has(a)) { #a { color: green; } }
        @supports not selector(:has(a)) { #b { color: red; } }
      </style>
      <div id="a">A</div><div id="b">B</div>
    `);
    expect(findById(r.page.root, "a")?.style?.color).toBe("green");
    expect(findById(r.page.root, "b")?.style?.color).toBe("green");
  });

  test("interleaved declarations after nested & rule win in source order", () => {
    const r = readHtmlPage(`
      <style>
        #t {
          color: red;
          & { color: orange; }
          color: green;
        }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(r.page.root, "t")?.style?.color).toBe("green");
  });

  test("order keys never overflow past 1000 declarations in a single rule", () => {
    const decls = Array.from({ length: 1200 }, (_, i) => `--v${i}: ${i};`).join(" ");
    const r = readHtmlPage(`
      <style>
        :root { ${decls} --x: red; }
        :root { --x: green; }
        #t { color: var(--x); }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(r.page.root, "t")?.style?.color).toBe("green");
  });

  test("revert-layer works for custom properties and all: revert-layer / all: initial", () => {
    const rCustom = readHtmlPage(`
      <style>
        @layer a, b;
        @layer a { #t { --brand: green; } }
        @layer b { #t { --brand: revert-layer; } }
        #t { color: var(--brand, red); }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(rCustom.page.root, "t")?.style?.color).toBe("green");

    const rAllRevert = readHtmlPage(`
      <style>
        @layer a, b;
        @layer a { #t { color: green; } }
        @layer b { #t { all: revert-layer; } }
      </style>
      <div id="t">X</div>
    `);
    expect(findById(rAllRevert.page.root, "t")?.style?.color).toBe("green");

    const rAllInit = readHtmlPage(`
      <style>
        body { color: red; font-size: 28px; }
        #t { all: initial; }
      </style>
      <div id="t">X</div>
    `);
    const t = findById(rAllInit.page.root, "t");
    expect(t?.style?.color).toBe("rgb(0, 0, 0)");
    expect(t?.style?.["font-size"]).toBe("16px");
  });

  test("var() inside quoted CSS string stays literal", () => {
    const r = readHtmlPage(`
      <style>
        #t { --x: green; }
        #t::before { content: "var(--x)"; }
      </style>
      <div id="t">X</div>
    `);
    const t = findById(r.page.root, "t");
    expect(t?.pseudo?.before?.style?.content).toBe('"var(--x)"');
  });

  test("forgiving :is() keeps valid branches and :dir(rtl) honors dir=auto", () => {
    const r = readHtmlPage(`
      <style>
        #a { color: red; }
        #a:is(.card, :unknown-future-pseudo) { color: green; }
        #b { color: red; }
        #b:dir(rtl) { color: green; }
      </style>
      <div id="a" class="card">X</div>
      <div id="b" dir="auto">مرحبا</div>
    `);
    expect(findById(r.page.root, "a")?.style?.color).toBe("green");
    expect(findById(r.page.root, "b")?.style?.color).toBe("green");
  });

  test("compound CSS and Tailwind states (:checked:hover) emit combined state delta", async () => {
    const r = readHtmlPage(
      `
      <style>
        input { width: 30px; height: 30px; appearance: none; background: blue; }
        input:checked:hover { background: red; }
      </style>
      <input id="cb" type="checkbox">
      `,
      { states: true },
    );
    const cb = findById(r.page.root, "cb");
    const keys = Object.keys(cb?.states ?? {});
    const combinedKey = keys.find((k) => k.includes(":checked") && k.includes(":hover"));
    expect(combinedKey).toBeDefined();
    expect(cb.states[combinedKey!].style["background-color"]).toBe("red");

    const dir = mkdtempSync(join(tmpdir(), "h2f-wave1-jsx-state-"));
    try {
      const jsxPath = join(dir, "cb.jsx");
      writeFileSync(
        jsxPath,
        `export default function Screen() {
          return <input id="cb" type="checkbox" className="appearance-none size-6 bg-blue-500 checked:hover:bg-red-500" />;
        }`,
      );
      const rJsx: any = await readPageAsync(jsxPath, {
        viewport: { width: 390, height: 844 },
        states: true,
        ranges: false,
      });
      const cbJsx = findById(rJsx.page.root, "cb");
      const jsxKeys = Object.keys(cbJsx?.states ?? {});
      const jsxCombined = jsxKeys.find((k) => k.includes(":checked") && k.includes(":hover"));
      expect(jsxCombined).toBeDefined();
      expect(cbJsx.states[jsxCombined!].style["background-color"]).toBeDefined();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("negative calc() font-size clamps computed text font-size to 0px", () => {
    const r = readHtmlPage(`<div id="t" style="font-size: calc(5vw - 25px)">Text</div>`);
    const t = findById(r.page.root, "t");
    expect(t?.text?.["font-size"]).toBe("0px");
  });

  test("28-level nested & & selector DoS terminates immediately under cap", () => {
    const open = "& & { ".repeat(28);
    const close = " }".repeat(28);
    const start = performance.now();
    const r = readHtmlPage(`<style>.a { ${open} color: green; ${close} }</style><div class="a">Hi</div>`);
    const elapsed = performance.now() - start;
    expect(elapsed).toBeLessThan(2000);
    expect(r.messages.list.some((m: any) => /nested selector exceeded/i.test(m.what))).toBe(true);
  });
});

describe("Audit Wave 1 — Pure UI-JSX strict evaluation & safe idioms", () => {
  test("unbound calls, unknown identifiers, computed forbidden methods, and non-iterable spreads throw visibly", () => {
    expect(() =>
      lowerJsxSource(`export default function Screen() { return <div>{renderTitle()}</div>; }`, "test.jsx"),
    ).toThrow(/not defined|not callable/i);

    expect(() =>
      lowerJsxSource(
        `export default function Screen() { const data = [1, 2, 3]; return <div>{data["evilMethod"]()}</div>; }`,
        "test.jsx",
      ),
    ).toThrow(/allowlist|not allowed/i);

    expect(() =>
      lowerJsxSource(
        `export default function Screen() { const x = 42; return <div>{[...x]}</div>; }`,
        "test.jsx",
      ),
    ).toThrow(/non-iterable/i);
  });

  test("supports Math.PI, [...Array(n)], string spread, string.at(-1), Array.from, reduce, sort/reverse/fill copies, flat, findIndex, Object.fromEntries, Intl.NumberFormat, switch, and bitwise ops", () => {
    const lowered = lowerJsxSource(
      `export default function Screen() {
        const r = 10;
        const circ = (2 * Math.PI * r).toFixed(2);
        const stars = [...Array(3)].map((_, i) => i + 1).join(",");
        const chars = [..."abc"].join("-");
        const last = "abc".at(-1);
        const fromLen = Array.from({ length: 4 }, (_, i) => i * 2).join(",");
        const sum = [1, 2, 3, 4].reduce((a, b) => a + b, 0);
        const sumComputed = [1, 2, 3]["reduce"]((a, b) => a + b, 0);
        const orig = [3, 1, 2];
        const sorted = orig.sort((a, b) => a - b).join(",");
        const stillOrig = orig.join(",");
        const rev = orig.reverse().join(",");
        const filled = [0, 0, 0].fill(7, 1).join(",");
        const flat = [[1, [2]], 3].flat(2).join(",");
        const fidx = ["x", "y", "z"].findIndex((v) => v === "y");
        const obj = Object.fromEntries([["k", "v"]]);
        const fmt = new Intl.NumberFormat("en-US", { maximumFractionDigits: 1 }).format(1234.56);
        const loc = (9876.5).toLocaleString("en-US");
        const bits = (5 | 2) + (1 << 3) + (~0);
        const label = (() => {
          switch (fidx) {
            case 0: return "zero";
            case 1: return "one";
            default: return "other";
          }
        })();
        return (
          <div>
            <span data-k="circ">{circ}</span>
            <span data-k="stars">{stars}</span>
            <span data-k="chars">{chars}</span>
            <span data-k="last">{last}</span>
            <span data-k="fromLen">{fromLen}</span>
            <span data-k="sum">{sum}/{sumComputed}</span>
            <span data-k="sort">{sorted}|{stillOrig}|{rev}|{filled}</span>
            <span data-k="flat">{flat}|{fidx}|{obj.k}|{label}</span>
            <span data-k="num">{fmt}|{loc}|{bits}|{Number.MAX_SAFE_INTEGER}</span>
          </div>
        );
      }`,
      "idioms.tsx",
    );
    expect(lowered.html).toContain(">62.83<");
    expect(lowered.html).toContain(">1,2,3<");
    expect(lowered.html).toContain(">a-b-c<");
    expect(lowered.html).toContain(">c<");
    expect(lowered.html).toContain(">0,2,4,6<");
    expect(lowered.html).toContain(">10/6<");
    expect(lowered.html).toContain(">1,2,3|3,1,2|2,1,3|0,7,7<");
    expect(lowered.html).toContain(">1,2,3|1|v|one<");
    expect(lowered.html).toContain(`>1,234.6|9,876.5|14|${Number.MAX_SAFE_INTEGER}<`);
  });
});
