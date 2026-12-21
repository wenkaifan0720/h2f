import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { readPage } from "../src/build.ts";

function runHtml(html: string, width = 1440, ranges = true) {
  const dir = mkdtempSync(join(tmpdir(), "h2f_cq_"));
  try {
    const file = join(dir, "index.html");
    writeFileSync(file, html);
    return readPage(file, {
      viewport: { width, height: 900 },
      ranges,
      states: false,
      scheme: "light",
    });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function findByClass(node: any, cls: string): any {
  if (node?.attrs?.class?.split(/\s+/).includes(cls)) return node;
  for (const k of node?.children ?? []) {
    const hit = findByClass(k, cls);
    if (hit) return hit;
  }
  return null;
}

describe("CSS Containment Level 3: @container size queries", () => {
  test("evaluates max-width / min-width against nearest inline-size container content width", () => {
    const html = `<!doctype html><html><head><style>
      body { margin: 0; }
      .panel { width: 460px; padding: 20px; box-sizing: border-box; container-type: inline-size; }
      .item { display: flex; gap: 16px; }
      @container (max-width: 440px) {
        .item { display: grid; gap: 8px; }
      }
      @container (min-width: 500px) {
        .item { gap: 32px; }
      }
    </style></head><body>
      <div class="panel"><div class="item"><span>A</span><span>B</span></div></div>
    </body></html>`;
    const { page, messages } = runHtml(html, 1200, false);
    // 460px border-box - 40px horizontal padding = 420px content width <= 440px
    const item = findByClass(page.root, "item");
    expect(item.style.display).toBe("grid");
    expect(item.style["row-gap"]).toBe("8px");
    expect(messages.list.some((m) => m.what.includes("@container"))).toBe(false);
  });

  test("resolves named @container queries against matching container-name ancestor", () => {
    const html = `<!doctype html><html><head><style>
      body { margin: 0; }
      .outer { width: 800px; container-name: shell; container-type: inline-size; }
      .inner { width: 300px; container-name: card; container-type: inline-size; }
      .target { color: rgb(10, 10, 10); }
      @container shell (inline-size >= 700px) {
        .target { color: rgb(0, 128, 0); }
      }
      @container card (width >= 500px) {
        .target { color: rgb(255, 0, 0); }
      }
    </style></head><body>
      <div class="outer"><div class="inner"><div class="target">Hi</div></div></div>
    </body></html>`;
    const { page } = runHtml(html, 1200, false);
    const target = findByClass(page.root, "target");
    expect(target.text.color).toBe("rgb(0, 128, 0)");
  });

  test("computes grid-column container widths and auto-discovers responsive breakpoints", () => {
    const html = `<!doctype html><html><head><style>
      body { margin: 0; }
      .grid { display: grid; grid-template-columns: repeat(12, minmax(0, 1fr)); column-gap: 20px; padding: 0 20px; box-sizing: border-box; }
      .half { grid-column: span 6; container-type: inline-size; }
      .card { display: flex; }
      @container (min-width: 500px) {
        .card { display: grid; grid-template-columns: 1fr 1fr; }
      }
    </style></head><body>
      <div class="grid"><div class="half"><div class="card"><span>1</span><span>2</span></div></div></div>
    </body></html>`;
    // At 1440px: avail = 1400, 12 cols with 20px gap -> col = (1400 - 220)/12 = 98.33, span 6 = 690px >= 500px -> grid
    // At 390px: avail = 350, span 6 = 165px < 500px -> flex
    const { page } = runHtml(html, 1440, true);
    const card = findByClass(page.root, "card");
    expect(card.style.display).toBe("grid");
    const narrowRange = (card.ranges ?? []).find((r: any) => r.min <= 390 && (r.max === null || r.max >= 390));
    expect(narrowRange).toBeDefined();
    expect(narrowRange.style.display).toBe("flex");
  });

  test("warns cleanly and fails closed on non-size @container style() queries", () => {
    const html = `<!doctype html><html><head><style>
      .box { container-type: inline-size; --theme: dark; }
      .label { color: rgb(0, 0, 0); }
      @container style(--theme: dark) {
        .label { color: rgb(255, 255, 255); }
      }
    </style></head><body>
      <div class="box"><div class="label">Text</div></div>
    </body></html>`;
    const { page, messages } = runHtml(html, 800, false);
    const label = findByClass(page.root, "label");
    expect(label.text.color).toBe("rgb(0, 0, 0)");
    expect(messages.list.some((m) => m.what.includes("@container non-size query"))).toBe(true);
  });

  test("resolves 100cqw opacity across grid tracks, flex shrink/grow+width/minWidth/margins, and opposing abs insets", () => {
    const html = `<!doctype html><html><head><style>body{margin:0;}</style></head><body>
      <div style="display:grid;grid-template-columns:1fr 1fr"><div style="container-type:inline-size"><div class="cq-grid-large" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">A</div></div></div>
      <div style="display:grid;grid-template-columns:200px 1fr"><div style="container-type:inline-size"><div class="cq-grid-fixed" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">B</div></div></div>
      <div style="display:flex;width:300px"><div style="container-type:inline-size;width:100%;flex:1"><div class="cq-grow" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">C</div></div><div style="width:100px"></div></div>
      <div style="display:flex;width:320px"><div style="container-type:inline-size;width:250px"><div class="cq-shrink" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">D</div></div><div style="width:200px"></div></div>
      <div style="display:flex;width:390px"><div style="container-type:inline-size;flex:1"><div class="cq-flex-min" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">E</div></div><div style="flex:1;min-width:260px"></div></div>
      <div style="display:flex;width:300px"><div style="container-type:inline-size;flex:1;margin-left:100px"><div class="cq-margin" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">F</div></div></div>
      <div style="position:relative;width:360px"><div style="container-type:inline-size;position:absolute;left:0px;right:160px"><div class="cq-abs" style="opacity:clamp(0, (100cqw - 246px) / 30px, 1)">G</div></div></div>
      <div style="display:grid;grid-template-columns:1fr 1fr"><div style="container-type:inline-size"><div class="cq-grid-small" style="opacity:clamp(0, (288px - 100cqw) / 30px, 1)">H</div></div></div>
    </body></html>`;
    const { page } = runHtml(html, 390, false);
    for (const cls of ["cq-grid-large", "cq-grid-fixed", "cq-grow", "cq-shrink", "cq-flex-min", "cq-margin", "cq-abs"]) {
      expect(findByClass(page.root, cls).style.opacity).toBe("0");
    }
    expect(findByClass(page.root, "cq-grid-small").style.opacity).toBe("1");
  });

  test("evaluates arithmetic @media calc/min/max/clamp/vw bounds and comments", () => {
    const html = `<!doctype html><html><head><style>
      .a, .b, .c, .d, .e { display: none; }
      @media (width < calc(20rem + 140px)) { .a { display: block; } }
      @media (width < min(450px, 40rem)) { .b { display: block; } }
      @media (width < max(410px, 40rem)) { .c { display: block; } }
      @media (width < clamp(400px, 70vw, 600px)) { .d { display: block; } }
      @media (width/*c*/< 40rem) { .e { display: block; } }
    </style></head><body>
      <div class="a">A</div><div class="b">B</div><div class="c">C</div><div class="d">D</div><div class="e">E</div>
    </body></html>`;
    const narrow = runHtml(html, 390, false).page;
    for (const cls of ["a", "b", "c", "d", "e"]) {
      expect(findByClass(narrow.root, cls).style.display).toBe("block");
    }
    const wide = runHtml(html, 700, false).page;
    for (const cls of ["a", "b", "c", "d", "e"]) {
      expect(findByClass(wide.root, cls).style.display).toBe("none");
    }
  });

  test("resolves Round 22 grid/flex/abs/axis container sizing and @container/@media arithmetic crossings", () => {
    const html = `<!doctype html><html><head><style>
      body{margin:0;}
      .qcalc, .qmax, .minf, .mvw, .mvh { display: block; }
      @container (width < calc(20rem + 140px)) { .qcalc { display: none; } }
      @container (width < max(24rem, 400px)) { .qmax { display: none; } }
      @media (width < clamp(none, 410px, 600px)) { .minf { display: none; } }
      @media (width < calc(50vw + 200px)) { .mvw { display: none; } }
      @media (width < calc(50vh - 20px)) { .mvh { display: none; } }
    </style></head><body>
      <div style="display:grid;grid-template-columns:1fr auto"><div style="container-type:inline-size"><div class="g-auto" style="opacity:clamp(0, (250px - 100cqw) / 10px, 1)">A</div></div><div style="width:64px"></div></div>
      <div style="display:grid;grid-template-columns:minmax(0,1fr) max-content"><div style="container-type:inline-size"><div class="g-res" style="opacity:clamp(0, (240px - 100cqw) / 10px, 1)">B</div></div><div style="width:64px"></div></div>
      <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr))"><div style="container-type:inline-size"><div class="g-fit" style="opacity:clamp(0, (240px - 100cqw) / 10px, 1)">C</div></div></div>
      <div style="display:grid;grid-template-columns:minmax(90px,240px) 1fr"><div style="container-type:inline-size"><div class="g-fixed" style="opacity:clamp(0, (140px - 100cqw) / 10px, 1)">D</div></div></div>
      <div style="display:grid;grid-template-columns:1fr minmax(280px,1fr)"><div style="container-type:inline-size"><div class="g-min" style="opacity:clamp(0, (100cqw - 145px) / 10px, 1)">E</div></div></div>
      <div style="display:grid;grid-template-columns:0.5fr"><div style="container-type:inline-size"><div class="g-frac" style="opacity:clamp(0, (100cqw - 255px) / 10px, 1)">F</div></div></div>
      <div style="display:flex;width:390px"><div style="container-type:inline-size;flex:1"><div class="f-auto" style="opacity:clamp(0, (100cqw - 260px) / 10px, 1)">G</div></div><div style="display:flex"><div style="width:175px"></div></div></div>
      <div style="display:flex;width:390px"><div style="container-type:inline-size;width:250px"><div class="f-automin" style="opacity:clamp(0, (100cqw - 200px) / 10px, 1)">H</div></div><div style="width:210px"><div style="width:205px"></div></div></div>
      <div style="display:flex;width:390px"><div style="container-type:inline-size;flex:1"><div class="f-content" style="opacity:clamp(0, (100cqw - 245px) / 10px, 1)">I</div></div><div style="flex:0 0 auto"><div style="width:180px"></div></div></div>
      <div style="position:relative;width:360px"><div style="container-type:inline-size;position:absolute;right:0px"><div class="abs-auto" style="opacity:clamp(0, (100cqw - 200px) / 10px, 1)">J</div></div></div>
      <div style="height:200px"><div style="container-type:inline-size;width:180px;height:120px"><div class="h-only" style="opacity:clamp(0, (240px - 100cqh) / 10px, 1)">K</div></div></div>
      <div style="container-type:inline-size"><div class="qcalc">Q1</div><div class="qmax">Q2</div></div>
      <div class="minf">M1</div><div class="mvw">M2</div><div class="mvh">M3</div>
    </body></html>`;
    const { page } = runHtml(html, 390, true);
    for (const cls of ["g-auto", "g-res", "g-fit", "g-fixed", "g-min", "g-frac", "f-auto", "f-automin", "f-content", "abs-auto", "h-only"]) {
      expect(findByClass(page.root, cls).style.opacity).toBe("0");
    }
    expect(findByClass(page.root, "qcalc").style.display).toBe("none");
    expect(findByClass(page.root, "qmax").style.display).toBe("none");
    expect(findByClass(page.root, "minf").style.display).toBe("none");
    expect(findByClass(page.root, "mvw").style.display).toBe("none");
    expect(findByClass(page.root, "mvh").style.display).toBe("none");
    // Verify exact responsive range boundaries at height=900: 400 (50vw+200), 430 (50vh-20 @ 900), 410 (clamp(none,410px,600px)).
    expect((findByClass(page.root, "mvw").ranges as { min: number }[]).some((r) => r.min === 400)).toBe(true);
    expect((findByClass(page.root, "mvh").ranges as { min: number }[]).some((r) => r.min === 430)).toBe(true);
    expect((findByClass(page.root, "minf").ranges as { min: number }[]).some((r) => r.min === 410)).toBe(true);
  });
});
