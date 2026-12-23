// Wave 9 reader fidelity regression tests:
// 1. Dark-mode-only rules, pseudo-states, negated light queries, and dark-only @font-face discovery
// 2. Dependent relative lengths (em/rem/calc) under fluid clamp()/vw font-size across widths
// 3. Fractional, equality, and narrow-window @media / @container query bounds
// 4. JSX warnings plumbing, inline style CSS comments, and cross-width diagnostic union
import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { composeAt, readHtml, readPage, readPageAsync } from "../src/build.ts";
import { exactWidthBounds, hasColorSchemeQuery, inWidthRange, widthBounds, widthRanges } from "../src/media.ts";
import { lowerJsxSource, styleObjectToCss } from "../src/jsx/index.ts";

function findById(node: any, id: string): any {
  if (!node || typeof node !== "object") return null;
  if (node.attrs?.id === id) return node;
  for (const c of node.children ?? []) {
    const hit = findById(c, id);
    if (hit) return hit;
  }
  return null;
}

/** Minimal valid SFNT font containing glyph "0" (600/1000 em advance) and "A" (600/1000 em advance). */
function tinyFont(): Buffer {
  const head = Buffer.alloc(54); head.writeUInt32BE(0x00010000, 0); head.writeUInt16BE(1000, 18);
  const hhea = Buffer.alloc(36); hhea.writeUInt32BE(0x00010000, 0); hhea.writeUInt16BE(2, 34);
  const hmtx = Buffer.alloc(8); hmtx.writeUInt16BE(500, 0); hmtx.writeUInt16BE(600, 4);
  const os2 = Buffer.alloc(96); os2.writeUInt16BE(2, 0); os2.writeInt16BE(500, 86);
  const sub = Buffer.alloc(32);
  sub.writeUInt16BE(4, 0); sub.writeUInt16BE(32, 2); sub.writeUInt16BE(4, 6);
  sub.writeUInt16BE(0x30, 14); sub.writeUInt16BE(0xffff, 16);
  sub.writeUInt16BE(0x30, 20); sub.writeUInt16BE(0xffff, 22);
  sub.writeInt16BE(1 - 0x30, 24); sub.writeInt16BE(1, 26);
  const cmap = Buffer.concat([Buffer.from([0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12]), sub]);
  const tables: [string, Buffer][] = [["OS/2", os2], ["cmap", cmap], ["head", head], ["hhea", hhea], ["hmtx", hmtx]];
  const dir = Buffer.alloc(12 + tables.length * 16);
  dir.writeUInt32BE(0x00010000, 0); dir.writeUInt16BE(tables.length, 4);
  let off = dir.length;
  tables.forEach(([tag, b], i) => {
    dir.write(tag, 12 + i * 16, "latin1");
    dir.writeUInt32BE(off, 12 + i * 16 + 8);
    dir.writeUInt32BE(b.length, 12 + i * 16 + 12);
    off += b.length;
  });
  return Buffer.concat([dir, ...tables.map(([, b]) => b)]);
}

describe("Wave 9 — 1. Dark-mode-only rules, states, negated light queries & @font-face", () => {
  test("discovers :hover (and compound/ranged states) present ONLY inside @media (prefers-color-scheme: dark)", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        .btn { color: rgb(20, 20, 20); background: rgb(240, 240, 240); }
        @media (prefers-color-scheme: dark) {
          .btn:hover { color: rgb(0, 255, 128); }
          .btn:hover:active { background: rgb(10, 20, 30); }
        }
        @media (prefers-color-scheme: dark) and (min-width: 900px) {
          .wide-only:hover { color: rgb(255, 180, 0); }
        }
      </style>
      <div id="btn" class="btn">Hover me</div>
      <div id="wide" class="wide-only">Wide hover</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 1024] },
    );

    const btn = findById(page.root, "btn");
    const wide = findById(page.root, "wide");
    const darkHoverKey = `scheme:dark ${btn.id}:hover`;
    const darkPressKey = `scheme:dark ${btn.id}:hover:active`;
    const darkWideHoverKey = `scheme:dark ${wide.id}:hover`;

    expect(page.stateIndex[darkHoverKey]).toEqual([btn.id]);
    expect(btn.states[darkHoverKey]?.style?.color).toBe("rgb(0, 255, 128)");
    expect(btn.states[darkHoverKey]?.text?.color).toBe("rgb(0, 255, 128)");

    expect(page.stateIndex[darkPressKey]).toEqual([btn.id]);
    expect(btn.states[darkPressKey]?.style?.["background-color"]).toBe("rgb(10, 20, 30)");

    expect(page.stateIndex[darkWideHoverKey]).toEqual([wide.id]);
    const wideRange = (wide.ranges ?? []).find((r: any) => r.min === 900);
    expect(wideRange?.states?.[darkWideHoverKey]?.style?.color).toBe("rgb(255, 180, 0)");
  });

  test("triggers dark scheme patch & state generation for @media not (prefers-color-scheme: light)", () => {
    expect(hasColorSchemeQuery("not (prefers-color-scheme: light)")).toBe(true);
    expect(hasColorSchemeQuery("screen and (not (prefers-color-scheme: light))")).toBe(true);
    expect(hasColorSchemeQuery("(prefers-color-scheme: /* comment */ dark)")).toBe(true);
    expect(hasColorSchemeQuery("(min-width: 768px)")).toBe(false);

    const { page } = readHtml(
      `<!doctype html><style>
        #card { color: rgb(10, 10, 10); background: rgb(255, 255, 255); }
        @media not (prefers-color-scheme: light) {
          #card { color: rgb(240, 240, 240); background: rgb(15, 23, 42); }
          #card:hover { color: rgb(56, 189, 248); }
        }
      </style><div id="card">Card</div>`,
      { viewport: { width: 390, height: 844 } },
    );

    const card = findById(page.root, "card");
    expect(page.stateIndex["scheme:dark"]).toContain(card.id);
    expect(card.states["scheme:dark"]?.style?.["background-color"]).toBe("rgb(15, 23, 42)");
    expect(card.states["scheme:dark"]?.text?.color).toBe("rgb(240, 240, 240)");

    const darkHoverKey = `scheme:dark ${card.id}:hover`;
    expect(page.stateIndex[darkHoverKey]).toEqual([card.id]);
    expect(card.states[darkHoverKey]?.style?.color).toBe("rgb(56, 189, 248)");
  });

  test("unions @font-face declared ONLY inside @media (prefers-color-scheme: dark) into page.fonts", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-w9-darkfont-"));
    try {
      const font = tinyFont();
      writeFileSync(join(dir, "light.ttf"), font);
      writeFileSync(join(dir, "dark.ttf"), font);
      const htmlPath = join(dir, "index.html");
      writeFileSync(
        htmlPath,
        `<!doctype html><style>
          @font-face { font-family: LightFace; src: url(light.ttf); }
          .hero { font-family: LightFace, sans-serif; }
          @media (prefers-color-scheme: dark) {
            @font-face { font-family: DarkOnlyFace; src: url(dark.ttf); }
            .hero { font-family: DarkOnlyFace, sans-serif; }
          }
        </style><div id="hero" class="hero">0</div>`,
      );
      const { page } = readPage(htmlPath, { viewport: { width: 390, height: 844 } });
      const families = page.fonts.map((f: any) => f.family);
      expect(families).toContain("LightFace");
      expect(families).toContain("DarkOnlyFace");
      const hero = findById(page.root, "hero");
      expect(hero.states["scheme:dark"]?.text?.["font-family"]).toBe("DarkOnlyFace, sans-serif");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("Wave 9 — 2. Dependent relative lengths under fluid clamp() font-size", () => {
  test("preserves live fluid em/calc lengths and agrees between direct reads and multi-width projection at 768, 820, and 1440", () => {
    const html = `<!doctype html><style>
      .hero {
        font-size: 16px;
        padding: 1em;
        margin-top: 0.5em;
        gap: 0.25em;
        border-radius: 0.5em;
        letter-spacing: 0.1em;
        line-height: 1.5em;
        width: calc(10em + 20px);
      }
      @media (min-width: 768px) {
        .hero { font-size: clamp(12px, 4vw, 52px); }
      }
    </style><div id="hero" class="hero">Fluid Heading</div>`;

    const multi = readHtml(html, { viewport: { width: 390, height: 844 }, widths: [390, 768, 820, 1440], states: false }).page;
    const multiHero = findById(multi.root, "hero");

    // Base 390px remains static px.
    expect(multiHero.style["padding-top"]).toBe("16px");
    expect(multiHero.style["letter-spacing"]).toBe("1.6px");
    expect(multiHero.text["font-size"]).toBe("16px");
    expect(multiHero.text["letter-spacing"]).toBe("1.6px");

    const expected: [number, string, string, string][] = [
      [768, "30.72px", "3.072px", "46.08px"],
      [820, "32.8px", "3.28px", "49.2px"],
      [1440, "52px", "5.2px", "78px"],
    ];

    for (const [w, expFs, expLs, expLh] of expected) {
      const direct = readHtml(html, { viewport: { width: w, height: 844 }, ranges: false, states: false }).page;
      const directHero = findById(direct.root, "hero");
      const projected = composeAt(multiHero, w, "");

      // Style declarations keep live viewport-relative expressions rather than freezing at 30.72px / 3.072px.
      expect(directHero.style["padding-top"]).toBe("clamp(12px, 4vw, 52px)");
      expect(directHero.style["letter-spacing"]).toBe("calc(0.1 * clamp(12px, 4vw, 52px))");
      expect(directHero.style["margin-top"]).toBe("calc(0.5 * clamp(12px, 4vw, 52px))");
      expect(directHero.style["row-gap"]).toBe("calc(0.25 * clamp(12px, 4vw, 52px))");
      expect(directHero.style["border-top-left-radius"]).toBe("calc(0.5 * clamp(12px, 4vw, 52px))");
      expect(directHero.style["line-height"]).toBe("calc(1.5 * clamp(12px, 4vw, 52px))");
      expect(directHero.style.width).toBe("calc((10 * clamp(12px, 4vw, 52px)) + 20px)");

      // Multi-width projection matches direct reader reads identically in both style and resolved text.
      expect(projected.style["padding-top"]).toBe(directHero.style["padding-top"]);
      expect(projected.style["letter-spacing"]).toBe(directHero.style["letter-spacing"]);
      expect(projected.style["margin-top"]).toBe(directHero.style["margin-top"]);
      expect(projected.style["border-top-left-radius"]).toBe(directHero.style["border-top-left-radius"]);
      expect(projected.style.width).toBe(directHero.style.width);

      expect(directHero.text["font-size"]).toBe(expFs);
      expect(directHero.text["letter-spacing"]).toBe(expLs);
      expect(directHero.text["line-height"]).toBe(expLh);
      expect(projected.text?.["font-size"]).toBe(expFs);
      expect(projected.text?.["letter-spacing"]).toBe(expLs);
      expect(projected.text?.["line-height"]).toBe(expLh);
    }
  });

  test("propagates fluid font-size to inherited/em-scaled child elements even without @media rules", () => {
    const html = `<!doctype html><style>
      .parent { font-size: clamp(12px, 4vw, 52px); }
      .child { font-size: 0.5em; padding: 1em; letter-spacing: 0.1em; }
    </style><div class="parent"><div id="child" class="child">Nested</div></div>`;

    const multi = readHtml(html, { viewport: { width: 768, height: 844 }, widths: [768, 820, 1440], states: false }).page;
    const child = findById(multi.root, "child");

    expect(child.style["font-size"]).toBe("calc(0.5 * clamp(12px, 4vw, 52px))");
    expect(child.style["padding-top"]).toBe("calc(0.5 * clamp(12px, 4vw, 52px))");
    expect(composeAt(child, 768, "").text?.["font-size"]).toBe("15.36px");
    expect(composeAt(child, 820, "").text?.["font-size"]).toBe("16.4px");
    expect(composeAt(child, 820, "").text?.["letter-spacing"]).toBe("1.64px");
    expect(composeAt(child, 1440, "").text?.["font-size"]).toBe("26px");
    expect(composeAt(child, 1440, "").text?.["letter-spacing"]).toBe("2.6px");
  });
});

describe("Wave 9 — 3. Fractional, equality & narrow-window @media / @container bounds", () => {
  test("solves linear calc equality (width = calc(50vw + 201px)) -> 402px algebraically", () => {
    expect(widthBounds(["(width = calc(50vw + 201px))"])).toEqual([402, 403]);
    expect(exactWidthBounds(["(width = calc(50vw + 201px))"])).toEqual([402]);

    const { page } = readHtml(
      `<!doctype html><style>
        #t { color: rgb(10, 10, 10); }
        @media (width = calc(50vw + 201px)) { #t { color: rgb(0, 160, 0); } }
      </style><div id="t">Exact</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 768, 1440], states: false },
    );
    const t = findById(page.root, "t");
    const hit = (t.ranges ?? []).find((r: any) => r.min === 402 && r.max === 402);
    expect(hit).toBeDefined();
    expect(hit.style.color).toBe("rgb(0, 160, 0)");
    expect(composeAt(t, 401, "").style.color).toBe("rgb(10, 10, 10)");
    expect(composeAt(t, 402, "").style.color).toBe("rgb(0, 160, 0)");
    expect(composeAt(t, 403, "").style.color).toBe("rgb(10, 10, 10)");
  });

  test("preserves fractional half-pixel media bounds like (min-width: 768.5px) and fractional equality roots while keeping integer min/max compatible", () => {
    expect(exactWidthBounds(["(min-width: 768.5px)"])).toEqual([768.5]);
    expect(widthBounds(["(min-width: 768.5px)"])).toEqual([769]);

    const ranges = widthRanges(["(min-width: 768.5px)"], 390, [390, 768, 768.5, 769]);
    expect(ranges).toHaveLength(2);
    expect(inWidthRange(768, ranges[0]!)).toBe(true);
    expect(inWidthRange(768.5, ranges[0]!)).toBe(false);
    expect(inWidthRange(768.5, ranges[1]!)).toBe(true);
    expect(inWidthRange(769, ranges[1]!)).toBe(true);
    // Legacy integer min/max remain exact & non-overlapping for emitter Band.fromJson.
    expect([ranges[0]!.min, ranges[0]!.max]).toEqual([0, 768]);
    expect([ranges[1]!.min, ranges[1]!.max]).toEqual([769, null]);
    expect(ranges[1]!.minExact).toBe(768.5);

    const { page } = readHtml(
      `<!doctype html><style>
        #t { color: red; }
        @media (min-width: 768.5px) { #t { color: green; } }
      </style><div id="t">HalfPx</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 768, 768.5, 769], states: false },
    );
    const t = findById(page.root, "t");
    expect(composeAt(t, 768, "").style.color).toBe("red");
    expect(composeAt(t, 768.5, "").style.color).toBe("green");
    expect(composeAt(t, 769, "").style.color).toBe("green");

    // Fractional calc equality root: width = calc(50vw + 200.25px) => w = 400.5px.
    const { page: eqPage } = readHtml(
      `<!doctype html><style>
        #e { color: red; }
        @media (width = calc(50vw + 200.25px)) { #e { color: blue; } }
      </style><div id="e">FracEq</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 768], states: false },
    );
    const e = findById(eqPage.root, "e");
    expect(composeAt(e, 400, "").style.color).toBe("red");
    expect(composeAt(e, 400.5, "").style.color).toBe("blue");
    expect(composeAt(e, 401, "").style.color).toBe("red");
  });

  test("discovers narrow @container window on 50vw container ((201px <= width <= 202px) -> 402..404px)", () => {
    const { page } = readHtml(
      `<!doctype html><style>
        body { margin: 0; }
        .wrap { width: 50vw; container-type: inline-size; }
        #t { color: black; }
        @container (201px <= width <= 202px) {
          #t { color: rgb(0, 180, 90); }
        }
      </style><div class="wrap"><div id="t">NarrowCQ</div></div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 768, 1440], states: false },
    );
    const t = findById(page.root, "t");
    const win = (t.ranges ?? []).find((r: any) => r.min === 402 && r.max === 404);
    expect(win).toBeDefined();
    expect(win.style.color).toBe("rgb(0, 180, 90)");
    expect(composeAt(t, 401, "").style.color).toBe("black");
    expect(composeAt(t, 402, "").style.color).toBe("rgb(0, 180, 90)");
    expect(composeAt(t, 404, "").style.color).toBe("rgb(0, 180, 90)");
    expect(composeAt(t, 405, "").style.color).toBe("black");
  });
});

describe("Wave 9 — 4. JSX inline style CSS comments, warnings plumbing & cross-width diagnostic union", () => {
  test("strips CSS comments in JSX inline style objects safely while rejecting injection with diagnostics", () => {
    const rejected: { prop: string; reason: string }[] = [];
    const css = styleObjectToCss(
      {
        color: "red/*ok*/",
        border: "1px/*w*/solid/*s*/blue",
        content: '"/*keep-in-string*/"',
        backgroundImage: "url(data:image/svg+xml;base64,abc)",
        margin: "4px/*ok*/; opacity: 0.1",
        padding: "8px/*unterminated",
      },
      (prop, reason) => rejected.push({ prop, reason }),
    );
    expect(css).toContain("color: red");
    expect(css).toContain("border: 1px solid blue");
    expect(css).toContain('content: "/*keep-in-string*/"');
    expect(css).toContain("background-image: url(data:image/svg+xml;base64,abc)");
    expect(css).not.toContain("opacity");
    expect(css).not.toContain("padding");
    expect(rejected.some((r) => r.prop === "margin" && r.reason.includes("unsafe"))).toBe(true);
    expect(rejected.some((r) => r.prop === "padding" && r.reason.includes("unterminated"))).toBe(true);
  });

  test("populates JSX lowering warnings for dropped handlers/props/styles and merges them into readPage messages", async () => {
    const src = `
      export default function Card({ onHover }: { onHover?: () => void }) {
        return (
          <div
            id="card"
            ref="cardRef"
            onMouseEnter={onHover}
            style={{ color: "red/*ok*/", background: "blue; position: fixed" }}
          >
            Hello
          </div>
        );
      }
    `;
    const lowered = lowerJsxSource(src, "/tmp/card_warn.tsx", { tailwind: false });
    expect(lowered.html).toContain('style="color: red"');
    expect(lowered.warnings.some((w) => w.includes("onMouseEnter"))).toBe(true);
    expect(lowered.warnings.some((w) => w.includes('"ref"'))).toBe(true);
    expect(lowered.warnings.some((w) => w.includes('"background"') && w.includes("unsafe"))).toBe(true);

    const dir = mkdtempSync(join(tmpdir(), "h2f-w9-jsxwarn-"));
    try {
      const file = join(dir, "Card.tsx");
      writeFileSync(file, src);
      const { page, messages } = await readPageAsync(file, {
        viewport: { width: 390, height: 844 },
        siteRoot: dir,
        tailwind: false,
      });
      const card = findById(page.root, "card");
      expect(card.style.color).toBe("red");
      expect(messages.list.some((m) => m.what.includes("onMouseEnter"))).toBe(true);
      expect(messages.list.some((m) => m.what.includes('"ref"'))).toBe(true);
      expect(messages.list.some((m) => m.what.includes('"background"'))).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("unions desktop-only and dark-only diagnostics across width bands & schemes (deduplicated with context)", () => {
    const { messages } = readHtml(
      `<!doctype html><style>
        #box { color: rgb(10, 10, 10); }
        @media (min-width: 1024px) {
          #box { background-color: var(--desktop-missing); }
        }
        @media (prefers-color-scheme: dark) {
          #box { border-color: var(--dark-missing); }
        }
      </style><div id="box">Diag</div>`,
      { viewport: { width: 390, height: 844 }, widths: [390, 1440] },
    );

    const desktopMsg = messages.list.find((m) => m.what.includes("background-color"));
    expect(desktopMsg).toBeDefined();
    expect(desktopMsg!.what).toContain("var() with no value");
    expect(desktopMsg!.what).toContain("1024");

    const darkMsg = messages.list.find((m) => m.what.includes("border-color"));
    expect(darkMsg).toBeDefined();
    expect(darkMsg!.what).toContain("scheme:dark");
  });
});
