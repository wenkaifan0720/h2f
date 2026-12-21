import { expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readHtml, readPage } from "../src/build.ts";
import { mediaMatches, widthBounds } from "../src/media.ts";

function findById(node: any, id: string): any {
  if (!node || typeof node !== "object") return null;
  if (node.attrs?.id === id) return node;
  for (const k of node.children ?? []) {
    const hit = findById(k, id);
    if (hit) return hit;
  }
  return null;
}

test("Wave 2: @media resolution units normalize dpi/dpcm/dppx and orientation/aspect-ratio emit width bounds", () => {
  expect(mediaMatches("(min-resolution: 96dpi)", { width: 390, height: 844 })).toBe(true);
  expect(mediaMatches("(max-resolution: 96dpi)", { width: 390, height: 844 })).toBe(true);
  expect(mediaMatches("(min-resolution: 192dpi)", { width: 390, height: 844 })).toBe(false);
  expect(mediaMatches("(min-resolution: 1dppx)", { width: 390, height: 844 })).toBe(true);
  expect(mediaMatches("(min-resolution: 2x)", { width: 390, height: 844 })).toBe(false);
  expect(mediaMatches("(min-resolution: 37dpcm)", { width: 390, height: 844 })).toBe(true);

  const bOrient = widthBounds(["(orientation: landscape)"], 844);
  expect(bOrient).toContain(845);
  const bAr = widthBounds(["(min-aspect-ratio: 1/1)"], 844);
  expect(bAr).toContain(844);

  const { page } = readHtml(
    `<!doctype html><style>
      #t { color: black; }
      @media (orientation: landscape) { #t { color: green; } }
    </style><div id="t">X</div>`,
    { viewport: { width: 390, height: 844 }, widths: [390, 980], states: false },
  );
  const t = findById(page.root, "t");
  expect(t.ranges?.some((r: any) => r.min >= 845 && r.text?.color === "rgb(0, 128, 0)")).toBe(true);
});

test("Wave 2: @container discovers narrow intervals and multiple sequential transitions", () => {
  const { page: narrow } = readHtml(
    `<!doctype html><style>
      body { margin: 0; container-type: inline-size; }
      #t { color: black; }
      @container (min-width: 401px) and (max-width: 420px) { #t { color: green; } }
    </style><div id="t">X</div>`,
    { viewport: { width: 390, height: 844 }, widths: [390, 410, 450, 980], states: false },
  );
  const t1 = findById(narrow.root, "t");
  const greenRange = (t1.ranges ?? []).find((r: any) => r.min === 401 && r.max === 420);
  expect(greenRange?.text?.color).toBe("rgb(0, 128, 0)");

  const { page: multi } = readHtml(
    `<!doctype html><style>
      body { margin: 0; container-type: inline-size; }
      #t { color: black; }
      @container (min-width: 401px) { #t { color: red; } }
      @container (min-width: 420px) { #t { color: green; } }
    </style><div id="t">X</div>`,
    { viewport: { width: 390, height: 844 }, widths: [390, 410, 450, 980], states: false },
  );
  const t2 = findById(multi.root, "t");
  expect((t2.ranges ?? []).some((r: any) => r.min === 401 && r.max === 419 && r.text?.color === "rgb(255, 0, 0)")).toBe(true);
  expect((t2.ranges ?? []).some((r: any) => r.min === 420 && r.text?.color === "rgb(0, 128, 0)")).toBe(true);
});

test("Wave 2: SVG <use> targets in <defs> preserve inherited paint and currentColor while keeping explicit black", () => {
  const { page } = readHtml(
    `<!doctype html><svg id="s" width="100" height="100" viewBox="0 0 100 100">
      <defs>
        <g id="what"><rect id="r1" width="50" height="100"/><rect id="r2" x="50" width="50" height="100" fill="black"/></g>
        <rect id="cur" width="100" height="100" fill="currentColor"/>
      </defs>
      <use href="#what" fill="red"/>
      <use href="#cur" color="blue"/>
    </svg>`,
    { viewport: { width: 390, height: 844 }, ranges: false, states: false },
  );
  const svgNode = findById(page.root, "s");
  const markup: string = svgNode.svg;
  // Unspecified rect inside <defs> must NOT freeze black fill.
  expect(markup).toMatch(/<rect[^>]*id="r1"[^>]*>/);
  const r1Tag = markup.match(/<rect[^>]*id="r1"[^>]*>/)![0];
  expect(r1Tag).not.toContain('fill="rgb(0, 0, 0)"');
  // Explicit black rect keeps its authored fill.
  const r2Tag = markup.match(/<rect[^>]*id="r2"[^>]*>/)![0];
  expect(r2Tag).toContain('fill="rgb(0, 0, 0)"');
  // currentColor inside <defs> stays currentColor for <use color="blue"/>.
  const curTag = markup.match(/<rect[^>]*id="cur"[^>]*>/)![0];
  expect(curTag).toContain('fill="currentColor"');
});

test("Wave 2: SVG stylesheet clip-path: url(#cut) is serialized onto SVG elements", () => {
  const { page } = readHtml(
    `<!doctype html><style>.cut { clip-path: url(#cut); }</style>
    <svg id="s" width="100" height="100" viewBox="0 0 100 100">
      <defs><clipPath id="cut"><rect width="50" height="100"/></clipPath></defs>
      <g class="cut"><rect width="100" height="100" fill="red"/></g>
    </svg>`,
    { viewport: { width: 390, height: 844 }, ranges: false, states: false },
  );
  const svgNode = findById(page.root, "s");
  expect(svgNode.svg).toContain('clip-path="url(#cut)"');
});

test("Wave 2: rejected local image paths are stripped from IR attrs.src", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-w2-img-"));
  try {
    const html = join(dir, "index.html");
    writeFileSync(html, `<!doctype html><body><img id="bad" src="../../etc/passwd" width="40" height="40"></body>`);
    const { page, messages } = readPage(html, { viewport: { width: 390, height: 844 }, ranges: false, states: false });
    const img = findById(page.root, "bad");
    expect(img.attrs.src).toBeUndefined();
    expect(messages.list.some((m: any) => JSON.stringify(m).includes("not read as a picture"))).toBe(true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
