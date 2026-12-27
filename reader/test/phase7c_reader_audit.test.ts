// Phase 7C reader audit tests:
// - Astra C1: negated selector polarity (:not(:not(...))), positive host discovery inside
//   negated relational selectors (:not(:has(...))), no fake data-h2never attribute, nested :is & siblings.
// - Astra C2: implicit grid track container-query sizing, explicit+implicit spans, genuinely unknown
//   implicit tracks (Kleene 3-valued logic), and O(1) bounded placement arithmetic for huge indices.
// - Astra T1 (reader side): HTML §4.9.11 table colspan/rowspan clamping.
import { describe, expect, test } from "bun:test";
import { readHtml } from "../src/build.ts";
import { analysePart } from "../src/states.ts";

type Node = {
  id: string;
  tag?: string;
  attrs?: Record<string, string>;
  style?: Record<string, string>;
  states?: Record<string, { style?: Record<string, string> }>;
  children?: Node[];
};

function findByClass(root: Node, cls: string): Node | null {
  const classes = (root.attrs?.class ?? "").split(/\s+/);
  if (classes.includes(cls)) return root;
  for (const k of root.children ?? []) {
    const found = findByClass(k, cls);
    if (found) return found;
  }
  return null;
}

function findByTag(root: Node, tag: string): Node | null {
  if (root.tag === tag) return root;
  for (const k of root.children ?? []) {
    const found = findByTag(k, tag);
    if (found) return found;
  }
  return null;
}

describe("Phase 7C — C1 negated selector polarity & positive host discovery", () => {
  const runCardCase = (selector: string) => {
    const html = `<!doctype html><html><head><style>
      .card { background-color: rgb(10, 20, 30); }
      ${selector} { background-color: rgb(200, 40, 50); }
    </style></head><body>
      <div class="card" data-h2never="">
        <div tabindex="0" class="dot" data-h2never="">Y</div>
        <input type="checkbox" data-h2never="" />
      </div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 400 }, widths: [400] });
    const root = page.root as unknown as Node;
    const card = findByClass(root, "card")!;
    const dot = findByClass(root, "dot")!;
    const input = findByTag(root, "input")!;
    return { page, card, dot, input };
  };

  test("positive and negated :has(input:checked) register checked owner, subject, rest style, and delta", () => {
    const pos = runCardCase(".card:has(input:checked)");
    const posKey = `${pos.input.id}:checked`;
    expect(pos.page.stateIndex[posKey]).toContain(pos.card.id);
    expect(pos.card.style?.["background-color"]).toBe("rgb(10, 20, 30)");
    expect(pos.card.states?.[posKey]?.style?.["background-color"]).toBe("rgb(200, 40, 50)");

    const neg = runCardCase(".card:not(:has(input:checked))");
    const negKey = `${neg.input.id}:checked`;
    expect(neg.page.stateIndex[negKey]).toContain(neg.card.id);
    expect(neg.card.style?.["background-color"]).toBe("rgb(200, 40, 50)");
    expect(neg.card.states?.[negKey]?.style?.["background-color"]).toBe("rgb(10, 20, 30)");
  });

  test("positive and negated :has(.dot:hover) register hover owner, subject, rest style, and delta", () => {
    const pos = runCardCase(".card:has(.dot:hover)");
    const posKey = `${pos.dot.id}:hover`;
    expect(pos.page.stateIndex[posKey]).toContain(pos.card.id);
    expect(pos.card.style?.["background-color"]).toBe("rgb(10, 20, 30)");
    expect(pos.card.states?.[posKey]?.style?.["background-color"]).toBe("rgb(200, 40, 50)");

    const neg = runCardCase(".card:not(:has(.dot:hover))");
    const negKey = `${neg.dot.id}:hover`;
    expect(neg.page.stateIndex[negKey]).toContain(neg.card.id);
    expect(neg.card.style?.["background-color"]).toBe("rgb(200, 40, 50)");
    expect(neg.card.states?.[negKey]?.style?.["background-color"]).toBe("rgb(10, 20, 30)");
  });

  test("single and double negation (:hover, :not(:hover), :not(:not(:hover))) preserve polarity and deltas", () => {
    const hover = runCardCase(".card:hover");
    const hKey = `${hover.card.id}:hover`;
    expect(hover.page.stateIndex[hKey]).toContain(hover.card.id);
    expect(hover.card.style?.["background-color"]).toBe("rgb(10, 20, 30)");
    expect(hover.card.states?.[hKey]?.style?.["background-color"]).toBe("rgb(200, 40, 50)");

    const notHover = runCardCase(".card:not(:hover)");
    const nhKey = `${notHover.card.id}:hover`;
    expect(notHover.page.stateIndex[nhKey]).toContain(notHover.card.id);
    expect(notHover.card.style?.["background-color"]).toBe("rgb(200, 40, 50)");
    expect(notHover.card.states?.[nhKey]?.style?.["background-color"]).toBe("rgb(10, 20, 30)");

    const dblNotHover = runCardCase(".card:not(:not(:hover))");
    const dnhKey = `${dblNotHover.card.id}:hover`;
    expect(dblNotHover.page.stateIndex[dnhKey]).toContain(dblNotHover.card.id);
    expect(dblNotHover.card.style?.["background-color"]).toBe("rgb(10, 20, 30)");
    expect(dblNotHover.card.states?.[dnhKey]?.style?.["background-color"]).toBe("rgb(200, 40, 50)");
  });

  test("negated :is(), sibling combinators, double negation across :has(), and no data-h2never sentinel", () => {
    const html = `<!doctype html><html><head><style>
      .panel { color: rgb(1, 2, 3); }
      .trigger:not(:not(:hover)) + .panel { color: rgb(255, 0, 0); }
      .box { background-color: rgb(10, 10, 10); }
      .box:not(:is(.off, .live:hover)) { background-color: rgb(0, 128, 0); }
      .wrap { border-top-color: rgb(1, 1, 1); }
      .wrap:not(:has(.lead + .dot:hover)) { border-top-color: rgb(0, 0, 255); }
      .allchecked { opacity: 0.5; }
      .allchecked:not(:has(input:not(:checked))) { opacity: 1; }
    </style></head><body>
      <button class="trigger">T</button><div class="panel">P</div>
      <div class="box live">B</div>
      <div class="wrap"><span class="lead">L</span><span class="dot">D</span></div>
      <div class="allchecked"><input type="checkbox" class="chk" /></div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 400 }, widths: [400] });
    const root = page.root as unknown as Node;
    const trigger = findByClass(root, "trigger")!;
    const panel = findByClass(root, "panel")!;
    const box = findByClass(root, "box")!;
    const wrap = findByClass(root, "wrap")!;
    const dot = findByClass(root, "dot")!;
    const allchecked = findByClass(root, "allchecked")!;
    const chk = findByClass(root, "chk")!;

    expect(page.stateIndex[`${trigger.id}:hover`]).toContain(panel.id);
    expect(panel.style?.color).toBe("rgb(1, 2, 3)");
    expect(panel.states?.[`${trigger.id}:hover`]?.style?.color).toBe("rgb(255, 0, 0)");

    expect(page.stateIndex[`${box.id}:hover`]).toContain(box.id);
    expect(box.style?.["background-color"]).toBe("rgb(0, 128, 0)");
    expect(box.states?.[`${box.id}:hover`]?.style?.["background-color"]).toBe("rgb(10, 10, 10)");

    expect(page.stateIndex[`${dot.id}:hover`]).toContain(wrap.id);
    expect(wrap.style?.["border-top-color"]).toBe("rgb(0, 0, 255)");
    expect(wrap.states?.[`${dot.id}:hover`]?.style?.["border-top-color"]).toBe("rgb(1, 1, 1)");

    expect(page.stateIndex[`${chk.id}:checked`]).toContain(allchecked.id);
    expect(allchecked.style?.opacity).toBe("0.5");
    expect(allchecked.states?.[`${chk.id}:checked`]?.style?.opacity).toBe("1");

    // Parity metadata and absence of user-addressable data-h2never sentinel.
    for (const [sel, wantNeg] of [
      [".card:hover", false],
      [".card:not(:hover)", true],
      [".card:not(:not(:hover))", false],
      [".card:not(:has(input:checked))", true],
      [".card:not(:has(input:not(:checked)))", false],
    ] as const) {
      const a = analysePart(sel);
      expect(a).not.toBeNull();
      expect(a!.occ![0]!.negated).toBe(wantNeg);
      expect(a!.relaxed).not.toContain("data-h2never");
      expect(a!.occ![0]!.host).not.toContain("data-h2never");
    }
  });
});

describe("Phase 7C — C2 implicit grid tracks & container query sizing", () => {
  const runGridContainer = (gridCss: string, tileCss: string, extraCss = "") => {
    const html = `<!doctype html><html><head><style>
      .grid { display: grid; width: 400px; ${gridCss} }
      .tile { container-type: inline-size; ${tileCss} }
      .msg { color: rgb(0, 128, 0); }
      @container (min-width: 150px) { .msg { color: rgb(255, 0, 0); } }
      ${extraCss}
    </style></head><body>
      <div class="grid"><div class="tile"><div class="msg">hello</div></div></div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 300 }, widths: [400] });
    return findByClass(page.root as unknown as Node, "msg")!;
  };

  test("known fixed implicit grid-auto-columns resolve exact cell width across placement syntaxes", () => {
    const baseGrid = "grid-template-columns: 100px 200px; grid-auto-columns: 50px;";
    // Explicit columns: 100px -> green, 200px -> red.
    expect(runGridContainer(baseGrid, "grid-column: 1 / 2;").style?.color).toBe("rgb(0, 128, 0)");
    expect(runGridContainer(baseGrid, "grid-column: 2 / 3;").style?.color).toBe("rgb(255, 0, 0)");

    // Wholly implicit 50px column across all placement forms -> green (NOT parent 400px red!).
    for (const placement of [
      "grid-column: 3 / 4;",
      "grid-column: 3 / span 1;",
      "grid-column: 3;",
      "grid-column: 4 / 5;",
      "grid-column: 1000000 / 1000001;",
    ]) {
      const msg = runGridContainer(
        baseGrid,
        placement,
        "@container (max-width: 60px) { .msg { background-color: rgb(1, 2, 3); } }",
      );
      expect(msg.style?.color).toBe("rgb(0, 128, 0)");
      expect(msg.style?.["background-color"]).toBe("rgb(1, 2, 3)");
    }
  });

  test("cycling multi-track grid-auto-columns and negative implicit lines", () => {
    const grid = "grid-template-columns: 100px 200px; grid-auto-columns: 50px 180px;";
    expect(runGridContainer(grid, "grid-column: 3 / 4;").style?.color).toBe("rgb(0, 128, 0)"); // 50px
    expect(runGridContainer(grid, "grid-column: 4 / 5;").style?.color).toBe("rgb(255, 0, 0)"); // 180px
    expect(runGridContainer(grid, "grid-column: 5 / 6;").style?.color).toBe("rgb(0, 128, 0)"); // 50px
    // Negative implicit tracks before track 0 cycle backwards: -1 -> 180px, -2 -> 50px.
    expect(runGridContainer(grid, "grid-column: -4 / -3;").style?.color).toBe("rgb(255, 0, 0)");
    expect(runGridContainer(grid, "grid-column: -5 / -4;").style?.color).toBe("rgb(0, 128, 0)");
    // Bounded O(1) huge index span across two alternating implicit tracks: 50 + 180 = 230px.
    const huge = runGridContainer(
      grid,
      "grid-column: 999999 / 1000001;",
      "@container (min-width: 225px) and (max-width: 235px) { .msg { background-color: rgb(9, 8, 7); } }",
    );
    expect(huge.style?.color).toBe("rgb(255, 0, 0)");
    expect(huge.style?.["background-color"]).toBe("rgb(9, 8, 7)");
  });

  test("spanning an explicit and implicit track sums both track widths plus column-gap", () => {
    // Explicit col 2 (200px) + implicit col 3 (50px) + gap (10px) = 260px.
    const msg = runGridContainer(
      "grid-template-columns: 100px 200px; grid-auto-columns: 50px; column-gap: 10px;",
      "grid-column: 2 / 4;",
      "@container (min-width: 255px) and (max-width: 265px) { .msg { background-color: rgb(42, 42, 42); } }",
    );
    expect(msg.style?.color).toBe("rgb(255, 0, 0)");
    expect(msg.style?.["background-color"]).toBe("rgb(42, 42, 42)");
  });

  test("genuinely unknown implicit track (auto) does not fall back to parent width and honors Kleene unknown", () => {
    const msg = runGridContainer(
      "grid-template-columns: 100px 200px; grid-auto-columns: auto;",
      "grid-column: 3 / 4;",
      "@container not (min-width: 150px) { .msg { background-color: rgb(99, 0, 99); } }",
    );
    // Unknown inline-size matches neither `(min-width: 150px)` nor `not (min-width: 150px)`.
    expect(msg.style?.color).toBe("rgb(0, 128, 0)");
    expect(msg.style?.["background-color"]).toBeUndefined();

    // An explicit non-percentage width on the container itself still resolves definitely.
    const explicitW = runGridContainer(
      "grid-template-columns: 100px 200px; grid-auto-columns: auto;",
      "grid-column: 3 / 4; width: 180px;",
    );
    expect(explicitW.style?.color).toBe("rgb(255, 0, 0)");
  });
});

describe("Phase 7C — T1 reader-side HTML table span normalization", () => {
  test("clamps oversized td/th colspan and rowspan per HTML Living Standard §4.9.11", () => {
    const html = `<!doctype html><html><body><table><tr>
      <td class="c1" colspan="999999" rowspan="999999">A</td>
      <th class="c2" colspan="0" rowspan="0">B</th>
      <td class="c3" colspan="abc" rowspan="-5">C</td>
    </tr></table></body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 300 }, widths: [400] });
    const root = page.root as unknown as Node;
    const c1 = findByClass(root, "c1")!;
    const c2 = findByClass(root, "c2")!;
    const c3 = findByClass(root, "c3")!;
    expect(c1.attrs?.colspan).toBe("1000");
    expect(c1.attrs?.rowspan).toBe("65534");
    expect(c2.attrs?.colspan).toBe("1");
    expect(c2.attrs?.rowspan).toBe("0");
    expect(c3.attrs?.colspan).toBe("1");
    expect(c3.attrs?.rowspan).toBe("1");
  });
});
