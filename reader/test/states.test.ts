// The states (step 4), as the resolver's resolveStates writes them (FORMAT states, stateIndex, openers and closers).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { compileList } from "../src/selectors.ts";
import { documentElement, elementChildren, parseHtml } from "../src/parse.ts";

const read = (html: string, opts: { widths?: number[]; states?: boolean; scheme?: "light" } = {}) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-states-"));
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

test("a hover rule: the owner's entry, a part's subject keeps its style, a child it only reaches by inheritance keeps its text", () => {
  const page = read(`<!doctype html><style>
    .card { color: rgb(0, 0, 0); }
    .card:hover { background-color: rgb(1, 2, 3); color: rgb(7, 8, 9); }
    .card:hover .t { font-weight: 700; }
  </style><div class=card layer-name=card><p class=t layer-name=t>title</p><p layer-name=u>body</p></div><p layer-name=v>other</p>`);
  const n = byName(page.root);
  const key = n.card.id + ":hover";
  expect(n.card.states[key].style).toEqual({ "background-color": "rgb(1, 2, 3)", color: "rgb(7, 8, 9)" });
  // an inherited color is not in an element's style (what its rules declare), only in its text
  expect(n.t.states[key]).toEqual({ style: { "font-weight": "700" }, text: { "font-weight": "700", color: "rgb(7, 8, 9)" } });
  // .u is not a part's subject: its computed style is not taken, only the text it inherits
  expect(n.u.states[key]).toEqual({ text: { color: "rgb(7, 8, 9)" } });
  expect(n.v.states[key]).toBeUndefined();
  expect(page.stateIndex[key]).toEqual([n.card.id, n.t.id, n.u.id]);
});

test("the UA focus ring: rgb(0, 95, 204), and under dark rgb(153, 200, 255); an author outline: 0 that beats it leaves no entry", () => {
  const page = read(`<!doctype html><style>
    .f { outline: 0; }
    @media (prefers-color-scheme: dark) { body { color: rgb(200, 200, 200); } }
    .d { color-scheme: dark; }
  </style><button layer-name=b>go</button><input class=f layer-name=f><button class=d layer-name=d>dark</button>`);
  const n = byName(page.root);
  expect(n.b.states[n.b.id + ":focus-visible"].style).toEqual({ "outline-color": "rgb(0, 95, 204)", "outline-style": "auto", "outline-width": "1px" });
  expect(n.f.states[n.f.id + ":focus-visible"]).toBeUndefined();
  expect(n.d.states[n.d.id + ":focus-visible"].style["outline-color"]).toBe("rgb(153, 200, 255)");
});

test("a forced :focus is :focus-within on the owner's ancestors; a forced :focus-visible is not (Chrome's forcePseudoState)", () => {
  const page = read(`<!doctype html><style>
    .g:focus-within { box-shadow: rgb(1, 2, 3) 0px 0px 0px 4px; }
    .f:focus { border-color: rgb(4, 5, 6); }
  </style><div class=g layer-name=g><input class=f layer-name=f></div>`);
  const n = byName(page.root);
  const focus = n.f.id + ":focus", visible = n.f.id + ":focus-visible";
  expect(n.g.states[focus]).toEqual({ style: { "box-shadow": "rgb(1, 2, 3) 0px 0px 0px 4px" } });
  expect(n.f.states[focus].style["border-top-color"]).toBe("rgb(4, 5, 6)");
  expect(n.g.states[visible]).toBeUndefined();
  expect(n.g.states[n.g.id + ":focus-within"]).toEqual({ style: { "box-shadow": "rgb(1, 2, 3) 0px 0px 0px 4px" } });
});

test(":checked forced on a checkbox; a radio checked at rest is the key not(:checked)", () => {
  const page = read(`<!doctype html><style>
    input:checked + label { font-weight: 700; }
  </style><input type=checkbox layer-name=c><label layer-name=l>check</label>
  <input type=radio name=r checked layer-name=r1><label layer-name=l1>one</label><input type=radio name=r layer-name=r2><label layer-name=l2>two</label>`);
  const n = byName(page.root);
  expect(n.l.states[n.c.id + ":checked"].style).toEqual({ "font-weight": "700" });
  // a longhand that stops winning there is unset
  expect(n.l1.states[n.r1.id + ":not(:checked)"].style).toEqual({ "font-weight": "unset" });
  // checking the second radio unchecks the first: both labels change
  expect(n.l2.states[n.r2.id + ":checked"].style).toEqual({ "font-weight": "700" });
  expect(n.l1.states[n.r2.id + ":checked"].style).toEqual({ "font-weight": "unset" });
});

test(":disabled and :enabled as HTML defines them: a disabled fieldset disables what is in it but its first legend; :enabled only on form controls", () => {
  const doc = parseHtml(`<!doctype html><body><fieldset disabled><legend><input id=a></legend><input id=b></fieldset><div id=c></div><select><optgroup disabled><option id=d></option></optgroup></select></body>`);
  const all: any[] = [];
  const walk = (e: any) => { all.push(e); for (const k of elementChildren(e)) walk(k); };
  walk(documentElement(doc as any));
  const byId = (id: string) => all.find((e) => e.attribs?.id === id);
  const dis = compileList(":disabled").ok[0]!, en = compileList(":enabled").ok[0]!;
  expect(dis.test(byId("a"))).toBe(false);
  expect(dis.test(byId("b"))).toBe(true);
  expect(dis.test(byId("d"))).toBe(true);
  expect(en.test(byId("a"))).toBe(true);
  expect(en.test(byId("c"))).toBe(false);
});

test("a fieldset disabled at rest: not(:disabled) enables what is in it; the control, not a part of the fieldset's, keeps its text only", () => {
  const page = read(`<!doctype html><style>
    input:disabled { color: rgb(1, 2, 3); }
    fieldset:disabled { border-color: rgb(9, 9, 9); }
  </style><fieldset disabled layer-name=fs><input layer-name=in value=x></fieldset>`);
  const n = byName(page.root);
  const key = n.fs.id + ":not(:disabled)";
  expect(page.stateIndex[key]).toContain(n.in.id);
  expect(n.in.states[key].style).toBeUndefined();
  expect(n.in.states[key].text.color).not.toBe("rgb(1, 2, 3)");
  // the control's own key toggles its own attribute: still disabled, no entry
  expect(page.stateIndex[n.in.id + ":not(:disabled)"]).toBeUndefined();
});

test("details/summary: the open state with its attribute, openers and closers static HTML declares; nothing for a label or a :target link", () => {
  const page = read(`<!doctype html><style>
    details[open] summary { color: rgb(1, 2, 3); }
    :target { color: rgb(4, 5, 6); }
  </style><details layer-name=d><summary layer-name=s>more</summary><p>x</p></details>
  <input type=checkbox id=c><label for=c layer-name=l>c</label><a href="#t" layer-name=a>to t</a><p id=t>t</p>`);
  const n = byName(page.root);
  const key = n.d.id + ":open";
  expect(n.d.states[key].attrs).toEqual({ open: "" });
  expect(n.s.states[key].style.color).toBe("rgb(1, 2, 3)");
  expect(page.openers).toEqual({ [key]: [n.s.id] });
  expect(page.closers).toEqual({ [key]: [n.s.id] });
  expect(Object.keys(page).slice(0, 2)).toEqual(["openers", "closers"]);
});

test("a popover and its popovertarget button: the open state and its opener; no open state, no openers key", () => {
  const page = read(`<!doctype html><style>
    [popover]:popover-open { background-color: rgb(1, 2, 3); }
  </style><button popovertarget=p layer-name=b>open</button><div popover id=p layer-name=p>tip</div>`);
  const n = byName(page.root);
  const key = n.p.id + ":popover-open";
  expect(n.p.states[key].style["background-color"]).toBe("rgb(1, 2, 3)");
  expect(page.openers[key]).toEqual([n.b.id]);
  const plain = read(`<!doctype html><p>no states</p><input type=checkbox id=c><label for=c>c</label>`);
  expect("openers" in plain).toBe(false);
});

test("the dark scheme with a state: written where layering differs (scheme:dark <state>)", () => {
  const page = read(`<!doctype html><style>
    .a { color: rgb(0, 0, 0); }
    .a:hover { color: rgb(1, 2, 3); }
    .b:hover { color: rgb(1, 2, 3); }
    @media (prefers-color-scheme: dark) { .a { color: rgb(9, 9, 9); } .a:hover { color: rgb(4, 5, 6); } .b { background-color: rgb(9, 9, 9); } }
  </style><p class=a layer-name=a>a</p><p class=b layer-name=b>b</p>`);
  const n = byName(page.root);
  expect(n.a.states["scheme:dark " + n.a.id + ":hover"]).toEqual({ style: { color: "rgb(4, 5, 6)" }, text: { color: "rgb(4, 5, 6)" } });
  // base, scheme:dark, then .b:hover layered gives what the page shows: no combined entry
  expect(n.b.states["scheme:dark " + n.b.id + ":hover"]).toBeUndefined();
});

test("a width range: each condition again, as differences from the composition there; an svg under the owner takes its text there", () => {
  const page = read(`<!doctype html><style>
    a { font-size: 12px; }
    a:hover { color: rgb(1, 2, 3); }
    @media (min-width: 1000px) { a { font-size: 20px; } a:hover { color: rgb(4, 5, 6); } }
  </style><a href="#" layer-name=a>go <svg width=10 height=10 layer-name=i><rect width=10 height=10 fill=currentColor /></svg></a>`, { widths: [390, 1440] });
  const n = byName(page.root);
  const key = n.a.id + ":hover";
  const wide = n.a.ranges.find((r: any) => r.min === 1000);
  expect(wide.states[key].style).toEqual({ color: "rgb(4, 5, 6)", "text-decoration-color": "rgb(4, 5, 6)" });
  // the svg's own range entry carries no text; under the owner's state the range entry takes it (the resolver's textBelow)
  const svgWide = n.i.ranges.find((r: any) => r.min === 1000);
  expect(svgWide.states[key].text["font-size"]).toBe("20px");
  expect(page.stateIndex[key]).toContain(n.i.id);
});

test("an svg whose inside transitions: the state entry carries the transition; a range does not write it as unset (lead msg_853d838bc89b)", () => {
  const page = read(`<!doctype html><style>
    .p { fill: rgb(0, 0, 0); transition: fill 0.3s ease; }
    .b:hover .p { fill: rgb(11, 22, 33); }
    @media (min-width: 1000px) { .b { padding: 8px; } }
  </style><button class=b layer-name=b><svg width=10 height=10 layer-name=i><path class=p d="M0 0H10V10Z"/></svg></button>`, { widths: [390, 1440] });
  const n = byName(page.root);
  const key = n.b.id + ":hover";
  const e = n.i.states[key];
  // (rgb(1, 2, 3) is the svg serializer's currentColor probe, as the resolver's)
  expect(e.svg).toContain("rgb(11, 22, 33)");
  expect(e.style["transition-property"]).toBe("fill");
  expect(e.style["transition-duration"]).toBe("0.3s");
  const wide = n.i.ranges.find((r: any) => r.min === 1000);
  for (const k of ["transition-property", "transition-duration", "transition-timing-function", "transition-delay"]) expect(wide?.states?.[key]?.style?.[k]).not.toBe("unset");
});

test("states: false leaves the states out (the scheme stays)", () => {
  const page = read(`<!doctype html><style>
    a:hover { color: rgb(1, 2, 3); }
    @media (prefers-color-scheme: dark) { a { color: rgb(4, 5, 6); } }
  </style><a href="#">a</a><details><summary>s</summary></details>`, { states: false });
  expect(Object.keys(page.stateIndex)).toEqual(["scheme:dark"]);
  expect("openers" in page).toBe(false);
});

test("pure-CSS :has(:checked) custom-property cascade, generic sibling :checked, :target, shorthand var provenance, darkTokens, and SVG --* strip", () => {
  const page = read(`<!doctype html><style>
    :root { --bg: #ffffff; --ink: #111111; --gap: 8px; --radius: 12px; }
    @media (prefers-color-scheme: dark) { :root { --bg: #000000; --ink: #eeeeee; } }
    body { margin: 0; background: var(--bg); color: var(--ink); }
    .card { border: 1px solid var(--ink); border-radius: var(--radius); padding: var(--gap); }
    .chart-card { --series: rgb(37, 99, 235); }
    .chart-card:has(#m-cal:checked) { --series: rgb(225, 29, 72); }
    .bar { background: var(--series); width: 20px; height: 40px; }
    .bar-soft { background: color-mix(in srgb, var(--series) 30%, rgb(255, 255, 255)); width: 20px; height: 40px; }
    :checked + .gx { color: rgb(0, 170, 0); }
    .tg:target { background: rgb(255, 255, 0); }
    .nav-link[aria-current="page"] { color: rgb(220, 60, 20); }
  </style>
  <div class="card">
    <div class="chart-card">
      <input type="radio" name="m" id="m-steps" class="m-steps" checked>
      <input type="radio" name="m" id="m-cal" class="m-cal">
      <div class="bar b1"></div>
      <div class="bar-soft b2"></div>
    </div>
    <input type="checkbox" class="g1"><span class="gx">Generic</span>
    <nav><a class="nav-link n1" href="#s1" aria-current="page">Go</a><a class="nav-link n2" href="#s1">Two</a></nav>
    <section id="s1" class="tg">Target</section>
    <svg class="ring" viewBox="0 0 20 20"><g style="--ring: var(--ink); --c: 50"><circle cx="10" cy="10" r="8" style="stroke: var(--ring); fill: none"/></g></svg>
  </div>`);
  const n: Record<string, any> = {};
  const walk = (x: any) => {
    for (const c of (x.attrs?.class ?? "").split(/\s+/)) if (c) n[c] = x;
    for (const k of x.children ?? []) if (k.id) walk(k);
  };
  walk(page.root);

  // 1. :has(#m-cal:checked) cascades --series and color-mix(var(--series) ...) down to .bar / .bar-soft.
  const calKey = `${n["m-cal"].id}:checked`;
  expect(n.b1.states?.[calKey]?.style?.["background-color"]).toBe("rgb(225, 29, 72)");
  expect(n.b2.states?.[calKey]?.style?.["background-color"]).toBeDefined();
  expect(n.b2.states?.[calKey]?.style?.["background-color"]).not.toBe(n.b2.style?.["background-color"]);

  // 2. Generic sibling :checked + .gx discovers checkbox host .g1.
  const g1Key = `${n.g1.id}:checked`;
  expect(n.gx.states?.[g1Key]?.style?.color).toBe("rgb(0, 170, 0)");

  // 3. :target works for <a href="#s1"> -> <section id="s1" class="tg">.
  const tgKey = `${n.tg.id}:target`;
  expect(n.tg.states?.[tgKey]?.style?.["background-color"]).toBe("rgb(255, 255, 0)");

  // 4. Shorthand custom-property provenance is preserved on border-*-color, padding-*, border-*-radius, and background-color.
  const body = page.root.tag === "body" ? page.root : page.root.children.find((k: any) => k.tag === "body");
  expect(body?.vars?.["background-color"]).toBe("--bg");
  expect(n.card.vars?.["border-top-color"]).toBe("--ink");
  expect(n.card.vars?.["padding-top"]).toBe("--gap");
  expect(n.card.vars?.["border-top-left-radius"]).toBe("--radius");

  // 5. Light and dark :root tokens are both exported.
  expect(page.tokens["--bg"]).toBe("#ffffff");
  expect(page.darkTokens?.["--bg"]).toBe("#000000");
  expect(page.darkTokens?.["--ink"]).toBe("#eeeeee");
  expect(page.darkTokens?.["--gap"]).toBeUndefined();

  // 6. SVG inline --* custom property declarations are stripped once paints resolve.
  expect(n.ring.svg).toBeDefined();
  expect(n.ring.svg).not.toContain("--ring");
  expect(n.ring.svg).not.toContain("var(");

  // 7. ARIA attributes stay static (no synthetic aria-current click states).
  expect(page.stateIndex[`${n.n1.id}:not(:aria-current)`]).toBeUndefined();
  expect(page.stateIndex[`${n.n2.id}:aria-current`]).toBeUndefined();
});

test("dark-mode nested hover layers scheme:dark owner entry over light hover across ranges", () => {
  const page = read(`<!doctype html><style>
    .card { border: 1px solid rgb(220, 224, 230); background: rgb(255, 255, 255); padding: 12px; }
    .card:hover { border-color: rgb(180, 186, 196); }
    .btn { color: rgb(20, 20, 20); }
    .btn:hover { color: rgb(10, 100, 220); }
    @media (prefers-color-scheme: dark) {
      .card { border-color: rgb(40, 44, 52); background: rgb(20, 22, 28); }
      .card:hover { border-color: rgb(54, 59, 71); }
      .btn { color: rgb(230, 232, 238); }
      .btn:hover { color: rgb(120, 180, 255); }
    }
    @media (min-width: 900px) {
      .card { padding: 20px; }
    }
  </style><div class="card"><button class="btn">Action</button></div>`);
  const n: Record<string, any> = {};
  const walk = (x: any) => {
    for (const c of (x.attrs?.class ?? "").split(/\s+/)) if (c) n[c] = x;
    for (const k of x.children ?? []) if (k.id) walk(k);
  };
  walk(page.root);
  const darkHover = `scheme:dark ${n.card.id}:hover`;
  const darkNested = `scheme:dark ${n.card.id}:hover ${n.btn.id}:hover`;
  expect(n.card.states?.[darkHover]?.style?.["border-top-color"]).toBe("rgb(54, 59, 71)");
  // Under range >= 900px, dark nested hover inherits scheme:dark card:hover (no spurious border diff).
  const wide = (n.card.ranges ?? []).find((r: any) => r.min === 900);
  expect(wide?.states?.[darkNested]?.style?.["border-top-color"]).toBeUndefined();
});
