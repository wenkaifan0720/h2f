#!/usr/bin/env bun
/**
 * Round trip, the resolver's own check: HTML rebuilt from page.json alone is drawn in Chrome and its boxes and shots are
 * written as boxes.flutter.<w>.json / shot.flutter.<w>.png into a scratch copy of the set, so guard/score compares them
 * with the oracle. If page.json holds everything layout needs, edges_ok is 100%.
 *
 *   bun src/rebuild.ts <set folder> --out <scratch set folder> [--widths 375,390,430] [--computed <dir>] [--ignore-range-text] [--states]
 *
 * The rebuilt page: each element's `style` (with the range entries that hold at that width applied: M3) and `text` as
 * its inline style, pseudo-elements as [data-h2f-id] rules, svg markup as written, picture:<id> served, and @font-face
 * rules for page.json's `fonts` only (so the list is proven complete). A catalog phone sits in the same 390-wide board;
 * a page whose root is html is the document itself. Each width is drawn from its own HTML, so ranges are what changes.
 * With --computed (the resolver's --computed snapshots), every computed longhand of every element is compared with the
 * original page's at that width; mismatches go to <out>/computed.json.
 * With --states (M4), every state frame oracle.json lists is drawn too, from the FORMAT v2 composition (compose.ts: the
 * state entries layered, the range entries and their states at that width), as boxes.flutter.<w>@<key>.json; toggles
 * (checked, disabled, placeholder-shown) are not set on the controls, so only their style entries are drawn.
 */
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, extname, join, resolve as resolvePath } from "node:path";
import { chromium } from "playwright-core";
import { BOARD_ID, ORIGIN, PIC_PREFIX } from "./harness.ts";
import { CHROME, pictureFile } from "./paths.ts";
import { probeText, probeWanted } from "./probe-text.ts";
import { VIEW_H } from "./resolve.ts";
import { composeAt } from "./compose.ts";
import { fileKey } from "./states.ts";

const INPAGE = readFileSync(join(import.meta.dir, "inpage.js"), "utf8");
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const escAttr = (s: string) => esc(s).replace(/"/g, "&quot;");
const pic = (s: string) => s.replace(/picture:([0-9a-zA-Z_-]+)/g, (_a, id: string) => `${PIC_PREFIX}${id}`);
const VOID = new Set(["img", "br", "hr", "input", "wbr", "area", "col", "embed", "source", "track"]);
const FILE_PREFIX = `${ORIGIN}/__h2f/file`;
const FACE_PREFIX = `${ORIGIN}/__h2f/face/`;

/** The style and text that hold at width w: the base, then each range entry containing w. */
let IGNORE_RANGE_TEXT = false;
function at(el: any, w: number): { style: Record<string, string>; text?: Record<string, string> } {
  const style = { ...el.style };
  let text = el.text ? { ...el.text } : undefined;
  for (const r of el.ranges ?? []) {
    if (w < r.min || (r.max !== null && w > r.max)) continue;
    Object.assign(style, r.style);
    if (r.text && !IGNORE_RANGE_TEXT) text = { ...(text ?? {}), ...r.text };
  }
  return { style, text };
}

function css(style: Record<string, string>, text?: Record<string, string>): string {
  const all: Record<string, string> = { ...(text ?? {}), ...style };
  delete all["white-space"]; // its longhands are there
  return Object.entries(all).map(([k, v]) => `${k}:${pic(v)}`).join(";");
}

/** A page file (an absolute path in src) served back. */
const fileUrl = (v: string) => (v.startsWith("/") && existsSync(v) ? FILE_PREFIX + v : v);

/** At width w, at rest (key null) or under a state key: the FORMAT v2 composition (compose.ts), "unset" kept as the keyword. */
const atKey = (el: any, w: number, key: string | null) => (key === null ? at(el, w) : composeAt(el, w, key, true));

function html(el: any, w: number, rules: string[], key: string | null = null): string {
  const s = atKey(el, w, key);
  for (const [which, p] of Object.entries(el.pseudo ?? {}) as [string, any][]) {
    const ps = atKey(p, w, key);
    rules.push(`[data-h2f-id="${el.id}"]::${which}{${css(ps.style, ps.text)}}`);
  }
  let attrs = Object.entries(el.attrs ?? {}).map(([k, v]) => ` ${k}="${escAttr(pic(k === "src" ? fileUrl(String(v)) : String(v)))}"`).join("");
  // -webkit-locale is the winner a lang attribute gives: written back as lang. As an inline property, Chrome shapes the
  // element's text and its generated content (a q's quotes) in separate runs, so the kern between them is lost (M3:
  // comic/zigzag at 390, "face." + "”" 1.28 px wider, one wrap flipped)
  const locale = s.style["-webkit-locale"];
  if (locale !== undefined) {
    delete s.style["-webkit-locale"];
    if (locale !== "auto") attrs += ` lang="${escAttr(locale.replace(/^"(.*)"$/, "$1"))}"`;
  }
  // text.line-height is Chrome's px value; where the element has no line-height of its own it inherits it, as in the
  // original: Chrome rounds a px line-height to 1/64 px but floors font-size × an inherited number (M3: the sub-pixel
  // height drift of the general round trip)
  if (s.text && !("line-height" in s.style)) delete s.text["line-height"];
  const open = ` data-h2f-id="${el.id}"${attrs} style="${escAttr(css(s.style, s.text))}"`;
  if (el.tag === "svg") {
    const m = /^<svg\b([^>]*)>/.exec(el.svg)!;
    return `<svg data-h2f-id="${el.id}" style="${escAttr(css(s.style))}"${m[1]!.replace(/\sstyle="[^"]*"/, "")}>${el.svg.slice(m[0].length)}`;
  }
  if (VOID.has(el.tag)) return `<${el.tag}${open}>`;
  const kids = (el.children ?? []).map((k: any) => (k.id ? html(k, w, rules, key) : esc(k.text))).join("");
  if (el.tag === "html") return `<html${open}><head><meta charset="utf-8">@@HEAD@@</head>${kids}</html>`;
  return `<${el.tag}${open}>${kids}</${el.tag}>`;
}

function documentAt(pj: any, w: number, key: string | null = null): string {
  const rules: string[] = [];
  const faces = (pj.fonts as any[])
    .map((f, i) => (/\.ttc$/i.test(f.file) ? "" : `@font-face{font-family:'${f.family}';src:url('${FACE_PREFIX}${i}');font-weight:${f.weight};font-style:${f.style};${f.stretch ? `font-stretch:${f.stretch};` : ""}}`))
    .join("");
  if (pj.root.tag === "html") {
    const body = html(pj.root, w, rules, key);
    return "<!doctype html>" + body.replace("@@HEAD@@", () => `<style>${faces}${rules.join("")}</style>`);
  }
  const body = html(pj.root, w, rules, key);
  return `<!doctype html><html><head><meta charset="utf-8"><style>${faces}html,body{margin:0;padding:0;background:transparent;overflow:hidden;}${rules.join("")}</style></head><body><div id="${BOARD_ID}" style="width:${pj.viewport.width}px;height:${pj.viewport.height}px;display:flex;flex-direction:column;position:relative;overflow:clip;">${body}</div></body></html>`;
}

function compare(orig: Record<string, Record<string, string>>, now: Record<string, Record<string, string>>, into: Map<string, { n: number; ex: string[] }>, page: string, w: number): number {
  let n = 0;
  for (const [id, props] of Object.entries(orig)) {
    const got = now[id];
    if (!got) continue;
    for (const [k, v] of Object.entries(props)) {
      if (got[k] === v) continue;
      n++;
      const e = into.get(k) ?? { n: 0, ex: [] };
      e.n++;
      if (e.ex.length < 6) e.ex.push(`${page} ${id} @${w}: ${JSON.stringify(v)} → ${JSON.stringify(got[k])}`);
      into.set(k, e);
    }
  }
  return n;
}

async function main() {
  const args = process.argv.slice(2);
  const flag = (n: string) => (args.indexOf(n) >= 0 ? args[args.indexOf(n) + 1] : undefined);
  const set = resolvePath(args[0]!);
  const out = resolvePath(flag("--out")!);
  const widths = (flag("--widths") ?? "375,390,430").split(",").map(Number);
  const computedDir = flag("--computed");
  IGNORE_RANGE_TEXT = args.includes("--ignore-range-text");
  const withStates = args.includes("--states");
  let stateFrames = 0;
  const mismatches = new Map<string, { n: number; ex: string[] }>();
  let compared = 0, differing = 0;
  const perPage: Record<string, number> = {};
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    for (const name of readdirSync(set).sort()) {
      const dir = join(set, name);
      if (!statSync(dir).isDirectory() || !existsSync(join(dir, "page.json"))) continue;
      const pj = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
      const vh: number = pj.viewport?.height ?? VIEW_H;
      const dest = join(out, name);
      mkdirSync(dest, { recursive: true });
      copyFileSync(join(dir, "page.json"), join(dest, "page.json"));
      for (const w of widths) for (const f of [`boxes.chrome.${w}.json`, `shot.chrome.${w}.png`]) if (existsSync(join(dir, f))) copyFileSync(join(dir, f), join(dest, f));
      const oracle = withStates && existsSync(join(dir, "oracle.json")) ? JSON.parse(readFileSync(join(dir, "oracle.json"), "utf8")) : null;
      const stateKeys: string[] = oracle?.states ?? [];
      if (oracle) copyFileSync(join(dir, "oracle.json"), join(dest, "oracle.json"));
      for (const w of widths) {
        let doc = documentAt(pj, w);
        const context = await browser.newContext({ viewport: { width: w, height: vh }, deviceScaleFactor: 1, colorScheme: "light" });
        try {
          await context.route("**/*", async (route) => {
            const url = new URL(route.request().url());
            if (url.origin !== ORIGIN) return route.abort();
            const path = decodeURIComponent(url.pathname);
            if (path === "/page.html") return route.fulfill({ status: 200, contentType: "text/html; charset=utf-8", body: doc });
            if (url.href.startsWith(FACE_PREFIX)) {
              const f = pj.fonts[Number(path.slice("/__h2f/face/".length))];
              if (f) return route.fulfill({ status: 200, contentType: "font/ttf", body: readFileSync(f.file) });
            }
            if (url.href.startsWith(PIC_PREFIX)) {
              const file = pictureFile(path.slice("/__h2f/pic/".length));
              if (file) return route.fulfill({ status: 200, contentType: extname(file) === ".png" ? "image/png" : "image/jpeg", body: readFileSync(file) });
            }
            if (url.href.startsWith(FILE_PREFIX)) {
              const file = path.slice("/__h2f/file".length);
              if (existsSync(file)) return route.fulfill({ status: 200, path: file });
            }
            return route.fulfill({ status: 404, body: "" });
          });
          const page = await context.newPage();
          const cdp = await context.newCDPSession(page);
          const draw = async () => {
            await page.goto(`${ORIGIN}/page.html`, { waitUntil: "load" });
            await page.evaluate(INPAGE);
            await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [w, pj.frame !== null] as const);
            await page.evaluate("window.__h2f.settle()");
            const boxes = (await page.evaluate("window.__h2f.boxes()")) as Record<string, number[]>;
            // pseudo-elements, as the resolver measures them (CDP box model)
            const { root } = (await cdp.send("DOM.getDocument", { depth: -1, pierce: false })) as any;
            const pseudoNodes: Array<[string, number]> = [];
            const walk = (n: any) => {
              const a: string[] = n.attributes ?? [];
              const i = a.indexOf("data-h2f-id");
              if (i >= 0 && i % 2 === 0) for (const p of n.pseudoElements ?? []) if (p.pseudoType === "before" || p.pseudoType === "after") pseudoNodes.push([`${a[i + 1]}::${p.pseudoType}`, p.nodeId]);
              for (const k of n.children ?? []) walk(k);
            };
            walk(root);
            for (const [pid, nodeId] of pseudoNodes) {
              try {
                const { model } = (await cdp.send("DOM.getBoxModel", { nodeId })) as any;
                const q: number[] = model.border;
                const xs = [q[0]!, q[2]!, q[4]!, q[6]!], ys = [q[1]!, q[3]!, q[5]!, q[7]!];
                const x = Math.min(...xs), y = Math.min(...ys);
                boxes[pid] = [x, y, Math.max(...xs) - x, Math.max(...ys) - y].map((v) => Math.round(v * 10000) / 10000);
              } catch {
                /* no box */
              }
            }
            return boxes;
          };
          // (M4) each state frame the oracle has at this width, drawn from the composition alone
          for (const key of stateKeys) {
            const fk = fileKey(key);
            const chrome = join(dir, `boxes.chrome.${w}@${fk}.json`);
            if (!existsSync(chrome)) continue;
            copyFileSync(chrome, join(dest, `boxes.chrome.${w}@${fk}.json`));
            doc = documentAt(pj, w, key);
            const sb = await draw();
            writeFileSync(join(dest, `boxes.flutter.${w}@${fk}.json`), JSON.stringify({ width: w, height: vh, boxes: sb }) + "\n");
            stateFrames++;
          }
          doc = documentAt(pj, w);
          const boxes = await draw();
          writeFileSync(join(dest, `boxes.flutter.${w}.json`), JSON.stringify({ width: w, height: vh, boxes }) + "\n");
          const probe = probeWanted(w);
          if (probe) await probeText(page, cdp, probe, `rebuild ${probe}@${w}`);
          await page.screenshot({ path: join(dest, `shot.flutter.${w}.png`), clip: { x: 0, y: 0, width: w, height: vh } });
          const cf = computedDir ? join(computedDir, name, `computed.${w}.json`) : null;
          if (cf && existsSync(cf)) {
            const orig = JSON.parse(readFileSync(cf, "utf8"));
            const now = (await page.evaluate("window.__h2f.computedSnapshot()")) as any;
            for (const props of Object.values(orig) as any[]) compared += Object.keys(props).length;
            const d = compare(orig, now, mismatches, name, w);
            differing += d;
            perPage[`${name}@${w}`] = d;
          }
        } finally {
          await context.close();
        }
      }
    }
  } finally {
    await browser.close();
  }
  if (withStates) console.log(JSON.stringify({ stateFrames }));
  if (computedDir) {
    const report = {
      compared, differing,
      by_property: Object.fromEntries([...mismatches.entries()].sort((a, b) => b[1].n - a[1].n)),
      by_page_width: Object.fromEntries(Object.entries(perPage).filter(([, n]) => n > 0).sort((a, b) => b[1] - a[1])),
    };
    writeFileSync(join(out, "computed.json"), JSON.stringify(report, null, 1) + "\n");
    console.log(JSON.stringify({ compared, differing, properties: mismatches.size }));
  }
}

await main();
