// The dark scheme (step 3), as the resolver's condition scheme:dark writes it (FORMAT states, scheme:dark).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string, opts: { widths?: number[]; scheme?: "light" } = {}) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-scheme-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, ...opts }) as any).page;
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
const dark = (n: any) => n.states?.["scheme:dark"];

test("a prefers-color-scheme: dark rule: the entry is what differs (style with unset, text without), listed in stateIndex", () => {
  const page = read(`<!doctype html><style>
    .a { color: rgb(1, 2, 3); }
    @media (prefers-color-scheme: light) { .a { box-shadow: 0 0 1px red; } }
    @media (prefers-color-scheme: dark) { .a { color: rgb(4, 5, 6); } .b { background-color: rgb(7, 8, 9); } }
  </style><p class=a layer-name=a>a</p><div class=b layer-name=b></div><div layer-name=c></div>`);
  const n = byName(page.root);
  expect(dark(n.a)).toEqual({ style: { color: "rgb(4, 5, 6)", "box-shadow": "unset" }, text: { color: "rgb(4, 5, 6)" } });
  expect(dark(n.b)).toEqual({ style: { "background-color": "rgb(7, 8, 9)" } });
  expect(dark(n.c)).toBeUndefined();
  expect(page.stateIndex["scheme:dark"]).toEqual([n.a.id, n.b.id]);
  // stateIndex stands before keyframes and root, as the resolver writes the page
  const keys = Object.keys(page);
  expect(keys.indexOf("stateIndex")).toBeLessThan(keys.indexOf("root"));
});

test("no dark rule and no color-scheme listing dark: no scheme:dark entries; --no-scheme leaves them out; a range-only dark rule", () => {
  const plain = read(`<!doctype html><style>.a { color: light-dark(red, blue); }</style><p class=a layer-name=a>a</p>`);
  expect(plain.stateIndex?.["scheme:dark"]).toBeUndefined();
  expect(dark(byName(plain.root).a)).toBeUndefined();
  const off = read(`<!doctype html><style>@media (prefers-color-scheme: dark) { .a { color: blue; } }</style><p class=a layer-name=a>a</p>`, { scheme: "light" });
  expect(off.stateIndex?.["scheme:dark"]).toBeUndefined();
  expect(dark(byName(off.root).a)).toBeUndefined();
  // a dark rule only a wider range matches: no base entry; the range (read at its lower bound, 5000) has the scheme's
  const narrow = read(`<!doctype html><style>@media (prefers-color-scheme: dark) and (min-width: 5000px) { .a { color: blue; } }</style><p class=a layer-name=a>a</p>`);
  const na = byName(narrow.root).a;
  expect(dark(na)).toBeUndefined();
  expect(na.ranges).toEqual([{ min: 5000, max: null, style: {}, states: { "scheme:dark": { style: { color: "blue" }, text: { color: "rgb(0, 0, 255)" } } } }]);
  expect(narrow.stateIndex["scheme:dark"]).toEqual([na.id]);
});

test("color-scheme: light dark: light-dark(), the root's CanvasText, links and form controls take Chrome's dark values", () => {
  const n = byName(read(`<!doctype html><style>:root { color-scheme: light dark; } .ld { background-color: light-dark(rgb(1, 2, 3), rgb(4, 5, 6)); }</style>
    <body layer-name=body><div class=ld layer-name=ld></div><p layer-name=p>t <a href="#x" layer-name=a>l</a></p>
    <input layer-name=input><button layer-name=button>b</button><input type=checkbox layer-name=check><select layer-name=select><option>o</option></select></body>`).root);
  expect(dark(n.ld)).toEqual({ style: { "background-color": "rgb(4, 5, 6)" } });
  expect(dark(n.p)).toEqual({ text: { color: "rgb(255, 255, 255)" } });
  expect(dark(n.a).style).toEqual({ color: "rgb(158, 158, 255)", "text-decoration-color": "rgb(158, 158, 255)" });
  expect(dark(n.input).style).toEqual({ color: "rgb(255, 255, 255)", "background-color": "rgb(59, 59, 59)", ...sides("rgb(133, 133, 133)") });
  expect(n.button.style["border-top-color"]).toBe("rgb(0, 0, 0)");
  expect(dark(n.button).style).toEqual({ color: "rgb(255, 255, 255)", "background-color": "rgb(107, 107, 107)", ...sides("rgb(255, 255, 255)") });
  expect(dark(n.check).style).toEqual({ color: "rgb(255, 255, 255)", ...sides("rgb(255, 255, 255)") });
  // select's border is -internal-auto-base(light-dark(#767676, #858585), currentColor) inside the border shorthand
  expect(n.select.style["border-top-color"]).toBe("rgb(118, 118, 118)");
  expect(n.select.style["border-top-style"]).toBe("solid");
  expect(dark(n.select).style["border-top-color"]).toBe("rgb(133, 133, 133)");
});
const sides = (v: string) => ({ "border-top-color": v, "border-right-color": v, "border-bottom-color": v, "border-left-color": v });

test("an svg drawn in currentColor: its scheme:dark entry carries text; a plain range entry does not", () => {
  const n = byName(read(`<!doctype html><style>
    .s { color: rgb(1, 1, 1); } @media (min-width: 1024px) { .s { color: rgb(3, 3, 3); } }
    @media (prefers-color-scheme: dark) { .s { color: rgb(2, 2, 2); } }
  </style><svg class=s layer-name=s width=10 height=10><rect width=10 height=10 fill=currentColor /></svg>`).root);
  expect(dark(n.s)).toEqual({ style: { color: "rgb(2, 2, 2)" }, text: { color: "rgb(2, 2, 2)" } });
  // at 1440 under dark Chrome gives 2, as the composition does: the range has no scheme entry
  expect(n.s.ranges).toEqual([{ min: 1024, max: null, style: { color: "rgb(3, 3, 3)" } }]);
});

test("range × scheme: in another range the entry is what differs from the composition (base, range, scheme)", () => {
  const n = byName(read(`<!doctype html><style>
    .a { color: rgb(1, 1, 1); border-top: 1px solid rgb(9, 9, 9); }
    @media (min-width: 1024px) { .a { color: rgb(2, 2, 2); } }
    @media (prefers-color-scheme: dark) { .a { color: rgb(3, 3, 3); } }
    @media (prefers-color-scheme: dark) and (min-width: 1024px) { .a { border-top-color: rgb(4, 4, 4); } }
  </style><p class=a layer-name=a>a</p>`).root);
  expect(dark(n.a)).toEqual({ style: { color: "rgb(3, 3, 3)" }, text: { color: "rgb(3, 3, 3)" } });
  // at 1440 Chrome gives color 3 (the dark rule comes later) and border 4: the composition already has color 3
  expect(n.a.ranges).toEqual([{ min: 1024, max: null, style: { color: "rgb(2, 2, 2)" }, text: { color: "rgb(2, 2, 2)" },
    states: { "scheme:dark": { style: { "border-top-color": "rgb(4, 4, 4)" } } } }]);
});
