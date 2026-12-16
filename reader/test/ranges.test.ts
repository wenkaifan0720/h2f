// Media ranges (M2) and @property, as the resolver writes them (FORMAT ranges, v1.3).
import { test, expect } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { widthBounds, widthRanges } from "../src/media.ts";

const read = (html: string, widths?: number[], fontsDir?: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-ranges-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, widths, fontsDir }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const byName = (root: any) => {
  const out: Record<string, any> = {};
  const walk = (n: any) => { if (n.name) out[n.name] = n; for (const c of n.children ?? []) if (c.id) walk(c); };
  walk(root);
  return out;
};

test("width bounds as the resolver's breakpoints() reads them: integer boundaries, em as 16px", () => {
  expect(widthBounds(["(min-width: 768px)", "screen and (max-width: 1023.98px)", "(width >= 64em)", "(400px < width <= 600px)", "(prefers-color-scheme: dark)"])).toEqual([401, 601, 768, 1024]);
});

test("each range is resolved at the first oracle width inside it, else at its lower bound (upper for the first)", () => {
  const r = widthRanges(["(min-width: 768px)", "(min-width: 1200px)", "(max-width: 359px)"], 390, [390, 768, 1440]);
  expect(r.map((x) => [x.min, x.max, x.at, x.base])).toEqual([[0, 359, 359, false], [360, 767, 390, true], [768, 1199, 768, false], [1200, null, 1440, false]]);
});

test("a range entry holds what differs there; a longhand that stops winning is unset; text differences ride along", () => {
  const n = byName(read(`<!doctype html><style>
    .a { color: blue; }
    @media (min-width: 1024px) { .a { color: red; display: none; } }
    @media (max-width: 1023px) { .b { width: 10px; } }
    @media (min-width: 1024px) { .c::after { content: "x"; } }
  </style><p class=a layer-name=a>a</p><div class=b layer-name=b></div><p class=c layer-name=c>c</p>`).root);
  // The media rule also replaces the UA's display declaration with an authored one.
  expect(n.a.uaProperties).toContain("display");
  expect(n.a.ranges).toEqual([{ min: 1024, max: null, style: { color: "red", display: "none" },
    text: { color: "rgb(255, 0, 0)" }, uaProperties: n.a.uaProperties.filter((p: string) => p !== "display") }]);
  expect(n.b.ranges).toEqual([{ min: 1024, max: null, style: { width: "unset" } }]);
  // a pseudo only a range brings: base content none, the range entry sets the rest
  expect(n.c.pseudo.after.style).toEqual({ content: "none" });
  expect(n.c.pseudo.after.ranges[0].style.content).toBe('"x"');
});

test("@property: a registered property that does not inherit takes its initial value (none: var() falls back)", () => {
  const n = byName(read(`<!doctype html><style>
    @property --n { syntax: '*'; inherits: false; }
    @property --i { syntax: '<length>'; inherits: true; initial-value: 3px; }
    .k { width: var(--n, 7px); height: var(--i); }
  </style><div style="--n: 5px"><div class=k layer-name=k></div></div><div class=k layer-name=r></div>`).root);
  expect([n.k.style.width, n.k.style.height]).toEqual(["7px", "3px"]);
  expect([n.r.style.width, n.r.style.height]).toEqual(["7px", "3px"]);
});

test("a system face past the first of a collection takes its extracted file from the fonts directory", () => {
  const html = `<!doctype html><style>body{margin:0;font-family:Helvetica}</style><p>Plain</p><h1>Bold</h1>`;
  const fonts = mkdtempSync(join(tmpdir(), "h2f-fonts-"));
  try {
    expect(read(html).fonts.map((f: any) => f.family + " " + f.weight)).toEqual(["Helvetica 400"]);
    mkdirSync(join(fonts, "sys"));
    writeFileSync(join(fonts, "sys", "Helvetica-Bold.ttf"), "");
    const fs = read(html, undefined, fonts).fonts;
    expect(fs.map((f: any) => f.family + " " + f.weight)).toEqual(["Helvetica 400", "Helvetica 700"]);
    expect(fs[1].file).toBe(join(fonts, "sys", "Helvetica-Bold.ttf"));
  } finally {
    rmSync(fonts, { recursive: true, force: true });
  }
});
