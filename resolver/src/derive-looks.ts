/**
 * Cut small pages out of the looks studies for fixtures/states (M3): each study is a gallery of tens of thousands of
 * elements, so a page here is one frame (or section) with its ancestor chain, the original head (fonts, sheets) and the
 * SVG defs it refers to; scripts are left out (the serialised DOM is the state after load). Frames are ranked by the
 * elements a state rule reaches (selectors with :hover, :active, :focus*, :checked, :disabled, :placeholder-shown with
 * the state taken out), then those with a transition or animation. Headless, one Chromium, closed at the end.
 *
 *   bun src/derive-looks.ts --packs <looks/packs> --out <dir> [--per 3]
 * writes <dir>/<name>.html, <dir>/full/ (srcdoc pages) and <dir>/derived.txt (the names, for batch --root <dir> --list <dir>/derived.txt).
 */
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { CHROME } from "./paths.ts";

const args = process.argv.slice(2);
const flag = (n: string, d?: string) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : d; };
const packs = flag("--packs")!;
const out = flag("--out")!;
const per = Number(flag("--per", "3"));
if (!packs || !out) throw new Error("usage: derive-looks.ts --packs <dir> --out <dir> [--per 3]");

// study, short name, what a frame is
const STUDIES: Array<[string, string, string]> = [
  ["_lane_n_1126/study_print.html", "print", ".fr"],
  ["_lane_n_1126/study5.html", "study5", ".fr"],
  ["_lane_n_1126/study4.html", "study4", ".fr"],
  ["_lane_n_1126/study3.html", "study3", ".fr"],
  ["_agy_1126/study5/risograph.html", "riso", "section[id]"],
  ["_coord/review/one-oh/index.html", "oneoh", "body > header, main > div.filter, main > ul.headlines"],
];
// review pages whose looks sit in srcdoc iframes: each srcdoc is written to <out>/full/ and cut by section like a study
// (one whose text is a study above already, risograph, is skipped)
const IFRAMES: Array<[string, string]> = [["_coord/review/agy_six_looks_1126.html", "agy"]];

const rank = (sel: string) => {
  const STATE = /:(hover|active|focus-visible|focus-within|focus|checked|disabled|enabled|placeholder-shown)(?![-\w])/i;
  const split = (s: string) => { const o: string[] = []; let d = 0, cur = ""; for (const ch of s) { if (ch === "(") d++; if (ch === ")") d--; if (ch === "," && !d) { o.push(cur); cur = ""; } else cur += ch; } o.push(cur); return o.map((x) => x.trim()).filter(Boolean); };
  const strip = (s: string) => {
    let t = s.replace(/:not\(:(checked|disabled|enabled|placeholder-shown)\)/gi, "").replace(/:(hover|active|focus-visible|focus-within|focus|checked|disabled|enabled|placeholder-shown)(?![-\w])/gi, "").replace(/::?(before|after|placeholder|marker|selection|-webkit-[\w-]+)/gi, "").trim();
    t = t.replace(/[>+~]\s*$/, "").trim();
    return t || "*";
  };
  const bases = new Set<string>();
  const walk = (rules: CSSRuleList) => { for (const r of Array.from(rules) as any[]) { if (r.selectorText && STATE.test(r.selectorText) && !r.selectorText.includes("&")) for (const s of split(r.selectorText)) if (STATE.test(s)) bases.add(strip(s)); if (r.cssRules) walk(r.cssRules); } };
  for (const sh of Array.from(document.styleSheets)) { try { walk(sh.cssRules); } catch {} }
  const reached = new Set<Element>();
  for (const b of bases) { if (b === "*") continue; try { document.querySelectorAll(b).forEach((e) => reached.add(e)); } catch {} }
  const cands = Array.from(document.querySelectorAll(sel)).filter((e) => !e.parentElement?.closest(sel));
  return cands.map((c, i) => {
    const all = [c, ...Array.from(c.querySelectorAll("*"))];
    let owners = 0, trans = 0, anims = 0;
    for (const e of all) {
      if (reached.has(e)) owners++;
      const cs = getComputedStyle(e);
      if (cs.transitionDuration.split(",").some((d) => parseFloat(d) > 0)) trans++;
      if (cs.animationName !== "none") anims++;
    }
    const sec = c.parentElement?.closest("section[id], [id^=ref-], [id^=try-]");
    return { i, owners, trans, anims, elements: all.length, section: sec ? sec.id : c.id || "", sig: `${owners}/${all.length}/${trans}/${anims}` };
  });
};

const cut = ({ sel, i }: { sel: string; i: number }) => {
  const cands = Array.from(document.querySelectorAll(sel)).filter((e) => !e.parentElement?.closest(sel));
  const el = cands[i]!;
  const attrs = (e: Element) => Array.from(e.attributes).map((a) => ` ${a.name}="${a.value.replace(/&/g, "&amp;").replace(/"/g, "&quot;")}"`).join("");
  const chain: Element[] = [];
  for (let a = el.parentElement; a && a !== document.body; a = a.parentElement) chain.unshift(a);
  const head = document.head.cloneNode(true) as HTMLElement;
  head.querySelectorAll("script").forEach((s) => s.remove());
  const body = el.cloneNode(true) as HTMLElement;
  body.querySelectorAll("script").forEach((s) => s.remove());
  const css = Array.from(document.querySelectorAll("style")).map((s) => s.textContent ?? "").join("\n");
  const refs = new Set<string>();
  for (const m of (css + body.outerHTML).matchAll(/url\(\s*["']?#([\w-]+)|href="#([\w-]+)"/g)) refs.add(m[1] ?? m[2]!);
  const defs = new Set<Element>();
  for (const id of refs) {
    const t = document.getElementById(id);
    if (!t || el.contains(t)) continue;
    let s: Element | null = t.closest("svg");
    while (s?.parentElement?.closest("svg")) s = s.parentElement.closest("svg");
    if (s) defs.add(s);
  }
  return `<!doctype html>\n<html${attrs(document.documentElement)}>${head.outerHTML}<body${attrs(document.body)}>${Array.from(defs).map((d) => d.outerHTML).join("")}${chain.map((a) => `<${a.localName}${attrs(a)}>`).join("")}${body.outerHTML}${chain.slice().reverse().map((a) => `</${a.localName}>`).join("")}</body></html>\n`;
};

mkdirSync(out, { recursive: true });
const names: string[] = [];
const picked: any[] = [];
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
  const studies = STUDIES.map(([rel, short, sel]) => [join(packs, rel), rel, short, sel] as [string, string, string, string]);
  const seen = new Set(STUDIES.map(([rel]) => createHash("sha1").update(readFileSync(join(packs, rel))).digest("hex")));
  mkdirSync(join(out, "full"), { recursive: true });
  for (const [rel, short] of IFRAMES) {
    await page.goto("file://" + join(packs, rel), { waitUntil: "load", timeout: 180000 });
    const docs: Array<{ title: string; html: string }> = await page.evaluate(() => Array.from(document.querySelectorAll("iframe[srcdoc]")).map((f) => ({ title: f.getAttribute("title") || f.id || "", html: f.getAttribute("srcdoc") ?? "" })));
    docs.forEach((d, i) => {
      const hash = createHash("sha1").update(d.html).digest("hex");
      if (seen.has(hash)) return void console.log(`${rel} frame ${i + 1}: same text as a study, skipped`);
      seen.add(hash);
      const name = `${short}${i + 1}${d.title ? "-" + d.title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 16) : ""}`;
      writeFileSync(join(out, "full", name + ".html"), d.html);
      studies.push([join(out, "full", name + ".html"), `${rel} frame ${i + 1}`, name, "section[id]"]);
    });
  }
  for (const [path, rel, short, sel] of studies) {
    const t0 = Date.now();
    await page.goto("file://" + path, { waitUntil: "load", timeout: 180000 });
    await page.evaluate(() => document.fonts.ready.then(() => 0));
    const ranked: any[] = await page.evaluate(rank, sel);
    const pool = ranked.filter((r) => r.owners >= 2 && r.elements <= 1500).sort((a, b) => b.owners - a.owners || (b.trans + b.anims) - (a.trans + a.anims));
    const chosen: any[] = [];
    // one with motion first if any, then the most reached; different sections where possible
    // the most reached with motion first, then other layouts (a frame repeated in another theme counts once), sections apart
    const moving = pool.find((r) => r.trans + r.anims > 0);
    if (moving) chosen.push(moving);
    const fresh = (r: any) => !chosen.includes(r) && !chosen.some((c) => c.sig === r.sig);
    for (const r of pool) { if (chosen.length >= per) break; if (fresh(r) && !chosen.some((c) => c.section && c.section === r.section)) chosen.push(r); }
    for (const r of pool) { if (chosen.length >= per) break; if (fresh(r)) chosen.push(r); }
    for (const r of pool) { if (chosen.length >= per) break; if (!chosen.includes(r) && !chosen.some((c) => c.section && c.section === r.section)) chosen.push(r); }
    for (const r of chosen) {
      const name = `${short}-${r.section || "x"}-${r.i}`.replace(/[^\w-]+/g, "-");
      writeFileSync(join(out, name + ".html"), await page.evaluate(cut, { sel, i: r.i }));
      names.push(name + ".html");
      picked.push({ name, from: rel, ...r });
    }
    console.log(`${rel}: ${ranked.length} frames, ${pool.length} reached by a state rule, picked ${chosen.map((c) => c.i).join(",")} (${Date.now() - t0} ms)`);
  }
} finally {
  await browser.close();
}
writeFileSync(join(out, "derived.txt"), names.join("\n") + "\n");
writeFileSync(join(out, "derived.json"), JSON.stringify(picked, null, 1) + "\n");
console.log(`wrote ${names.length} pages to ${out}`);
