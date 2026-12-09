#!/usr/bin/env bun
/**
 * C1: document.compatMode of every corpus page, read from Chrome (one headless browser, scripts off), so the work
 * lists can put causes that only quirks-mode pages have last (real inputs always have a doctype).
 *
 *   bun compat.ts                        # I/corpora/compat.json: {"wpt:<path>" | "taffy:<path>": "CSS1Compat" | "BackCompat"}
 *
 * Pages load from file:// (an .xht/.xhtml as XML, so never quirks), DOMContentLoaded or 5 s, whichever is first.
 */
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { execFileSync } from "node:child_process";
import { chromium } from "../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../resolver/src/paths.ts";

const I = process.env.H2F_CONFORMANCE_DIR ?? "scratch/I";
const room = () => {
  const df = execFileSync("df", ["-k", "/"]).toString().trim().split("\n").pop()!.split(/\s+/);
  const gb = Number(df[3]) / 1024 / 1024;
  const mem = Number(/free percentage: (\d+)/.exec(execFileSync("memory_pressure").toString())?.[1] ?? 0);
  const load = Number(/load averages?:\s*([\d.]+)/.exec(execFileSync("uptime").toString())?.[1] ?? 0);
  return gb >= 5 && mem >= 25 && load < 60;
};
while (!room()) await new Promise((r) => setTimeout(r, 30000));
const wpt = JSON.parse(readFileSync(join(I, "corpora/wpt.json"), "utf8"));
const taffy = JSON.parse(readFileSync(join(I, "corpora/taffy.json"), "utf8"));
const pages = [
  ...wpt.tests.map((t: any) => ["wpt:" + t.path, join(wpt.checkout, t.path)]),
  ...taffy.tests.map((t: any) => ["taffy:" + t.path, join(taffy.dir, t.path)]),
];
const out: Record<string, string> = {};
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 800, height: 600 } });
const page = await context.newPage();
const t0 = Date.now();
let n = 0;
for (const [key, file] of pages) {
  try {
    await page.goto("file://" + file, { waitUntil: "domcontentloaded", timeout: 5000 }).catch(() => {});
    out[key] = await page.evaluate(() => document.compatMode);
  } catch (e) { out[key] = "error: " + String(e).slice(0, 80); }
  if (++n % 1000 === 0) console.log(n + "/" + pages.length + " " + Math.round((Date.now() - t0) / 1000) + " s");
}
await Promise.race([browser.close().catch(() => {}), new Promise((r) => setTimeout(r, 5000))]);
try { execFileSync("pkill", ["-9", "-P", String(process.pid)]); } catch {}
writeFileSync(join(I, "corpora/compat.json"), JSON.stringify(out, null, 0) + "\n");
const tally: Record<string, number> = {};
for (const [k, v] of Object.entries(out)) { const t = k.split(":")[0] + " " + (v.startsWith("error") ? "error" : v); tally[t] = (tally[t] ?? 0) + 1; }
console.log(JSON.stringify({ pages: pages.length, seconds: Math.round((Date.now() - t0) / 1000), tally }));
process.exit(0);
