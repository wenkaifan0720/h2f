// bun src/bench-raw.ts dev|heldout|control|catalog-dev|catalog-heldout <fixtures> <designbench> <bench-app> <work> [marked-serves]
// Work on a whole set under the M1 full-run lock. Publish only after every frame validates.
import { takeLock, waitForCapacity } from "./capture-lock.ts";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmdirSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { chromium } from "playwright-core";
import { PNG } from "pngjs";
import { hookAttrs, SETS, tagAttrs } from "./bench.ts";
import { previewChanges } from "./bench-preview-changes.ts";
import { catalogDocumentFactory } from "./catalog-raw.ts";
import { CATALOG, CHROME, CORPUS } from "./paths.ts";
import { resolvePage } from "./resolve.ts";
import { validatePage } from "./validate.ts";

const widths = [375, 390, 430];
const read = (p: string) => readFileSync(p, "utf8");
const json = (p: string) => JSON.parse(read(p));
const writeJson = (p: string, obj: unknown) => writeFileSync(p, JSON.stringify(obj, null, 1) + "\n");
function standIn(tag: string, attrs: Record<string, string>, template: string, dom: any): string {
  const node = dom.elements(dom.parse(template))[0];
  if (!node) return `<${tag}${hookAttrs({ tag, attrs })} style="display:none"></${tag}>`;
  const style: Map<string, string> = dom.styleOf(node);
  // Only the template's outer geometry enters the screen. The source contains no glyphs or bar children.
  const box = new Map([...style].filter(([k]) => /^(position|inset|top|right|bottom|left|width|height|min-width|max-width|min-height|max-height|margin(?:-.*)?|flex(?:-.*)?|align-self|transform|box-sizing)$/.test(k)));
  box.set("display", tag === "icon" && node.tag === "svg" ? "inline-block" : "block");
  if (tag === "icon" && node.tag === "svg") {
    box.set("width", dom.attr(node, "width") + "px");
    box.set("height", dom.attr(node, "height") + "px");
  }
  if (!box.has("height")) {
    const padding = dom.paddings(style);
    // The shell status template has a 22px signal SVG next to the time. A drawn tab bar
    // with auto height takes its tallest in-flow tab plus the bar padding and borders.
    const flow = dom.elements(node).filter((n: unknown) => dom.styleOf(n).get("position") !== "absolute");
    const heights = tag === "status-bar" ? [22] : flow.map((n: unknown) => dom.px(dom.styleOf(n).get("height")));
    if (!heights.length || heights.some((v: unknown) => typeof v !== "number") || padding.t === null || padding.b === null)
      throw new Error(`unsupported intrinsic ${tag} shell geometry`);
    const border = (edge: string) => parseFloat(style.get("border-" + edge) ?? style.get("border") ?? "0");
    box.set("height", Math.max(...heights) + padding.t + padding.b + border("top") + border("bottom") + "px");
  }
  return `<${tag}${hookAttrs({ tag, attrs })} style="${dom.styleText(box)}"></${tag}>`;
}

async function build() {
  const [mode, fixtureArg, benchArg, appArg, workArg, markedArg] = process.argv.slice(2);
  if (!["dev", "heldout", "control", "catalog-dev", "catalog-heldout"].includes(mode!) || !fixtureArg || !benchArg || !appArg || !workArg || (mode === "control" && !markedArg))
    throw new Error("usage: bench-raw.ts dev|heldout|control|catalog-dev|catalog-heldout <fixtures> <designbench> <bench-app> <work> [marked-serves]");
  const fixtures = resolve(fixtureArg), bench = resolve(benchArg), app = resolve(appArg), work = resolve(workArg);
  const control = mode === "control", catalogSet = mode!.startsWith("catalog-"), heldout = mode!.endsWith("heldout");
  const oldSet = heldout ? "bench-heldout" : "bench";
  const v2 = join(fixtures, "v2");
  const prefix = catalogSet ? "catalog-raw" : "bench-raw";
  const destination = control ? join(work, "served-scripts-off") : join(v2, prefix + (heldout ? "-heldout" : ""));
  const runs = new Map(catalogSet ? [] : [...read(join(bench, "RUNS.md")).matchAll(/^\|\s*(r\d+)\s*\|\s*`([0-9a-z]+)`/gm)].map(m => [m[1], m[2]]));
  const listFile = catalogSet ? join(CORPUS, heldout ? "heldout.txt" : "dev.txt") : join(fixtures, oldSet + ".txt");
  const list = read(listFile).trim().split(/\r?\n/);
  if (new Set(list).size !== (catalogSet ? 100 : heldout ? 27 : 24) || list.length !== new Set(list).size) throw new Error("unexpected screen count");
  const tmp = join(work, "tmp");
  mkdirSync(tmp, { recursive: true });
  process.env.TMPDIR = tmp;
  const lock = join(dirname(fixtures), "locks/full-run");
  await takeLock(lock, "R-b");
  let stage: string | undefined;
  try {
    if (existsSync(destination)) throw new Error(`output already exists: ${destination}`);
    await waitForCapacity();
    stage = mkdtempSync(join(dirname(destination), "." + basename(destination) + "-"));
    const makeCatalog = catalogSet ? catalogDocumentFactory(v2) : null;
    const cat = catalogSet ? null : await import(join(app, "src/catalog.ts"));
    const dom = catalogSet ? null : await import(join(app, "src/dom.ts"));
    const fonts = cat?.pageFaces().replace(/\/api\/font\?file=([^'")]+)/g, (_: string, name: string) => {
      if (!existsSync(join(v2, "fonts/bench", decodeURIComponent(name)))) throw new Error("missing bench font");
      return "../../fonts/bench/" + name;
    });
    const browser = await chromium.launch({ executablePath: CHROME, headless: true });
    let complete = 0;
    try {
      for (const entry of list) {
        const id = entry.replace(/\.html$/, "").replaceAll("/", "__");
        const out = join(stage, id);
        mkdirSync(out);
        let html: string;
        let hooks = 0;
        if (control) {
          html = join(resolve(markedArg!), entry);
        } else if (makeCatalog) {
          if (!/^ios\/(light|dark)\/[\w.-]+\.html$/.test(entry)) throw new Error("unexpected catalog input path");
          const doc = makeCatalog(read(join(CATALOG, entry)));
          html = join(out, "screen.html");
          writeFileSync(html, doc.html);
          hooks = doc.hooks;
        } else {
          const match = /^(r\d+)\/([\w-]+)\.html$/.exec(entry);
          if (!match || !SETS[oldSet]!.includes(match[1]!)) throw new Error("unexpected split or filename");
          const [, label, screen] = match, run = runs.get(label);
          if (!run) throw new Error("unmapped run");
          const runDir = join(bench, "runs", run);
          const raw = read(join(runDir, screen + ".raw.html"));
          const meta = json(join(runDir, "run.json"));
          const drawn = existsSync(join(runDir, "chrome.json")) ? json(join(runDir, "chrome.json")) : null;
          const catalog = cat.designCatalog(meta.system);
          const plan = meta.plan ?? meta.draft;
          const chrome = meta.system === "ios" ? cat.iosChrome(catalog, plan.app.tabs, meta.theme, meta.mode, plan.app.act, drawn) : cat.customChrome(catalog, drawn);
          const body = raw.replace(/<(status-bar|home-indicator|tab-bar|icon)\b[^>]*\/?>\s*(?:<\/\1>)?/gi, (whole, tag) => {
            hooks++;
            return standIn(tag, tagAttrs(whole.trimEnd()), cat.expandChrome(whole.trimEnd(), chrome), dom) + whole.slice(whole.trimEnd().length);
          });
          html = join(out, "screen.html");
          const css = "html,body{margin:0;padding:0;overflow:hidden;font-family:'SF Pro',system-ui,sans-serif}*{box-sizing:border-box;scrollbar-width:none}";
          // The fixed design frame in raw remains the root. The resolver applies SPEC's frame rule at each oracle width.
          writeFileSync(html, `<!doctype html><html><head><meta charset="utf-8"><style>${fonts}\n${css}</style></head><body><div id="h2f-board" style="width:390px;height:844px;display:flex;flex-direction:column;position:relative;overflow:clip">${body}</div></body></html>`);
        }
        if (!control && /<script[\s>]/i.test(read(html))) throw new Error("script in static source");
        const result = await resolvePage(browser, { html, out, widths, scriptsOff: true, check: true, pageId: id,
          siteRoot: control ? dirname(html) : v2, picsDir: join(v2, "pics"), fontsDir: join(v2, "fonts"), ...(control ? {} : { faces: [] }) });
        const pj = json(join(out, "page.json"));
        if (result.broken.length || result.notes.some(n => /not found:|font loaded but no file served|image left out/.test(n))) throw new Error("unresolved static asset");
        if (validatePage(pj).length || (!catalogSet && pj.frame !== pj.root.id)) throw new Error("invalid page or frame rule");
        let counted = 0;
        function count(node: any) {
          if (node.hook) {
            counted++;
            if (!control && node.children?.length) throw new Error("stand-in has children");
          }
          for (const child of node.children ?? []) if (child.id) count(child);
        }
        count(pj.root);
        if (!control && counted !== hooks) throw new Error("missing placeholder hook");
        for (const w of widths) {
          const frame = json(join(out, `boxes.chrome.${w}.json`)).boxes[pj.root.id];
          const shot = PNG.sync.read(readFileSync(join(out, `shot.chrome.${w}.png`)));
          if (!frame || (pj.frame && frame.join() !== [0,0,w,844].join()) || shot.width !== w || shot.height !== 844) throw new Error("invalid frame dimensions");
        }
        if (control) writeJson(join(out, "preview-mutations.json"), await previewChanges(browser, html));
        if (!control) {
          pj.source = join(destination, id, "screen.html");
          writeJson(join(out, "page.json"), pj);
        }
        writeJson(join(out, "oracle.json"), { widths, states: [], motion: [] });
        complete++;
      }
    } finally { await browser.close(); }
    renameSync(stage, destination);
    stage = undefined;
    console.log(`${mode}: ${complete}/${list.length} pages; ${complete * widths.length} validated pairs of boxes and screenshots; ${destination}`);
  } catch (error) {
    // Keep a failed build available for diagnosis, outside the published fixture namespace.
    if (stage && existsSync(stage)) renameSync(stage, join(work, basename(stage)));
    throw error;
  } finally { unlinkSync(join(lock, "owner.txt")); rmdirSync(lock); }
}

if (import.meta.main) await build();
