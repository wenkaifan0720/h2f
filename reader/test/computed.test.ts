import { test, expect } from "bun:test";
import { probeUnit } from "../src/computed.ts";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

// Expected values: Chrome 156 (getComputedStyle) on the same markup.

const read = (html: string, files: Record<string, Buffer> = {}) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-computed-"));
  try {
    for (const [n, b] of Object.entries(files)) writeFileSync(join(dir, n), b);
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 } }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const byName = (root: any) => {
  const out: Record<string, any> = {};
  const walk = (n: any) => { if (n.name) out[n.name] = n; for (const c of n.children ?? []) if (c.tag) walk(c); };
  walk(root);
  return out;
};

test("font-family: monospace alone rescales a size that is not absolute (medium 13px)", () => {
  const n = byName(read(`<!doctype html><body>
    <div layer-name=a style="font-family:monospace">x</div>
    <div layer-name=b style="font-family:monospace, serif">x</div>
    <div layer-name=c style="font-family:'Courier New', monospace">x</div>
    <div style="font-family:monospace"><span layer-name=d style="font-size:2em">x</span><span layer-name=e style="font-family:serif">x</span></div>
    <div layer-name=f style="font-family:monospace;font-size:larger">x</div>
    <div layer-name=g style="font-family:monospace;font-size:16px">x</div>
    <div layer-name=h style="font-family:monospace;font-size:x-large">x</div>
    <div layer-name=i style="font-family:monospace;font-size:1rem">x</div>
    <div style="font-size:20px"><span layer-name=j style="font-family:monospace">x</span></div>
    <div style="font-size:2em"><span layer-name=k style="font-family:monospace">x</span></div>
  </body>`).root);
  const size = (k: string) => n[k].text["font-size"];
  expect([..."abcdefghijk"].map(size)).toEqual(["13px", "16px", "16px", "26px", "16px", "15.6px", "16px", "20px", "16px", "20px", "26px"]);
});

test("font-feature-settings: one entry per tag, sorted, 1 left out", () => {
  const n = byName(read(`<!doctype html><div layer-name=a style="font-feature-settings:'tnum' 0, 'tnum' 1, 'liga' on, 'kern' off">x</div>
    <div layer-name=b style="font-feature-settings:'tnum' 1, 'lnum' 1">x</div>`).root);
  expect(n.a.text["font-feature-settings"]).toBe('"kern" 0, "liga", "tnum"');
  expect(n.b.text["font-feature-settings"]).toBe('"lnum", "tnum"');
});

test("a gradient stop with two positions is two stops", () => {
  const n = byName(read(`<!doctype html><div layer-name=a style="background-image:linear-gradient(rgba(29,25,21,.075) 0 1px, transparent 1px)"></div>`).root);
  expect(n.a.style["background-image"]).toBe("linear-gradient(rgba(29, 25, 21, 0.075) 0px, rgba(29, 25, 21, 0.075) 1px, transparent 1px)");
});

/** A font with one glyph, "0", 600 units wide in a 1000-unit em, x-height 500. */
function tinyFont(): Buffer {
  const head = Buffer.alloc(54); head.writeUInt32BE(0x00010000, 0); head.writeUInt16BE(1000, 18);
  const hhea = Buffer.alloc(36); hhea.writeUInt32BE(0x00010000, 0); hhea.writeUInt16BE(2, 34);
  const hmtx = Buffer.alloc(8); hmtx.writeUInt16BE(500, 0); hmtx.writeUInt16BE(600, 4);
  const os2 = Buffer.alloc(96); os2.writeUInt16BE(2, 0); os2.writeInt16BE(500, 86);
  const sub = Buffer.alloc(32);
  sub.writeUInt16BE(4, 0); sub.writeUInt16BE(32, 2); sub.writeUInt16BE(4, 6);
  sub.writeUInt16BE(0x30, 14); sub.writeUInt16BE(0xffff, 16); // endCode
  sub.writeUInt16BE(0x30, 20); sub.writeUInt16BE(0xffff, 22); // startCode
  sub.writeInt16BE(1 - 0x30, 24); sub.writeInt16BE(1, 26); // idDelta
  const cmap = Buffer.concat([Buffer.from([0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12]), sub]);
  const tables: [string, Buffer][] = [["OS/2", os2], ["cmap", cmap], ["head", head], ["hhea", hhea], ["hmtx", hmtx]];
  const dir = Buffer.alloc(12 + tables.length * 16);
  dir.writeUInt32BE(0x00010000, 0); dir.writeUInt16BE(tables.length, 4);
  let off = dir.length;
  tables.forEach(([tag, b], i) => { dir.write(tag, 12 + i * 16, "latin1"); dir.writeUInt32BE(off, 12 + i * 16 + 8); dir.writeUInt32BE(b.length, 12 + i * 16 + 12); off += b.length; });
  return Buffer.concat([dir, ...tables.map(([, b]) => b)]);
}

test("ch and ex come from the primary face: the advance of 0 and the x-height", () => {
  const n = byName(read(`<!doctype html><style>@font-face{font-family:T;src:url(t.ttf)}</style>
    <div layer-name=a style="font-family:T, monospace;font-size:10px;padding-left:1ch;margin-left:2ex;column-gap:3ch">0</div>`, { "t.ttf": tinyFont() }).root);
  expect(n.a.style["padding-left"]).toBe("6px");
  expect(n.a.style["margin-left"]).toBe("10px");
});

test("a shorthand's implicit currentcolor stays when the colour differs from the parent's (getComputedStyle compared)", () => {
  const n = byName(read(`<!doctype html><div style="color:red"><div layer-name=a style="color:blue;text-decoration:underline 1px">x</div><div layer-name=b style="text-decoration:underline 1px">x</div></div>`).root);
  expect(n.a.style["text-decoration-color"]).toBe("rgb(0, 0, 255)");
  expect(n.b.style["text-decoration-color"]).toBeUndefined();
});

test("a block whose lines hold only an inline-level box loads its own primary font (the strut); an svg's inside does not", () => {
  const font = tinyFont();
  const page = read(`<!doctype html><style>@font-face{font-family:S;src:url(s.ttf)}@font-face{font-family:T;src:url(t.ttf)}@font-face{font-family:U;src:url(u.ttf)}</style>
    <div style="font-family:S"><span style="display:inline-block;font-family:T">0</span></div>
    <div style="font-family:U"><svg width=4 height=4><circle r=2 /></svg></div>`, { "s.ttf": font, "t.ttf": font, "u.ttf": font });
  expect(page.fonts.map((f: any) => f.family).sort()).toEqual(["S", "T"]);
});

test("font-variation-settings: one entry per axis, sorted by tag, every value written", () => {
  const n = byName(read(`<!doctype html><div layer-name=a style="font-variation-settings:'FILL' 0, 'wght' 400, 'GRAD' 0, 'opsz' 24">x</div><div layer-name=b style="font-variation-settings:'wght' 400, 'wght' 500, 'slnt' -10">x</div>`).root);
  expect(n.a.text["font-variation-settings"]).toBe('"FILL" 0, "GRAD" 0, "opsz" 24, "wght" 400');
  expect(n.b.text["font-variation-settings"]).toBe('"slnt" -10, "wght" 500');
});

test("viewport units in font-size: vw against the page's viewport (390 wide)", () => {
  const n = byName(read(`<!doctype html><h1 layer-name=h style="font-size:clamp(44px, 20.8px + 6vw, 100px)">x</h1>`).root);
  expect(n.h.text["font-size"]).toBe("44.2px");
});

// Chrome 156: a table's border colour is currentcolor (TableDefaultBorderColorCurrentColor), area is display: none
test("blink-feature() switches in the UA sheet: table border currentcolor, area hidden", () => {
  const n = byName(read(`<!doctype html><body style="color:rgb(1, 2, 3)"><table><tbody layer-name=tb><tr><td>x</td></tr></tbody></table><map><area layer-name=a href="#"></map></body>`).root);
  expect(n.tb.style["border-top-color"]).toBe("rgb(1, 2, 3)");
  expect(n.a.style.display).toBe("none");
});

// Chrome 156: getComputedStyle sizes background (mask) lists to background-image's (mask-image's) layers
test("background lists as many as background-image's layers: a var() shorthand's repeat beside two images", () => {
  const n = byName(read(`<!doctype html><style>:root{--p:#f0f}.pn{background:var(--p)}.dots{background-image:linear-gradient(red,red),linear-gradient(red,red)}.cap{background:var(--p)}</style><section layer-name=s class="pn dots"><div layer-name=c class=cap>x</div></section>`).root);
  expect(n.s.style["background-repeat"]).toBe("repeat, repeat");
  expect(n.s.style["background-attachment"]).toBe("scroll, scroll");
  expect(n.c.style["background-repeat"]).toBe("repeat");
});

// Chrome 156 CDP: in a display: none tree the browser's own ::before / ::after rules are not listed, nothing is laid out
test("pseudo-elements in a display: none tree: author rules only, strings only, no marker; hidden is a hint", () => {
  const n = byName(read(`<!doctype html><style>.q2::before{color:blue}.f{display:flex}</style><div style="display:none"><q layer-name=a class=q2>a</q><ul><li layer-name=l>l</li></ul></div><div hidden><q layer-name=b>b</q></div><q layer-name=c>c</q><span layer-name=f hidden class=f>f</span><div layer-name=u hidden="until-found">u</div>`).root);
  expect(n.a.pseudo.before.style).toEqual({ color: "blue" });
  expect(n.a.pseudo.before.children).toEqual([]);
  expect(n.a.pseudo.after.style).toEqual({});
  expect(n.l.pseudo?.marker).toBeUndefined();
  expect(n.b.pseudo.before.style).toEqual({});
  expect(n.c.pseudo.before.style.content).toBe("open-quote");
  expect(n.c.pseudo.before.children).toEqual([{ text: String.fromCodePoint(0x201c) }]);
  expect(n.f.style.display).toBe("flex");
  expect(n.u.style["content-visibility"]).toBe("hidden");
});

// the resolver measures a font-relative unit as a probe 100 units wide (general-raw retro: 1ch of IBM Plex Mono at 14px)
test("probeUnit: 1ch laid out is 8.39984 (1/64 px), in a display: none tree 8.4", () => {
  expect(probeUnit(0.6 * 14)).toBeCloseTo(8.39984, 8);
  expect(probeUnit(0.6 * 14, false)).toBe(8.4);
  expect(probeUnit(20)).toBe(20);
});

test("BlinkMacSystemFont: style keeps it as written, the computed text names it system-ui", () => {
  const n = byName(read(`<!doctype html><p layer-name=p style="font-family:Inter, -apple-system, BlinkMacSystemFont, sans-serif">x</p>`).root);
  expect(n.p.style["font-family"]).toBe("Inter, -apple-system, BlinkMacSystemFont, sans-serif");
  expect(n.p.text["font-family"]).toBe('Inter, -apple-system, "system-ui", sans-serif');
});

// expected: Chrome 156, Figtree 400 at 15px: a 100ch probe is 961.5px (float32 9.615 * 100 rounds to 961.5)
test("probeUnit multiplies in float32, as Blink does", () => {
  expect(probeUnit(0.641 * 15)).toBe(9.615);
});

// expected: the resolver (Chrome 156) on the same markup
test("::placeholder: Chrome's UA placeholder rules, and the UA div rules (its placeholder is a <div>)", () => {
  const n = byName(read(`<!doctype html><style>.o::placeholder{display:inline;direction:rtl}</style><input layer-name=a placeholder=x><input class=o layer-name=b placeholder=y>`).root);
  const a = n.a.pseudo.placeholder.style, b = n.b.pseudo.placeholder.style;
  expect([a.display, a["unicode-bidi"], a.color, a["white-space-collapse"], a["text-wrap-mode"], a["line-height"], a["overflow-x"], a["-webkit-user-modify"]])
    .toEqual(["block", "isolate", "rgb(117, 117, 117)", "preserve", "nowrap", "normal", "hidden", "read-only"]);
  expect([b.display, b.direction]).toEqual(["inline", "ltr"]); // direction: inherit !important in the UA sheet wins
});

test("form controls: font: -webkit-small-control is Arial", () => {
  const n = byName(read(`<!doctype html><input layer-name=i>`).root);
  expect(n.i.text["font-family"]).toBe("Arial");
});

test("parts: the longhands an author rule declares; Chrome's value width wins; the meter's region", () => {
  const n = byName(read(`<!doctype html><style>
    .s::-webkit-search-cancel-button{display:none}
    .s2::-webkit-search-cancel-button{-webkit-appearance:none;width:1em;user-select:text}
    .p::-webkit-progress-value{background:green;width:10px}
    .m::-webkit-meter-even-less-good-value{background-color:red}
  </style><input class=s type=search layer-name=s><input class=s2 type=search layer-name=s2><input type=search layer-name=s3>
  <progress class=p value=30 max=90 layer-name=p></progress><progress class=p layer-name=p2></progress>
  <meter class=m value=0.9 low=0.3 high=0.6 optimum=0.1 layer-name=m></meter>`).root);
  expect(n.s.parts).toEqual({ "search-cancel-button": { style: { display: "none" } } });
  expect(n.s2.parts).toEqual({ "search-cancel-button": { style: { appearance: "none", "user-select": "none", width: "13.3333px" } } });
  expect(n.s3.parts).toBeUndefined();
  expect(n.p.parts["progress-value"].style.width).toBe("33.3333%");
  expect(n.p2.parts["progress-value"].style.width).toBe("10px");
  expect(n.m.parts["meter-even-less-good"].style["background-color"]).toBe("red");
});

test("integer properties fold static numeric calc()/min()/max()/clamp() (Tailwind v4 -z-10, order)", () => {
  const n = byName(read(`<!doctype html><body>
    <div layer-name=a style="position:absolute;z-index:calc(-10)">a</div>
    <div layer-name=b style="position:absolute;z-index:calc(10 * -1)">b</div>
    <div layer-name=c style="position:absolute;z-index:calc(2 + 3 * 4)">c</div>
    <div layer-name=d style="position:absolute;z-index:clamp(-5, 2 * 3, 10)">d</div>
    <div layer-name=e style="position:absolute;z-index:min(5, -2)">e</div>
    <div layer-name=f style="position:absolute;z-index:max(-10, -3)">f</div>
    <div layer-name=g style="order:calc(-1 * 2)">g</div>
    <div layer-name=h style="order:calc(3 / 2)">h</div>
    <div layer-name=z style="position:absolute;z-index:calc(-0)">z</div>
  </body>`).root);
  expect(n.a.style["z-index"]).toBe("-10");
  expect(n.b.style["z-index"]).toBe("-10");
  expect(n.c.style["z-index"]).toBe("14");
  expect(n.d.style["z-index"]).toBe("6");
  expect(n.e.style["z-index"]).toBe("-2");
  expect(n.f.style["z-index"]).toBe("-3");
  expect(n.g.style["order"]).toBe("-2");
  expect(n.h.style["order"]).toBe("2");
  expect(n.z.style["z-index"]).toBe("0");
});
