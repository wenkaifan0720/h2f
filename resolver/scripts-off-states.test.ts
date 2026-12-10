import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { CHROME } from "./src/paths.ts";
import { resolvePage } from "./src/resolve.ts";

test("CSS motion and native open states work with document scripts disabled", async () => {
  const dir = mkdtempSync(join(tmpdir(), "static-states-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>summary { width: 40px; transition: width .2s linear } summary:hover { width: 140px }</style>
    <details ontoggle="document.body.textContent='SCRIPT RAN'"><summary>Toggle</summary>Details</details>
    <button commandfor="declared" command="show-modal">Open</button><dialog id="declared">Native</dialog>
    <button onclick="document.querySelector('#wired').showModal()">Script opener</button><dialog id="wired">Wired</dialog>
    <script>document.body.textContent='SCRIPT RAN'</script>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    await resolvePage(browser, { html, out: dir, widths: [390], faces: [], scriptsOff: true, states: true });
  } finally { await browser.close(); }
  const json = (name: string) => JSON.parse(readFileSync(join(dir, name), "utf8"));
  const page = json("page.json");
  const oracle = json("oracle.json");
  expect(JSON.stringify(page.root)).not.toContain("SCRIPT RAN");
  expect(oracle.states).toContain("e2:open");
  expect(oracle.states).toContain("e5:modal");
  expect(oracle.states).not.toContain("e7:modal");
  expect(page.openers).toEqual({ "e2:open": ["e3"], "e5:modal": ["e4"] });
  expect(oracle.motion.find((m: any) => m.key === "e3:hover").ms).toEqual([0, 50, 100, 150, 200]);
  for (const percent of [0, 25, 50, 75, 100]) {
    expect(json(`boxes.chrome.390@e3_hover@t${percent}.json`).boxes.e3[2]).toBeCloseTo(40 + percent, 1);
  }
}, 120000);

test("a range that changes a transition's duration samples that range's widths over its own duration", async () => {
  const dir = mkdtempSync(join(tmpdir(), "range-motion-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>body { margin: 0 } a { display: block; width: 40px; transition: width .2s linear } a:hover { width: 140px }
    @media (min-width: 1000px) { a { transition-duration: .4s } }</style><a href="#">Link</a>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    await resolvePage(browser, { html, out: dir, widths: [390, 1440], faces: [], scriptsOff: true, states: true, ranges: true });
  } finally { await browser.close(); }
  const json = (name: string) => JSON.parse(readFileSync(join(dir, name), "utf8"));
  const m = json("oracle.json").motion.find((x: any) => x.key === "e2:hover");
  expect(m.ms).toEqual([0, 50, 100, 150, 200]);
  expect(m.msAt).toEqual({ "1440": [0, 100, 200, 300, 400] });
  // each width's frames run over its own transition: from 40 to 140 px at both
  for (const w of [390, 1440]) for (const percent of [0, 25, 50, 75, 100]) {
    expect(json(`boxes.chrome.${w}@e2_hover@t${percent}.json`).boxes.e2[2]).toBeCloseTo(40 + percent, 1);
  }
}, 120000);

test("motion frames start at time 0 however long the change takes (the timeline is held)", async () => {
  const dir = mkdtempSync(join(tmpdir(), "held-motion-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>body { margin: 0 } a { display: block; width: 40px; transition: width .2s linear } a:hover { width: 140px }</style><a href="#">Link</a>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  // a loaded machine: 0.5 s between the hover and the pause, longer than the transition
  process.env.H2F_MOTION_LAG = "500";
  try {
    await resolvePage(browser, { html, out: dir, widths: [390], faces: [], scriptsOff: true, states: true });
  } finally { delete process.env.H2F_MOTION_LAG; await browser.close(); }
  const json = (name: string) => JSON.parse(readFileSync(join(dir, name), "utf8"));
  expect(json("oracle.json").motion.find((x: any) => x.key === "e2:hover").ms).toEqual([0, 50, 100, 150, 200]);
  for (const percent of [0, 25, 50, 75, 100]) expect(json(`boxes.chrome.390@e2_hover@t${percent}.json`).boxes.e2[2]).toBeCloseTo(40 + percent, 1);
}, 120000);

test("a range keeps an svg's inside transition under a state where it runs there too (no unset)", async () => {
  const dir = mkdtempSync(join(tmpdir(), "svg-range-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>body { margin: 0 } .card path { fill: #2d6a4f; transition: fill .3s ease-out .05s }
    .card:hover path { fill: #1b365d } .wide { display: none } @media (min-width: 1000px) { .wide { display: block } }</style>
    <div class="card"><svg width="24" height="24" viewBox="0 0 24 24"><path d="M4 4h16v16H4z"/></svg></div><div class="wide">Wide</div>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    await resolvePage(browser, { html, out: dir, widths: [390, 1440], faces: [], scriptsOff: true, states: true, ranges: true });
  } finally { await browser.close(); }
  const page = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
  const find = (n: any, tag: string): any => n.tag === tag ? n : (n.children ?? []).map((c: any) => find(c, tag)).find(Boolean);
  const svg = find(page.root, "svg");
  expect(svg.states["e2:hover"].style).toMatchObject({ "transition-property": "fill", "transition-duration": "0.3s" });
  expect(JSON.stringify(svg.ranges ?? [])).not.toContain("unset");
}, 120000);

test("sibling :has(:hover) targeting inner svg <g> descendants re-serializes enclosing <svg> per state", async () => {
  const dir = mkdtempSync(join(tmpdir(), "svg-has-hover-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>
    body { margin: 0 }
    .card:has(.row:hover) svg g { opacity: 0.35 }
    .card:has(.row-a:hover) svg .ga, .card:has(.row-b:hover) svg .gb { opacity: 1 }
  </style><div class="card"><svg width="40" height="40" viewBox="0 0 40 40"><g class="ga"><circle cx="20" cy="20" r="14" stroke="#e00" stroke-width="4" fill="none"/></g><g class="gb"><circle cx="20" cy="20" r="8" stroke="#0a0" stroke-width="4" fill="none"/></g></svg><div class="row row-a">A</div><div class="row row-b">B</div></div>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    await resolvePage(browser, { html, out: dir, widths: [], faces: [], scriptsOff: true, states: true, ranges: false });
  } finally { await browser.close(); }
  const page = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
  const find = (n: any, tag: string): any => n.tag === tag ? n : (n.children ?? []).map((c: any) => find(c, tag)).find(Boolean);
  const svg = find(page.root, "svg");
  const hoverKeys = Object.keys(svg.states ?? {}).filter((k) => k.endsWith(":hover"));
  expect(hoverKeys.length).toBe(2);
  for (const k of hoverKeys) expect(svg.states[k].svg).toContain('opacity="0.35"');
}, 120000);

test("svg <use x y> keeps its own CSS color and never subtracts x/y into a negative matrix transform", async () => {
  const dir = mkdtempSync(join(tmpdir(), "svg-use-xy-"));
  const html = join(dir, "index.html");
  writeFileSync(html, `<!doctype html><style>
    body { margin: 0; color: #0e1a2b }
    .disc { fill: #0d4c63 }
    .bird { color: #ffffff }
  </style><svg style="display:none"><symbol id="i-lark" viewBox="0 0 24 24"><path fill="currentColor" d="M2 14L18 5L12 18Z"/></symbol></svg>
  <svg id="logo" width="36" height="36" viewBox="0 0 40 40"><circle class="disc" cx="20" cy="20" r="20"/><use class="bird" href="#i-lark" x="7" y="7" width="26" height="26"/></svg>`);
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    await resolvePage(browser, { html, out: dir, widths: [], faces: [], scriptsOff: true, states: false, ranges: false });
  } finally { await browser.close(); }
  const page = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
  const findAll = (n: any, out: any[] = []): any[] => {
    if (n.tag === "svg") out.push(n);
    for (const c of n.children ?? []) findAll(c, out);
    return out;
  };
  const logo = findAll(page.root).find((s) => typeof s.svg === "string" && s.svg.includes('viewBox="0 0 40 40"'));
  expect(logo?.svg).toContain('color="rgb(255, 255, 255)"');
  expect(logo?.svg).not.toContain("matrix(1 0 0 1 -7 -7)");
}, 120000);
