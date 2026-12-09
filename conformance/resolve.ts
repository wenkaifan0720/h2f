#!/usr/bin/env bun
/**
 * C1 resolve: corpus pages through lane R's resolver (one Chrome, pages in turn) into
 * fixtures/v2/wpt/<module>/<id>/ and fixtures/v2/taffy/<id>/: page.json, boxes.chrome.<w>.json, shot.chrome.<w>.png.
 *
 *   bun resolve.ts --corpus wpt|wptpaint|taffy [--split dev|heldout] [--module css-grid] [--from N] [--limit N] [--ids a,b]
 *       [--force] [--page-timeout 60] [--log <jsonl>]
 *
 * Width 800, ranges on, no states. --viewport 800x600 (WPT's reftest size; the resolver's own default is 390x844).
 * WPT pages are served from the checkout (an .xht as XHTML), or with --site from site.ts's copy (the first run's
 * workaround, an XHTML test as HTML). WPT pages are served from the checkout's root (their /fonts/ahem.css, /css/support/… resolve), Taffy's
 * from their folder. A page already resolved is skipped unless --force. Before every 25 pages: / has 5 GB free and
 * memory_pressure 25 % free, else it waits.
 */
import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { chromium } from "../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../resolver/src/paths.ts";
import { resolvePage } from "../resolver/src/resolve.ts";

const args = process.argv.slice(2);
const flag = (k: string, d?: string) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const corpus = flag("--corpus")!;
const CORPORA = process.env.H2F_CORPORA ?? "scratch/I/corpora";
const FIX = process.env.H2F_FIXTURES ?? "scratch/fixtures/v2";
const W = 800;
/** --site <dir> (the first run's workaround, before the resolver served XHTML): site.ts's copy, an XHTML test as its
 * HTML version; else the checkout itself, .xht served as XHTML */
const SITE = flag("--site");
/** --viewport WxH: the resolver's viewport (WPT reftests: 800x600); without it the resolver's 390x844 base, 844 tall */
const VP = flag("--viewport")?.split("x").map(Number);
const list = JSON.parse(readFileSync(join(CORPORA, corpus + ".json"), "utf8"));
const ids = flag("--ids")?.split(",");
let tests: any[] = list.tests.filter((t: any) => (!flag("--split") || t.split === flag("--split")) && (!flag("--module") || t.module === flag("--module")) && (!ids || ids.includes(t.id)));
tests = tests.slice(Number(flag("--from", "0")), Number(flag("--from", "0")) + Number(flag("--limit", "100000")));
const log = flag("--log", join(process.env.H2F_CONFORMANCE_DIR ?? "scratch/I", "runs", corpus, "resolve.jsonl"))!;
mkdirSync(join(log, ".."), { recursive: true });
const limitMs = Number(flag("--page-timeout", "60")) * 1000;

export function roomOk(): { ok: boolean; diskGb: number; memFree: number; load: number } {
  const df = execFileSync("df", ["-k", "/"], { encoding: "utf8" }).trim().split("\n").pop()!.split(/\s+/);
  const diskGb = Number(df[3]) / 1024 / 1024;
  const mp = execFileSync("memory_pressure", [], { encoding: "utf8" });
  const memFree = Number(/free percentage:\s*(\d+)%/.exec(mp)?.[1] ?? 100);
  const load = Number(/load averages?:\s*([\d.]+)/.exec(execFileSync("uptime", [], { encoding: "utf8" }))?.[1] ?? 0);
  return { ok: diskGb >= 5 && memFree >= 25 && load < 60, diskGb, memFree, load };
}

const outOf = (t: any) => (corpus.startsWith("wpt") ? join(FIX, "wpt", t.module, t.id) : join(FIX, "taffy", t.id));
const shared = corpus.startsWith("wpt") ? join(FIX, "wpt", "_shared") : join(FIX, "taffy", "_shared");
// a Chrome that hangs (a page in a loop: css-position multicol vertical static-position) is killed, not awaited: its
// processes are this process's children (Playwright's connect to a launched server does not work under Bun)
const launch = () => chromium.launch({ executablePath: CHROME, headless: true });
const killChildren = () => { try { execFileSync("pkill", ["-9", "-P", String(process.pid)]); } catch {} };
const relaunch = async () => {
  await Promise.race([browser.close().catch(() => {}), new Promise((r) => setTimeout(r, 5000))]);
  killChildren();
  browser = await launch();
};
let browser = await launch();
let ok = 0, fail = 0, skipped = 0;
const t0 = Date.now();
try {
  for (let i = 0; i < tests.length; i++) {
    const t = tests[i];
    if (i % 25 === 0) {
      for (let r = roomOk(); !r.ok; r = roomOk()) {
        console.error("waiting: disk " + r.diskGb.toFixed(1) + " GB, memory " + r.memFree + "% free, load " + r.load);
        await new Promise((res) => setTimeout(res, 30000));
      }
    }
    const out = outOf(t);
    if (!args.includes("--force") && existsSync(join(out, "page.json")) && existsSync(join(out, "boxes.chrome." + W + ".json"))) { skipped++; continue; }
    const html = corpus.startsWith("wpt") ? (SITE ? join(SITE, t.path + (/\.(xht|xhtml)$/i.test(t.path) ? ".html" : "")) : join(list.checkout, t.path)) : join(list.dir, t.path);
    const siteRoot = corpus.startsWith("wpt") ? SITE ?? list.checkout : list.dir;
    const opt = { html, out, widths: [W], siteRoot, picsDir: join(shared, "pics"), fontsDir: join(shared, "fonts"), pageId: t.id, ...(VP ? { viewport: { width: VP[0]!, height: VP[1]! } } : {}),
      // the resolver's own cap a little under this race, so a page given up on does not keep Chrome busy
      timeoutS: Math.max(5, limitMs / 1000 - 5), ranges: true, rangeText: true, check: false, states: false };
    const ts = Date.now();
    let timer: any;
    try {
      const late = new Promise<never>((_, no) => { timer = setTimeout(() => no(new Error("page timeout after " + limitMs / 1000 + " s")), limitMs); });
      const r: any = await Promise.race([resolvePage(browser, opt as any), late]);
      ok++;
      appendFileSync(log, JSON.stringify({ id: t.id, module: t.module, ok: true, ms: Date.now() - ts, elements: r.elements, fonts: r.fonts, broken: r.broken, notes: r.notes?.slice(0, 5), ranges: r.ranges?.list?.length ?? 0, at: new Date().toISOString() }) + "\n");
    } catch (e) {
      fail++;
      appendFileSync(log, JSON.stringify({ id: t.id, module: t.module, ok: false, ms: Date.now() - ts, error: String(e).split("\n").slice(0, 3).join(" ").slice(0, 600), at: new Date().toISOString() }) + "\n");
      if (/page timeout|closed|crashed|Timeout/i.test(String(e))) await relaunch();
    } finally {
      clearTimeout(timer);
    }
    if ((ok + fail) % 25 === 0) console.log((ok + fail) + "/" + tests.length + " ok " + ok + " fail " + fail + " " + Math.round((Date.now() - t0) / 1000) + " s");
  }
} finally {
  await Promise.race([browser.close().catch(() => {}), new Promise((r) => setTimeout(r, 5000))]);
  killChildren();
}
console.log("done " + corpus + ": " + ok + " ok, " + fail + " failed, " + skipped + " skipped of " + tests.length + " in " + Math.round((Date.now() - t0) / 1000) + " s");
// a Chrome killed after a hang leaves its pipe open: the run is over, so is the process
process.exit(0);
