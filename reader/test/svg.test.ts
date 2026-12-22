import { expect, test } from "bun:test";
import { existsSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readHtml, readPage } from "../src/build.ts";

// expected: the resolver's svgMarkup run in Chrome 156 (headless shell 156.0.8078.4) on the same documents
function svgOf(html: string): string {
  const dir = mkdtempSync(join(tmpdir(), "h2f-svg-"));
  try {
    const file = join(dir, "page.html");
    writeFileSync(file, html);
    const { page } = readPage(file, { viewport: { width: 390, height: 844 } }) as any;
    const find = (n: any): any => n.svg ? n : (n.children ?? []).map((c: any) => (c.tag ? find(c) : null)).find(Boolean);
    return find(page.root).svg;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// expected: the resolver's svgMarkup with svgAuthor (v2.5) in Chrome 156 on the same markup
test("computed paint onto shapes, text properties onto text, currentColor where paint follows the svg's color", () => {
  expect(svgOf("<!doctype html><style>.ln{stroke:#15121c;stroke-width:2} .k{fill:#15121c} svg{color:#336699} .c{color:red}</style>\n<svg viewBox=\"0 0 10 10\" aria-hidden=\"true\"><path d=\"M0 0\" class=\"ln k\" stroke-width=\"3.2\"/><circle class=\"ln\" fill=\"currentColor\" r=\"2\"/><g class=\"c\"><rect fill=\"currentColor\" width=\"2\" height=\"2\" style=\"\"/></g><text font-size=\"4\" x=\"1\" y=\"5\">Hi</text><linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"currentColor\"/></linearGradient><path d=\"M1 1\" fill=\"url(#g)\" stroke-dasharray=\"2 1\"/></svg>")).toBe("<svg viewBox=\"0 0 10 10\" aria-hidden=\"true\" xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M0 0\" class=\"ln k\" stroke-width=\"2\" fill=\"rgb(21, 18, 28)\" stroke=\"rgb(21, 18, 28)\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></path><circle class=\"ln\" fill=\"currentColor\" r=\"2\" stroke=\"rgb(21, 18, 28)\" stroke-width=\"2\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></circle><g class=\"c\"><rect fill=\"rgb(255, 0, 0)\" width=\"2\" height=\"2\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></rect></g><text font-size=\"4\" x=\"1\" y=\"5\" fill=\"rgb(0, 0, 0)\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\" font-family=\"Times\" font-weight=\"400\" font-style=\"normal\" letter-spacing=\"normal\" text-anchor=\"start\" dominant-baseline=\"auto\">Hi</text><linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"rgb(51, 102, 153)\"></stop></linearGradient><path d=\"M1 1\" fill=\"url(#g)\" stroke-dasharray=\"2, 1\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></path></svg>");
});

test("an inherited currentColor fill is read against each element's own color", () => {
  expect(svgOf("<!doctype html><style>svg{color:#336699}</style><svg viewBox=\"0 0 24 24\" fill=\"currentColor\"><path d=\"M1 1\"/><g style=\"color:red\"><path d=\"M2 2\"/></g><path d=\"M3 3\" fill=\"#123456\"/></svg>")).toBe("<svg viewBox=\"0 0 24 24\" fill=\"currentColor\" xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M1 1\" fill=\"currentColor\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></path><g style=\"color:red\"><path d=\"M2 2\" fill=\"rgb(255, 0, 0)\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></path></g><path d=\"M3 3\" fill=\"rgb(18, 52, 86)\" stroke=\"none\" stroke-width=\"1\" stroke-linecap=\"butt\" stroke-linejoin=\"miter\"></path></svg>");
});

test("a presentation width with no unit stays out of style (CDP: parsedOk false) but sizes the svg; stroke-width keeps its number", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-svg-"));
  try {
    const file = join(dir, "page.html");
    writeFileSync(file, '<!doctype html><svg width="40" height="40" stroke-width="3"><circle r="2"/></svg>');
    const { page } = readPage(file, { viewport: { width: 390, height: 844 } }) as any;
    const find = (n: any): any => n.svg ? n : (n.children ?? []).map((c: any) => (c.tag ? find(c) : null)).find(Boolean);
    const svg = find(page.root);
    expect(svg.style.width).toBeUndefined();
    expect(svg.style.height).toBeUndefined();
    expect(svg.style["stroke-width"]).toBe("3");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("(v2.5) author CSS the markup alone would lose is written as attributes: opacity, display, geometry", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-svg-"));
  try {
    const file = join(dir, "page.html");
    writeFileSync(file, '<!doctype html><style>.dim{opacity:.45}.big{r:5px}.gone{display:none}</style><svg width="40" height="40"><rect class="dim" width="4" height="4"/><circle class="big" r="2"/><path style="opacity:0.35" d="M0 0h1"/><g class="gone"><circle r="1"/></g><circle r="3" opacity="0.5"/></svg>');
    const { page } = readPage(file, { viewport: { width: 390, height: 844 } }) as any;
    const find = (n: any): any => n.svg ? n : (n.children ?? []).map((c: any) => (c.tag ? find(c) : null)).find(Boolean);
    const svg: string = find(page.root).svg;
    expect(svg).toMatch(/<rect class="dim" width="4" height="4"[^>]* opacity="0.45">/);
    expect(svg).toMatch(/<circle class="big" r="5"/);
    expect(svg).toMatch(/<path style="opacity:0.35" d="M0 0h1"[^>]* opacity="0.35">/);
    expect(svg).toMatch(/<g class="gone" display="none">/);
    expect(svg).toMatch(/<circle r="3" opacity="0.5"[^>]*>/);
    expect(svg).not.toMatch(/opacity="0.5"[^>]*opacity=/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test.skipIf(!existsSync("/System/Library/Fonts/Helvetica.ttc"))("SVG text keeps its glyphs and registers the inherited, tspan and fallback faces", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-svg-faces-"));
  try {
    const file = join(dir, "page.html");
    writeFileSync(file, `<!doctype html><style>
      @font-face {font-family: Label; font-weight: 651 1000; src: url(file:///System/Library/Fonts/Helvetica.ttc)}
      svg {font-family: Label; font-weight: 700} tspan {font: 16px Courier}
    </style><svg><defs><text font-family="Georgia">unused</text></defs>
      <g display="none"><text font-family="Times">hidden</text></g><text>North 17<tspan>✍ A</tspan></text></svg>`);
    const { page } = readPage(file, { viewport: { width: 390, height: 220 }, states: false }) as any;
    const faces = page.fonts.map((f: any) => [f.family, f.weight]);
    expect(faces).toContainEqual(["Label", "651 1000"]);
    expect(faces).toContainEqual(["Courier", "400"]);
    expect(faces.some(([family]: string[]) => family === "Georgia" || family === "Times")).toBe(false);
    const svg = page.root.children.find((el: any) => el.tag === "body").children.find((el: any) => el.tag === "svg").svg;
    expect(svg).toContain(">North 17<tspan");
    expect(svg).toContain(">✍ A</tspan>");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("readHtml drops overridden root svg opacity attr and clears unused/transparent root fill=currentColor", () => {
  const opHtml = '<!doctype html><html><body><svg opacity="0" style="opacity:1" width="60" height="60"><rect width="60" height="60" fill="red"/></svg></body></html>';
  const { page: opPage } = readHtml(opHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" });
  const findSvg = (n: any): any => (n.svg ? n : (n.children ?? []).map(findSvg).find(Boolean));
  const opSvg = findSvg(opPage.root);
  expect(opSvg.style.opacity).toBe("1");
  expect(opSvg.svg).not.toContain('opacity="0"');

  for (const body of [
    '<div style="color:transparent"><svg fill="currentColor" width="50" height="50"><circle cx="25" cy="25" r="20" color="red"/></svg></div>',
    '<div style="color:transparent"><svg fill="currentColor" width="50" height="50"><g color="teal"><circle cx="25" cy="25" r="20"/></g></svg></div>',
  ]) {
    const { page } = readHtml(`<!doctype html><html><body>${body}</body></html>`, {
      viewport: { width: 390, height: 844 },
      ranges: false,
      states: false,
      scheme: "light",
    });
    const node = findSvg(page.root);
    expect(node.svg).toContain('fill="none"');
    expect(node.svg).not.toContain("currentColor");
    expect(node.svg).toMatch(/fill="rgb\(/);
  }

  // Zero root <svg width="0" height="0"> overridden by CSS updates the serialized width/height attributes.
  const cssSizeHtml = '<!doctype html><html><head><style>.s{width:40px;height:40px}</style></head><body><svg width="0" height="0" class="s"><rect width="20" height="20"/></svg></body></html>';
  const { page: cssSizePage } = readHtml(cssSizeHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" });
  const cssSizeSvg = findSvg(cssSizePage.root);
  expect(cssSizeSvg.svg).toContain('width="40"');
  expect(cssSizeSvg.svg).toContain('height="40"');

  // Relative font-size (1em / 100%) inside a font-size:0 parent stays 0px rather than falling back to 16px.
  const zeroFontHtml = '<!doctype html><html><body><div style="font-size:0"><span id="a" style="font-size:1em">A</span><span id="b" style="font-size:100%">B</span></div></body></html>';
  const { page: zfPage } = readHtml(zeroFontHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" });
  const walk = (n: any): any[] => [n, ...(n.children ?? []).flatMap(walk)];
  const spans = walk(zfPage.root).filter((n: any) => n.tag === "span");
  expect(spans.map((s: any) => s.text["font-size"])).toEqual(["0px", "0px"]);

  // Root <svg> stale display/visibility/size-auto/w-full/min-size overrides + descendant visibility restoration.
  const dispHtml = '<!doctype html><html><head><style>.b{display:block}</style></head><body><svg display="none" class="b"><rect width="25" height="25" fill="red"/></svg></body></html>';
  expect(findSvg(readHtml(dispHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).not.toContain('display="none"');

  const autoHtml = '<!doctype html><html><head><style>.a{width:auto;height:auto}</style></head><body><svg width="0" height="0" class="a" viewBox="0 0 45 45"><rect width="25" height="25" fill="red"/></svg></body></html>';
  const autoSvg = findSvg(readHtml(autoHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(autoSvg).not.toContain('width="0"');
  expect(autoSvg).not.toContain('height="0"');

  const minHtml = '<!doctype html><html><head><style>.m{min-width:40px;min-height:40px}</style></head><body><svg width="0" height="0" class="m"><rect width="25" height="25" fill="red"/></svg></body></html>';
  const minSvg = findSvg(readHtml(minHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(minSvg).toContain('width="40"');
  expect(minSvg).toContain('height="40"');

  const visGroupHtml = '<!doctype html><html><body><svg visibility="hidden" width="45" height="45"><g visibility="visible"><rect width="25" height="25" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(visGroupHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).not.toContain('visibility="hidden"');

  // Inner SVG elements collapsed by CSS scale / transform / filter / clip-path materialize display="none".
  for (const css of [
    ".h{scale:0}",
    ".h{scale:0% 1}",
    ".h{transform:scale(0)}",
    ".h{filter:opacity(0)}",
    ".h{clip-path:inset(50%)}",
  ]) {
    const h = `<!doctype html><html><head><style>${css}</style></head><body><svg width="45" height="45"><g class="h"><rect width="25" height="25" fill="red"/></g></svg></body></html>`;
    const s = findSvg(readHtml(h, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
    expect(s).toContain('display="none"');
  }

  // Nested <svg class="z"> does NOT get fake width="0" height="0" written by CSS (matching Chromium).
  const nestedCssHtml = '<!doctype html><html><head><style>.z{width:0px;height:0px}</style></head><body><svg width="45" height="45"><svg class="z"><rect width="25" height="25" fill="red"/></svg></svg></body></html>';
  expect(findSvg(readHtml(nestedCssHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).not.toContain('width="0"');

  // CSS Variables Level 1 §3: cyclic custom properties become guaranteed-invalid (ignoring internal fallback).
  const cycHtml = '<!doctype html><html><body><div id="a" style="--foo:var(--foo, transparent);color:var(--foo, red)">A</div><div id="b" style="--foo:var(--foo, blue);color:var(--foo, transparent)">B</div><div id="c" style="--x:var(--y, red);--y:var(--x, red);color:var(--x, transparent)">C</div><div id="d" style="--g:red;--a:var(--b,var(--g));--b:var(--missing) var(--a);color:var(--a,transparent)">D</div><div id="e" style="--b:red;--a:var(--b,var(--a));color:var(--a,transparent)">E</div></body></html>';
  const cycPage = readHtml(cycHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page;
  const divs = walk(cycPage.root).filter((n: any) => n.tag === "div");
  expect(divs.map((d: any) => d.text.color)).toEqual(["rgb(255, 0, 0)", "rgba(0, 0, 0, 0)", "rgba(0, 0, 0, 0)", "rgba(0, 0, 0, 0)", "rgb(255, 0, 0)"]);

  // Inner SVG clip-path inset(100% 0 0) / inset(calc(50%)) / rotate:x 90deg / edge-on composed 3D transforms collapse, while non-edge-on rotations stay visible.
  for (const css of [
    ".h{clip-path:inset(100% 0 0)}",
    ".h{clip-path:inset(calc(50%))}",
    ".h{rotate:x 90deg}",
    ".h{transform:perspective(500px) rotateX(90deg)}",
    ".h{transform:rotateX(90deg) rotateY(0deg)}",
    ".h{transform:rotateX(45deg) rotateX(45deg)}",
    ".h{transform:rotateX(45deg) translateX(8px) rotateX(45deg)}",
    ".h{transform:rotateX(45deg) rotateX(calc(45deg))}",
    ".h{transform:translateX(calc(4px + 4px)) rotateX(45deg) rotateX(45deg)}",
    ".h{transform:scale(calc(1)) rotateY(45deg) rotateY(45deg)}",
    ".h{transform:rotateY(45deg) scale(calc(20px / 20px)) rotateY(45deg)}",
    ".h{transform:rotateX(45deg) rotateX(calc(90deg / (4px / 2px)))}",
    ".h{transform:rotateX(calc(90deg * 4px / 4px))}",
    ".h{transform:rotateX(calc(90deg * 1px / 2px)) rotateX(45deg)}",
    ".h{transform:rotateY(45deg) rotateY(calc(1turn * 10px / 80px))}",
    ".h{transform:rotateY(45deg) scale(calc(2px * 1px / 1px / 2px)) rotateY(45deg)}",
    ".h{transform:rotateY(45deg) scale(calc(20cqw / 20cqw)) rotateY(45deg)}",
    ".h{transform:rotateY(45deg) scale(calc(96dpi / 1dppx)) rotateY(45deg)}",
    ".h{rotate:90deg 1 0 0}",
    ".h{rotate:45deg 1 0 0;transform:rotateX(45deg)}",
    ".h{transform:rotateX(4.5e+1deg) rotateX(45deg)}",
    ".h{rotate:x 45deg;transform:rotateX(45deg)}",
    ".h{transform:rotateY(45deg) scaleY(0.8) rotateY(45deg)}",
    ".h{transform:rotateX(30deg) rotateY(0deg) rotateX(60deg)}",
    ".h{transform:rotateX(90deg) rotateX(-90deg)}",
  ]) {
    const h = `<!doctype html><html><head><style>${css}</style></head><body><svg width="45" height="45"><g class="h"><rect width="25" height="25" fill="red"/></g></svg></body></html>`;
    expect(findSvg(readHtml(h, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('display="none"');
  }
  const rotVisibleHtml = '<!doctype html><html><body><svg width="45" height="45"><g style="transform:rotateX(30deg) translateX(8px) rotateX(30deg)"><rect width="25" height="25" fill="red"/></g></svg></body></html>';
  const rotVisibleSvg = findSvg(readHtml(rotVisibleHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(rotVisibleSvg).not.toContain('display="none"');
  expect(rotVisibleSvg).toContain('transform="matrix(1 0 0 0.5 8 0)"');
  expect(rotVisibleSvg).not.toContain("style=");

  const unrotateHtml = '<!doctype html><html><body><svg width="45" height="45"><g style="transform:rotateX(45deg) rotateX(45deg) rotateX(-45deg) rotateX(-45deg)"><rect width="25" height="25" fill="red"/></g></svg></body></html>';
  const unrotateSvg = findSvg(readHtml(unrotateHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(unrotateSvg).not.toContain('display="none"');
  expect(unrotateSvg).not.toContain("transform");
  expect(unrotateSvg).not.toContain("style=");

  // Percentage & keyword transform-origin, 1-arg implicit 50% Y, transform-box: fill-box, individual CSS transforms, and % translate resolve against the SVG reference box.
  for (const st of [
    "transform:rotate(180deg);transform-origin:50% 50%",
    "transform:rotate(180deg);transform-origin:25px",
    "transform:rotate(180deg);transform-origin:center",
    "transform:rotate(180deg);transform-origin:50%",
    "rotate:180deg;transform-origin:center",
  ]) {
    const h = `<!doctype html><html><body><svg width="50" height="50"><g style="${st}"><rect x="15" y="15" width="20" height="20" fill="red"/></g></svg></body></html>`;
    const s = findSvg(readHtml(h, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
    expect(s).toContain('transform="matrix(-1 0 0 -1 50 50)"');
    expect(s).not.toContain("style=");
  }
  const indivScaleHtml = '<!doctype html><html><body><svg width="50" height="50"><g style="scale:calc(100% * -1) 1;transform-origin:center"><rect x="10" y="10" width="20" height="20" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(indivScaleHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 50 0)"');
  const attrOriginHtml = '<!doctype html><html><body><svg width="50" height="50"><g transform-origin="50% 50%" transform="scale(-1 1)"><rect x="10" y="10" width="20" height="20" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(attrOriginHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 50 0)"');
  // Unitless SVG presentation transform-origin="25 25" resolves as user units.
  const attrUnitlessOrigin = '<!doctype html><html><body><svg width="50" height="50"><g transform-origin="25 25" transform="scale(-1 1)"><rect x="5" y="5" width="15" height="15" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(attrUnitlessOrigin, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 50 0)"');
  // Fill-box respects descendant transforms, winning CSS geometry, display:none children, <path> bounds, and CSS viewport width override.
  const fillChildMove = '<!doctype html><html><body><svg width="48" height="48" viewBox="0 0 48 48"><g style="transform-box:fill-box;transform-origin:center;scale:-1 1"><rect x="4" y="8" width="16" height="16" fill="red" style="transform:translateX(24px)"/></g></svg></body></html>';
  expect(findSvg(readHtml(fillChildMove, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 72 0)"');
  const fillChildHidden = '<!doctype html><html><body><svg width="50" height="50"><g style="transform-box:fill-box;transform-origin:center;scale:-1 1"><rect x="5" y="5" width="15" height="15" fill="red"/><rect x="60" y="5" width="15" height="15" fill="red" display="none"/></g></svg></body></html>';
  expect(findSvg(readHtml(fillChildHidden, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 25 0)"');
  const fillPathHtml = '<!doctype html><html><body><svg width="50" height="50"><path d="M5 5H20V20H5Z" fill="red" transform="scale(-1 1)" style="transform-box:fill-box;transform-origin:center"/></svg></body></html>';
  expect(findSvg(readHtml(fillPathHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 25 0)"');
  const vpOverride = '<!doctype html><html><body><svg width="100" height="100" style="width:50px;height:50px"><g style="transform-origin:center;scale:-1 1"><rect x="5" y="5" width="15" height="15" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(vpOverride, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 50 0)"');
  // Explicit CSS transform:none resets an SVG transform attribute (including alongside individual transforms and inside <clipPath>).
  const resetPlain = '<!doctype html><html><body><svg width="50" height="50"><g transform="scale(0)" style="transform:none"><rect x="5" y="5" width="15" height="15" fill="red"/></g></svg></body></html>';
  const resetPlainSvg = findSvg(readHtml(resetPlain, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(resetPlainSvg).not.toContain("scale(0)");
  expect(resetPlainSvg).not.toContain("transform");
  const resetIndiv = '<!doctype html><html><body><svg width="50" height="50"><g transform="translate(55 0)" style="transform:none;translate:2px"><rect x="5" y="5" width="15" height="15" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(resetIndiv, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(1 0 0 1 2 0)"');
  const resetClip = '<!doctype html><html><body><svg width="50" height="50"><defs><clipPath id="c"><rect x="5" y="5" width="15" height="15" transform="scale(0)" style="transform:none"/></clipPath></defs><rect width="50" height="50" fill="red" clip-path="url(#c)"/></svg></body></html>';
  expect(findSvg(readHtml(resetClip, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).not.toContain("scale(0)");
  // CSS clamp() opacity evaluates cleanly for SVG presentation attribute serialization.
  const clampOp = '<!doctype html><html><body><svg width="48" height="48"><g style="opacity:clamp(0, (100vw - 300px) / 80px, 1)"><rect x="4" y="8" width="16" height="16" fill="red"/></g></svg></body></html>';
  const clampOpSvg = findSvg(readHtml(clampOp, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(clampOpSvg).toContain('opacity="1"');
  expect(clampOpSvg).not.toContain("clamp(");
  // <use x="25">'s own fill-box excludes x/y (SVG 2 §5.6), while a parent <g>'s fill-box includes it.
  const useOwnBox = '<!doctype html><html><body><svg width="50" height="50"><defs><rect id="q" x="5" y="5" width="15" height="15" fill="red"/></defs><use href="#q" x="25" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(useOwnBox, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 25 0)"');
  const useParentBox = '<!doctype html><html><body><svg width="50" height="50"><defs><rect id="q" x="5" y="5" width="15" height="15" fill="red"/></defs><g style="transform-box:fill-box;transform-origin:center;scale:-1 1"><use href="#q" x="25"/></g></svg></body></html>';
  expect(findSvg(readHtml(useParentBox, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 75 0)"');
  // Symbol fill-box follows target width/height precedence and preserveAspectRatio alignment/slice.
  const symDefault = '<!doctype html><html><body><svg width="48" height="48" viewBox="0 0 48 48"><defs><symbol id="s" width="16" height="16" viewBox="0 0 16 16"><rect x="9" y="6" width="6" height="4" fill="red"/></symbol></defs><use href="#s" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(symDefault, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 24 0)"');
  const symMax = '<!doctype html><html><body><svg width="48" height="48" viewBox="0 0 48 48"><defs><symbol id="s" preserveAspectRatio="xMaxYMin meet" viewBox="0 0 16 16"><rect x="9" y="6" width="6" height="4" fill="red"/></symbol></defs><use href="#s" width="48" height="16" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(symMax, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 88 0)"');
  const symSlice = '<!doctype html><html><body><svg width="48" height="48" viewBox="0 0 48 48"><defs><symbol id="s" preserveAspectRatio="xMidYMid slice" viewBox="0 0 16 16"><rect x="9" y="6" width="6" height="4" fill="red"/></symbol></defs><use href="#s" width="48" height="16" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(symSlice, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 72 0)"');
  // Explicit transform:none resets and pure translations work even with unresolved transform-box:stroke-box.
  const resetStroke = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g transform="scale(0)" style="transform:none;transform-origin:center;transform-box:stroke-box"><rect x="4" y="6" width="12" height="12" fill="red"/></g></svg></body></html>';
  const resetStrokeSvg = findSvg(readHtml(resetStroke, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(resetStrokeSvg).not.toContain("scale(0)");
  expect(resetStrokeSvg).not.toContain("transform");
  const resetStrokeTr = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g transform="translate(40 0)" style="transform:none;translate:2px;transform-origin:center;transform-box:stroke-box"><rect x="4" y="6" width="12" height="12" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(resetStrokeTr, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(1 0 0 1 2 0)"');
  // Empty/suppressed descendants and trailing/leading stray M moves do not corrupt fill-box.
  const useHide = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><defs><rect id="q" x="25" y="5" width="12" height="12" display="none" fill="red"/></defs><g transform="scale(-1 1)" style="transform-box:fill-box;transform-origin:center"><rect x="4" y="6" width="12" height="12" fill="red"/><use href="#q"/></g></svg></body></html>';
  expect(findSvg(readHtml(useHide, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 20 0)"');
  const pathTailMove = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><path d="M4 6H16V18H4Z M36 6" fill="red" transform="scale(-1 1)" style="transform-box:fill-box;transform-origin:center"/></svg></body></html>';
  expect(findSvg(readHtml(pathTailMove, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 20 0)"');
  // Attribute opacity/fill-opacity/stroke-opacity math expressions normalize to numeric SVG attributes.
  const attrOpVis = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g opacity="clamp(0, (100vw - 300px) / 80px, 1)" fill-opacity="calc(1 - 0)"><rect x="4" y="6" width="12" height="12" fill="red"/></g></svg></body></html>';
  const attrOpSvg = findSvg(readHtml(attrOpVis, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(attrOpSvg).toContain('opacity="1"');
  expect(attrOpSvg).not.toContain("clamp(");
  expect(attrOpSvg).not.toContain("calc(");
  // Fallback 100cqw resolves to viewport width when no query container exists, and uses enclosing container-type width when one does.
  const cqwEq = '<!doctype html><html><body><svg width="24" height="24"><g style="transform:rotateX(calc(90deg * 100cqw / 100vw))"><rect x="4" y="6" width="12" height="12" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(cqwEq, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('display="none"');
  const cqwShrink = '<!doctype html><html><body><div style="container-type:inline-size;width:240px"><svg width="24" height="24"><g style="opacity:clamp(0, (100cqw - 256px) / 64px, 1)"><rect x="4" y="4" width="12" height="12" fill="red"/></g></svg></div></body></html>';
  expect(findSvg(readHtml(cqwShrink, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('opacity="0"');
  const cqwGrow = '<!doctype html><html><body><div style="container-type:inline-size;width:320px"><svg width="24" height="24"><g style="opacity:clamp(0, (100cqw - 256px) / 64px, 1)"><rect x="4" y="4" width="12" height="12" fill="red"/></g></svg></div></body></html>';
  expect(findSvg(readHtml(cqwGrow, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('opacity="1"');
  // Round 20 parity: max-width/pct/clamp container sizes, positioned <svg>/<symbol> fill-box pivots,
  // collapsed & move-only sibling pivots, root opacity math without double-apply, and unit/% stroke normalization.
  const cqwMax = '<!doctype html><html><body><div style="container-type:inline-size;width:320px;max-width:240px"><svg width="24" height="24"><g style="opacity:clamp(0, (100cqw - 256px) / 40px, 1)"><rect x="4" y="4" width="12" height="12" fill="red"/></g></svg></div></body></html>';
  expect(findSvg(readHtml(cqwMax, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('opacity="0"');
  const svgPlusRev = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><defs><svg id="i" x="12" width="16" height="20" viewBox="0 0 16 20"><rect x="3" y="5" width="10" height="12" fill="red"/></svg></defs><use href="#i" x="0" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(svgPlusRev, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 40 0)"');
  const symRightMirror = '<!doctype html><html><body><svg width="48" height="48" viewBox="0 0 48 48"><defs><symbol id="i" x="24" width="16" height="16" viewBox="0 0 16 16"><rect x="4" y="4" width="8" height="8" fill="red"/></symbol></defs><use href="#i" x="0" style="transform-box:fill-box;transform-origin:center;scale:-1 1"/></svg></body></html>';
  expect(findSvg(readHtml(symRightMirror, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 64 0)"');
  const hideCollapsed = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g transform="scale(-1 1)" style="transform-box:fill-box;transform-origin:center"><rect x="4" y="6" width="12" height="12" fill="red"/><rect x="25" y="5" width="12" height="12" fill="red" transform="scale(0)"/></g></svg></body></html>';
  expect(findSvg(readHtml(hideCollapsed, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 16 0)"');
  const pathRevMove = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g style="transform-box:fill-box;transform-origin:center;scale:-1 1"><path d="M3 5H13V17H3Z" fill="red"/><path d="M44 6"/></g></svg></body></html>';
  expect(findSvg(readHtml(pathRevMove, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 1 47 0)"');
  const rootOpHalf = '<!doctype html><html><body><svg width="24" height="24" fill-opacity="calc(50% + 0%)"><rect x="3" y="5" width="10" height="12" fill="red"/></svg></body></html>';
  const rootOpHalfSvg = findSvg(readHtml(rootOpHalf, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg;
  expect(rootOpHalfSvg).toContain('fill-opacity="0.5"');
  expect(rootOpHalfSvg).not.toContain("calc(");
  const strokePerc = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><g fill="none" stroke="red" stroke-width="50%"><path d="M29 3V18"/></g></svg></body></html>';
  expect(findSvg(readHtml(strokePerc, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('stroke-width="12"');
  const unitRem = '<!doctype html><html><body><svg width="24" height="24" viewBox="0 0 24 24"><defs><rect id="q" x="-16" width="12" y="4" height="10" fill="red"/></defs><use x="1rem" href="#q"/></svg></body></html>';
  expect(findSvg(readHtml(unitRem, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('x="16"');
  const fillBoxHtml = '<!doctype html><html><body><svg width="50" height="50"><g style="transform:rotate(180deg);transform-origin:10px 10px;transform-box:fill-box"><rect x="25" y="25" width="20" height="20" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(fillBoxHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(-1 0 0 -1 70 70)"');
  const movePctHtml = '<!doctype html><html><body><svg width="50" height="50"><g style="transform:translate(50%, 50%)"><rect x="-25" y="0" width="20" height="20" fill="red"/></g></svg></body></html>';
  expect(findSvg(readHtml(movePctHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).toContain('transform="matrix(1 0 0 1 25 25)"');

  // Inline style="visibility:hidden" on root <svg> with a visible child strips visibility from inline style too.
  const visInlineHtml = '<!doctype html><html><body><svg width="45" height="45" style="visibility:hidden"><rect width="25" height="25" fill="red"/><g visibility="visible"><rect x="30" y="10" width="8" height="11" fill="blue"/></g></svg></body></html>';
  expect(findSvg(readHtml(visInlineHtml, { viewport: { width: 390, height: 844 }, ranges: false, states: false, scheme: "light" }).page.root).svg).not.toMatch(/<svg[^>]*visibility\s*:\s*hidden/i);
});
