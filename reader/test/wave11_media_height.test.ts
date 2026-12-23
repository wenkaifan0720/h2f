// Wave 11 (Round 4) tests: live runtime height / orientation / aspect-ratio `@media` predicates (`media:...`).
import { describe, expect, test } from "bun:test";
import { composeAt, readHtml } from "../src/build.ts";
import {
  evalMediaPredAt,
  evalSymbolicMedia,
  hasViewportHeightOrOrientationQuery,
  mediaMatches,
  serializeMediaPred,
  widthBounds,
} from "../src/media.ts";

function findById(node: any, id: string): any {
  if (!node || typeof node !== "object") return null;
  if (node.attrs?.id === id) return node;
  for (const c of node.children ?? []) {
    const hit = findById(c, id);
    if (hit) return hit;
  }
  return null;
}

describe("Wave 11 — height / orientation / aspect-ratio @media predicates", () => {
  test("hasViewportHeightOrOrientationQuery detects colon, boolean, orientation, aspect-ratio, and MQ4 range syntax", () => {
    expect(hasViewportHeightOrOrientationQuery("(min-height: 760px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(max-height: 920px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(max-device-height: 680px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(orientation: landscape)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(orientation: portrait) and (max-height: 920px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(min-aspect-ratio: 16/9)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(aspect-ratio >= 4/3)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(600px <= height <= 900px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(height > 700px)")).toBe(true);
    expect(hasViewportHeightOrOrientationQuery("(min-width: 768px) and (max-height: 600px)")).toBe(true);

    expect(hasViewportHeightOrOrientationQuery("(min-width: 768px)")).toBe(false);
    expect(hasViewportHeightOrOrientationQuery("(prefers-color-scheme: dark)")).toBe(false);
    expect(hasViewportHeightOrOrientationQuery("(min-resolution: 2dppx)")).toBe(false);
  });

  test("preserves base clamp(280px, 34vh, 380px) and emits live media:... states without bogus w=845 width cut (stress_dev_03 pattern)", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        #hero { min-height: clamp(280px, 34vh, 380px); }
        @media (orientation: landscape) and (min-height: 760px) { #hero { min-height: 320px; } }
        @media (orientation: portrait) and (max-height: 920px) { #hero { min-height: 292px; } }
        @media (max-height: 680px) { #hero { min-height: 280px; } }
      </style><div id="hero">Hero</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 820, 1440] },
    );

    const hero = findById(page.root, "hero");
    expect(hero.style["min-height"]).toBe("clamp(280px, 34vh, 380px)");
    expect(hero.ranges).toEqual([]);
    expect(Object.keys(hero.states)).toEqual([
      "media:o=landscape&h>=760",
      "media:o=portrait&h<=920",
      "media:h<=680",
    ]);
    expect(hero.states["media:o=landscape&h>=760"].style["min-height"]).toBe("320px");
    expect(hero.states["media:o=portrait&h<=920"].style["min-height"]).toBe("292px");
    expect(hero.states["media:h<=680"].style["min-height"]).toBe("280px");
    expect(Object.keys(page.stateIndex)).toEqual([
      "media:o=landscape&h>=760",
      "media:o=portrait&h<=920",
      "media:h<=680",
    ]);
  });

  test("supports MQ4 range syntax, aspect-ratio, em units, negation, and disjunction", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        #a { padding-top: 10px; }
        #b { padding-top: 10px; }
        #c { padding-top: 10px; }
        #d { padding-top: 10px; }
        @media (600px <= height <= 900px) { #a { padding-top: 20px; } }
        @media (min-aspect-ratio: 16/9) { #b { padding-top: 30px; } }
        @media not (orientation: portrait) { #c { padding-top: 40px; } }
        @media (min-height: 40em), (aspect-ratio < 1/1) { #d { padding-top: 50px; } }
      </style><div id="a">A</div><div id="b">B</div><div id="c">C</div><div id="d">D</div>`,
      { viewport: { width: 390, height: 844 } },
    );

    expect(findById(page.root, "a").states["media:h<=900&h>=600"]?.style["padding-top"]).toBe("20px");
    expect(findById(page.root, "b").states["media:ar>=16/9"]?.style["padding-top"]).toBe("30px");
    expect(findById(page.root, "c").states["media:o=landscape"]?.style["padding-top"]).toBe("40px");
    expect(findById(page.root, "d").states["media:h>=640|ar<1"]?.style["padding-top"]).toBe("50px");
  });

  test("combines width breakpoints with height/orientation queries cleanly across width bands", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        #a { padding-top: 12px; }
        #b { gap: 8px; }
        @media (min-width: 768px) and (max-height: 600px) { #a { padding-top: 4px; } }
        @media (orientation: landscape), (min-width: 1024px) { #b { gap: 24px; } }
      </style><div id="a">A</div><div id="b">B</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 820, 1440] },
    );

    const a = findById(page.root, "a");
    expect(a.style["padding-top"]).toBe("12px");
    expect(a.states["media:h<=600"]).toBeUndefined();
    const aWide = a.ranges.find((r: any) => r.min === 768);
    expect(aWide?.states?.["media:h<=600"]?.style["padding-top"]).toBe("4px");
    expect(composeAt(a, 390, "media:h<=600").style["padding-top"]).toBe("12px");
    expect(composeAt(a, 820, "media:h<=600").style["padding-top"]).toBe("4px");

    const b = findById(page.root, "b");
    expect(b.style["row-gap"]).toBe("8px");
    expect(b.states["media:o=landscape"]?.style["row-gap"]).toBe("24px");
    const bDesktop = b.ranges.find((r: any) => r.min === 1024);
    expect(bDesktop?.style["row-gap"]).toBe("24px");
  });

  test("orders implied height predicates general-before-specific and preserves stylesheet cascade order", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        .box { color: rgb(10, 10, 10); background-color: rgb(255, 255, 255); }
        @media (max-height: 680px) { .box { color: rgb(200, 0, 0); } }
        @media (max-height: 920px) { .box { color: rgb(0, 0, 200); background-color: rgb(0, 128, 0); } }
      </style><div id="box" class="box">Box</div>`,
      { viewport: { width: 390, height: 844 } },
    );

    const keys = Object.keys(page.stateIndex);
    // More general `h<=920` precedes more specific `h<=680`.
    expect(keys.indexOf("media:h<=920")).toBeLessThan(keys.indexOf("media:h<=680"));

    // For `#box`, later `max-height: 920px` beats earlier `max-height: 680px` at h<=680.
    const box = findById(page.root, "box");
    expect(box.states["media:h<=920"]?.style.color).toBe("rgb(0, 0, 200)");
    expect(box.states["media:h<=680"]?.style.color).toBe("rgb(0, 0, 200)");
  });

  test("emits compound media:... override when earlier overlapping rule has higher selector specificity", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        .inv { color: rgb(10, 10, 10); }
        @media (orientation: portrait) and (max-height: 920px) { #inv { color: rgb(0, 0, 255); } }
        @media (max-height: 680px) { .inv { color: rgb(255, 0, 0); } }
      </style><div id="inv" class="inv">Inv</div>`,
      { viewport: { width: 390, height: 844 } },
    );

    const keys = Object.keys(page.stateIndex);
    const inv = findById(page.root, "inv");
    expect(inv.states["media:o=portrait&h<=920"]?.style.color).toBe("rgb(0, 0, 255)");
    expect(inv.states["media:h<=680"]?.style.color).toBe("rgb(255, 0, 0)");
    const combKey = "media:o=portrait&h<=920 media:h<=680";
    expect(inv.states[combKey]?.style.color).toBe("rgb(0, 0, 255)");
    expect(keys.indexOf(combKey)).toBeGreaterThan(keys.indexOf("media:h<=680"));
  });

  test("combines prefers-color-scheme: dark with height media queries cleanly", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        #card { background-color: rgb(255, 255, 255); }
        @media (prefers-color-scheme: dark) { #card { background-color: rgb(20, 20, 20); } }
        @media (prefers-color-scheme: dark) and (max-height: 700px) { #card { background-color: rgb(40, 10, 60); } }
      </style><div id="card">Card</div>`,
      { viewport: { width: 390, height: 844 } },
    );

    const card = findById(page.root, "card");
    expect(card.states["scheme:dark"]?.style["background-color"]).toBe("rgb(20, 20, 20)");
    expect(card.states["scheme:dark media:h<=700"]?.style["background-color"]).toBe("rgb(40, 10, 60)");
    expect(card.states["media:h<=700"]).toBeUndefined();
  });

  test("keeps direct mediaMatches and states:false backward-compatible", () => {
    expect(mediaMatches("(orientation: landscape) and (min-height: 760px)", { width: 1440, height: 900 })).toBe(true);
    expect(mediaMatches("(orientation: landscape) and (min-height: 760px)", { width: 820, height: 1024 })).toBe(false);
    expect(
      mediaMatches("(orientation: landscape) and (min-height: 760px)", {
        width: 1440,
        height: 900,
        deferHeightQueries: true,
      }),
    ).toBe(false);
    expect(widthBounds(["(orientation: landscape)"], 844, false)).toContain(845);
    expect(widthBounds(["(orientation: landscape)"], 844, true)).toEqual([]);

    const sym = evalSymbolicMedia("(orientation: landscape) and (min-height: 760px)", { width: 390, height: 844 });
    expect(typeof sym).not.toBe("boolean");
    if (typeof sym !== "boolean") {
      expect(serializeMediaPred(sym)).toBe("o=landscape&h>=760");
      expect(evalMediaPredAt(sym, 1440, 900)).toBe(true);
      expect(evalMediaPredAt(sym, 820, 1024)).toBe(false);
    }
  });
});
