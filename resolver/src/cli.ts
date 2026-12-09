#!/usr/bin/env bun
/**
 * h2f resolver.
 *
 *   bun src/cli.ts resolve <page.html> --out <page folder> [--widths 375,390,430] [--scripts-off]
 *   bun src/cli.ts batch --list <dev.txt> --set <dev|heldout> [--fixtures <root>] [--widths …] [--from N] [--limit N]
 *                        [--root <dir>] [--no-ranges] [--no-range-text] [--check] [--computed <dir>] [--states]
 *                        [--net] [--offline] [--clock <local time>] [--freeze] [--page-timeout <s>] [--v21]
 *
 * batch reads page paths one per line, relative to --root (default: the catalog, corpus/packages/design_catalog/catalog),
 * and writes each page into <fixtures>/<set>/<page-id>/, the pictures it shows into <fixtures>/pics/, Google Fonts and
 * page font files into <fixtures>/fonts/. A page under a folder named `site` is served with that folder as "/".
 * Page id: the path, /index.html and .html dropped, / → __. One headless Chromium for the whole run, closed at the end.
 * It waits while memory_pressure reports under 15% free. Media ranges are resolved unless --no-ranges; --check runs the
 * cascade check (winners against Chrome's computed values) and logs it.
 * (M4) For pages an agent wrote freely: --net fetches other hosts' resources (CDN CSS, JS, fonts) once into the page
 * folder's net/ and serves them from there (a rerun needs no network; --offline insists); --clock fixes the page's
 * Date at that local time; --freeze waits for the network to go idle and the stylesheets and DOM to settle (a Tailwind CDN
 * page builds its CSS at run time), then stops the page's own scripts before anything is read. --page-timeout gives a
 * page up after that many seconds (logged as failed, not retried) and goes on with a fresh Chrome. H2F_TRACE=1 prints
 * the time of each step (and of each states phase) to stderr.
 * (v2.1) --v21: page.json only, in a page folder resolved before (same flags as then): the base tree built again and
 * class/colspan/rowspan/open, vars and the system faces merged into its page.json (written atomically); the oracle and
 * every other file stay as they are. The log line counts what was added and any drift from the base build.
 * --scripts-off disables document scripts before navigation for a base static capture.
 * (M5) --viewport WxH (resolve and batch): the browser's viewport, every width's height, the shot clip, the boxes'
 * height, page.json's viewport and the base width (default 390x844; WPT runs at 800x600). An .xht/.xhtml page is served
 * as application/xhtml+xml (parsed as XML; what the resolver adds is well-formed); one Chrome cannot parse fails.
 * (M5, FORMAT v2.4) lengths in px (but %, viewport and container units); every image (img src, url() in style values) a
 * picture:h2f-<hash> with its file in <fixtures>/pics/; @import'ed font faces kept; --page-timeout also closes the page's
 * own browser context (no page hangs the resolver).
 * (M5) every page.json gets sourceBytes {html, css, svg} (FORMAT v2.3). --bytes-only merges just that into a page folder
 * resolved before (same flags as then; the elements checked). --page-only writes page.json again (base, ranges,
 * states; atomically) and leaves the oracle as it is: the elements and state keys must equal its page.json and
 * oracle.json, or nothing is written. --sweep-only and --v21 merge sourceBytes too.
 * (M5) --sweep 320:1920:20 (from:to:step, or a list): the base page's boxes at each sweep width, no shots, into
 * boxes.chrome.sweep.json ({widths, height, boxes: {"<w>": {id: [x,y,w,h]}}}; the frame rule as at --widths).
 * --sweep-only: only that, in a page folder resolved before (same flags as then; the page's elements must match its
 * page.json; nothing else is written).
 */
import { beat, progress } from "./progress.ts";
import { spawnSync } from "node:child_process";
import { appendFileSync, readFileSync } from "node:fs";
import { dirname, join, resolve as resolvePath } from "node:path";
import { chromium } from "playwright-core";
import { loadFaces } from "./fontmap.ts";
import { CATALOG, CHROME, FIXTURES } from "./paths.ts";
import { pageIdOf, resolvePage } from "./resolve.ts";
import { sweepWidths } from "./sweep.ts";

function flag(args: string[], name: string, fallback?: string): string | undefined {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : fallback;
}
/** (M5) --viewport 800x600: the viewport and base width (default 390x844) */
function viewportOf(s: string | undefined): { width: number; height: number } | undefined {
  if (!s) return undefined;
  const m = /^(\d+)x(\d+)$/.exec(s);
  if (!m || !(Number(m[1]) > 0) || !(Number(m[2]) > 0)) throw new Error("--viewport WxH, e.g. 800x600");
  return { width: Number(m[1]), height: Number(m[2]) };
}
const widthsOf = (s: string | undefined) => (s ?? "375,390,430").split(",").map((w) => Number.parseInt(w, 10)).filter((w) => w > 0);

function memFree(): number {
  const out = spawnSync("memory_pressure", [], { encoding: "utf8" }).stdout ?? "";
  const m = /free percentage:\s*(\d+)%/.exec(out);
  return m ? Number(m[1]) : 100;
}

async function main() {
  const [cmd, ...args] = process.argv.slice(2);
  const widths = widthsOf(flag(args, "--widths"));
  let browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    if (cmd === "resolve") {
      const html = args.find((a, i) => !a.startsWith("--") && !(i > 0 && args[i - 1]!.startsWith("--")));
      const out = flag(args, "--out");
      if (!html || !out) throw new Error("usage: resolve <page.html> --out <dir> [--widths 375,390,430]");
      const r = await resolvePage(browser, { html, out: resolvePath(out), widths, scriptsOff: args.includes("--scripts-off"), ranges: !args.includes("--no-ranges"), check: args.includes("--check"), states: args.includes("--states"), rangeText: !args.includes("--no-range-text"), siteRoot: flag(args, "--site-root"), viewport: viewportOf(flag(args, "--viewport")) });
      console.log(JSON.stringify(r));
    } else if (cmd === "batch") {
      const list = flag(args, "--list");
      const set = flag(args, "--set");
      if (!list || !set) throw new Error("usage: batch --list <file> --set <name>");
      const root = resolvePath(flag(args, "--fixtures", FIXTURES)!);
      const from = Number(flag(args, "--from", "0"));
      const limit = Number(flag(args, "--limit", "100000"));
      const pages = readFileSync(list, "utf8").split("\n").map((l) => l.trim()).filter(Boolean).slice(from, from + limit);
      const faces = loadFaces();
      const listRoot = resolvePath(flag(args, "--root", CATALOG)!);
      const catalog = listRoot === resolvePath(CATALOG);
      const log = join(root, set, "resolve.log.jsonl");
      let ok = 0;
      const failed: string[] = [];
      for (const rel of pages) {
        while (memFree() < 15) {
          console.error("memory under 15% free: waiting");
          await new Promise((r) => setTimeout(r, 30000));
        }
        const html = join(listRoot, rel);
        const id = catalog ? pageIdOf(html) : rel.replace(/\/index\.html$/, "").replace(/\.html$/, "").split("/").join("__");
        const site = rel.indexOf("/site/");
        const siteRoot = catalog ? undefined : site >= 0 ? join(listRoot, rel.slice(0, site + 5)) : dirname(html);
        try {
          const opt = {
            html, out: join(root, set, id), widths, faces, picsDir: join(root, "pics"), fontsDir: join(root, "fonts"), pageId: id, siteRoot,
            ranges: !args.includes("--no-ranges"), check: args.includes("--check"), states: args.includes("--states"), rangeText: !args.includes("--no-range-text"),
            computedDir: flag(args, "--computed"),
            net: args.includes("--net"), offline: args.includes("--offline"), clock: flag(args, "--clock"), freeze: args.includes("--freeze"), scriptsOff: args.includes("--scripts-off"),
            upgrade: args.includes("--v21"),
            sweep: sweepWidths(flag(args, "--sweep")), sweepOnly: args.includes("--sweep-only"), viewport: viewportOf(flag(args, "--viewport")),
            bytesOnly: args.includes("--bytes-only"), pageOnly: args.includes("--page-only"), openersOnly: args.includes("--openers-only"),
            ...(flag(args, "--page-timeout") ? { timeoutS: Number(flag(args, "--page-timeout")) } : {}),
          };
          // (M4) --page-timeout <s>: a page still resolving then is given up (its Chrome closed, a fresh one for the next).
          // (M5) the resolver closes its own context at that time; this race is the backstop, 15 s later
          const limitMs = Number(flag(args, "--page-timeout", "0")) * 1000 + (flag(args, "--page-timeout") ? 15000 : 0);
          // (M6) --idle-timeout <s> (300 by default): a page with no progress for that long (no step begun, no frame
          // written) is given up like a page timeout, with the step it stopped in
          const idleMs = Number(flag(args, "--idle-timeout", "300")) * 1000;
          const once = async () => {
            let timer: ReturnType<typeof setTimeout> | undefined;
            let watch: ReturnType<typeof setInterval> | undefined;
            const late = new Promise<never>((_, no) => {
              if (limitMs) timer = setTimeout(() => no(new Error(`page timeout after ${limitMs / 1000} s at "${progress.step}"`)), limitMs);
              beat("start");
              if (idleMs) watch = setInterval(() => {
                if (Date.now() - progress.at > idleMs) no(new Error(`idle timeout: no progress for ${idleMs / 1000} s at "${progress.step}"`));
              }, 10000);
            });
            try {
              return await Promise.race([resolvePage(browser, opt), late]);
            } catch (e) {
              // a stall (no progress, nothing running) gets a fresh Chrome and one more try, below; a page timeout none
              if (String(e).includes("page timeout") || String(e).includes("idle timeout")) {
                await browser.close().catch(() => {});
                browser = await chromium.launch({ executablePath: CHROME, headless: true });
              }
              throw e;
            } finally {
              clearTimeout(timer);
              clearInterval(watch);
            }
          };
          let r;
          try {
            r = await once();
          } catch (e) {
            if (String(e).includes("page timeout")) throw e;
            // once more, for a timeout under machine load
            console.log(`retry ${id}: ${String(e).split("\n")[0]}`);
            r = await once();
          }
          ok++;
          appendFileSync(log, JSON.stringify({ ...r, at: new Date().toISOString() }) + "\n");
          console.log(`ok ${id} ${r.elements} el ${r.ms} ms${r.ranges && r.ranges.list.length > 1 ? " ranges:" + r.ranges.list.length + "/" + r.ranges.elementsWithRanges + "el" : ""}${r.check ? " check:" + r.check.mismatch.length : ""}${r.states ? " states:" + r.states.keys + " motion:" + r.states.motion + " frames:" + r.states.frames + (r.states.linked ? " linked:" + r.states.linked : "") : ""}${r.net ? " net:" + r.net.fetched + "+" + r.net.cached + (r.net.failed ? "!" + r.net.failed : "") : ""}${r.idle ? " settle:" + r.idle.settledMs + "ms" + (r.idle.networkIdle ? "" : " not-idle") + (r.idle.stillChanging ? " still-changing" : "") + (r.idle.timersPending ? " timers:" + r.idle.timersPending : "") : ""}${r.wideWs ? " ws:" + r.wideWs : ""}${r.widthTransitions ? " wt:" + Object.entries(r.widthTransitions).map(([w, n]) => w + "=" + n).join(",") : ""}${r.upgrade ? " v21:" + Object.entries(r.upgrade).filter(([, n]) => n).map(([k, n]) => k + "=" + n).join(",") : ""}${r.sweep ? " sweep:" + r.sweep.widths + "w/" + r.sweep.ms + "ms" : ""}${r.sourceBytes ? " bytes:" + r.sourceBytes.html + "/" + r.sourceBytes.css + "/" + r.sourceBytes.svg : ""}${r.notes.length ? " notes:" + r.notes.length : ""}${r.broken.length ? " broken:" + r.broken.join(",") : ""}`);
        } catch (e) {
          failed.push(id);
          appendFileSync(log, JSON.stringify({ pageId: id, error: String(e), at: new Date().toISOString() }) + "\n");
          console.log(`FAIL ${id}: ${e}`);
        }
      }
      console.log(`done: ${ok}/${pages.length} ok${failed.length ? ", failed: " + failed.join(" ") : ""}`);
      if (failed.length) process.exitCode = 1;
    } else {
      throw new Error("commands: resolve, batch");
    }
  } finally {
    await browser.close();
  }
}

await main();
