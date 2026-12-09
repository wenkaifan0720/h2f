#!/usr/bin/env bun
/**
 * C1 corpora: which tests, and why the rest are left out.
 *
 *   bun select.ts wpt   [--wpt <checkout>] [--out <corpora dir>]
 *   bun select.ts taffy [--repo <web_scrape>] [--rev 4bf98e164^] [--out <corpora dir>]
 *
 * wpt: every test file of the nine modules on disk (css-box, css-display, css-flexbox, css-grid, css-overflow,
 * css-position, css-sizing, css-text, CSS2: linebox, normal-flow, visudet, visuren), reference, support, resources,
 * tools and crashtests directories and reference/manual names not counted as tests. Each is a reftest (a
 * <link rel=match|mismatch>), a visual test (no harness, no reference), or left out for the first reason that holds:
 *   manual, crashtest (a -crash name outside crashtests/), print/paged, testharness.js (check-layout-th.js too: its pages are scripts that assert), reftest-wait (the
 *   resolver captures at load and cannot wait for the class to go), testdriver (needs input), subframe
 *   (iframe/object/embed/frameset: one document per page), animation/transition (a capture at load is a moment of it).
 * Reasons and rules are those of the w2f scorecard's select.py (tools/wpt, d0cf7b5be) but for two: check-layout
 * pages, which it took, are testharness pages here (the lead's brief), and pages with :hover/:focus rules or other
 * scripts are kept (a static capture draws them as they load; "scripted" marks the second).
 *
 * taffy: the 1,538 pages deleted from the w2f tree on 10-19, from git (<rev>:fixtures/taffy), with Taffy's MIT
 * license, the import README and the Ahem file they load.
 *
 * Both: a split by a fixed hash, sha1("<corpus>:<path>"), first hex digit 0-7 dev (fix from), 8-f heldout (numbers
 * only). Writes <out>/<corpus>.json: the rules, the counts and every test with its id, kind, group and split.
 */
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative } from "node:path";

const args = process.argv.slice(2);
const flag = (k: string, d?: string) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const OUT = flag("--out", process.env.H2F_CORPORA ?? "scratch/I/corpora")!;
const split = (corpus: string, path: string) => (parseInt(createHash("sha1").update(corpus + ":" + path).digest("hex")[0]!, 16) < 8 ? "dev" : "heldout");

export const MODULES = ["css-box", "css-display", "css-flexbox", "css-grid", "css-overflow", "css-position", "css-sizing", "css-text", "CSS2"];
/** C3's paint corpus (wptpaint): module name and its folder in the checkout. Same rules and split as wpt. */
export const PAINT_MODULES: Array<[string, string]> = [
  ["css-backgrounds", "css/css-backgrounds"], ["css-color", "css/css-color"], ["css-images", "css/css-images"],
  ["css-transforms", "css/css-transforms"], ["filter-effects", "css/filter-effects"], ["css-masking", "css/css-masking"],
  ["compositing", "css/compositing"], ["css-text-decor", "css/css-text-decor"], ["html-rendering", "html/rendering"],
];
const NOT_TESTS = new Set(["reference", "support", "resources", "tools", "crashtests"]);

function walk(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) { if (!NOT_TESTS.has(name)) walk(p, out); }
    else if (/\.(html|htm|xht|xhtml)$/i.test(name)) out.push(p);
  }
  return out;
}

export function classify(text: string, path: string): { kind?: "reftest" | "visual"; why?: string; scripted?: boolean } {
  const low = text.toLowerCase();
  const name = path.split("/").pop()!.toLowerCase();
  if (name.includes("-manual")) return { why: "manual" };
  if (/-crash\b/.test(name)) return { why: "crashtest" };
  if (name.includes("print") || name.includes("paged") || low.includes("@page") || /@media\s+print/.test(low)) return { why: "print/paged" };
  const scripts = [...text.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)];
  if (scripts.some((m) => /\bsrc\s*=\s*["']?[^"'\s>]*(testharness|check-layout-th)\.js/i.test(m[1]!))) return { why: "testharness.js" };
  if (/\breftest-wait\b/.test(low)) return { why: "reftest-wait" };
  if (low.includes("testdriver")) return { why: "testdriver" };
  if (/<(iframe|object|embed|frameset)\b/.test(low)) return { why: "subframe" };
  if (/@keyframes|\banimation(-name)?\s*:|\btransition(-property)?\s*:/.test(low)) return { why: "animation/transition" };
  const scripted = scripts.length > 0 || /\son(load|resize)\s*=/i.test(text);
  if (/<link\b[^>]*\brel\s*=\s*["']?(match|mismatch)\b/i.test(text)) return { kind: "reftest", scripted };
  return { kind: "visual", scripted };
}

/** A test's feature group: its subdirectory inside the module, else the leading words of its name. */
export function groupOf(module: string, rel: string): string {
  const parts = rel.split("/");
  if (parts.length > 1) return module + "/" + parts.slice(0, -1).join("/");
  const words = parts[0]!.replace(/\.(html|htm|xht|xhtml)$/i, "").split(/[-_.]/).filter((w) => w && !/\d/.test(w));
  return module + "/" + (words.slice(0, 2).join("-") || "misc");
}

const idOf = (rel: string) => rel.replace(/\.(html|htm|xht|xhtml)$/i, "").replace(/[^A-Za-z0-9_.-]+/g, "__");

function wpt(name = "wpt", modules: Array<[string, string]> = MODULES.map((m) => [m, "css/" + m])) {
  const W = flag("--wpt", process.env.H2F_WPT ?? "")!;
  const commit = execFileSync("git", ["-C", W, "rev-parse", "HEAD"], { encoding: "utf8" }).trim();
  const counts: Record<string, { files: number; reftest: number; visual: number; scripted: number; excluded: Record<string, number> }> = {};
  const tests: Array<{ module: string; path: string; id: string; kind: string; scripted?: true; group: string; split: string }> = [];
  for (const [m, folder] of modules) {
    const c = (counts[m] = { files: 0, reftest: 0, visual: 0, scripted: 0, excluded: {} as Record<string, number> });
    for (const file of walk(join(W, folder)).sort()) {
      const path = relative(W, file);
      const rel = path.slice((folder + "/").length);
      const name = rel.split("/").pop()!.toLowerCase();
      if (/-(ref|notref)\d*\.|-ref\d*\./.test(name) || name.startsWith("ref-")) continue; // references are not tests
      c.files++;
      const r = classify(readFileSync(file, "latin1"), path);
      if (!r.kind) { c.excluded[r.why!] = (c.excluded[r.why!] ?? 0) + 1; continue; }
      c[r.kind]++;
      if (r.scripted) c.scripted++;
      tests.push({ module: m, path, id: idOf(rel), kind: r.kind, ...(r.scripted ? { scripted: true as const } : {}), group: groupOf(m, rel), split: split("wpt", path) });
    }
  }
  // the w2f scorecard's 2,511 (tools/wpt/manifest.json at d0cf7b5be): how many of them are here
  let old: { tests: Array<{ path: string; kind: string }> } | null = null;
  try { if (process.env.H2F_WPT_REPO) old = JSON.parse(execFileSync("git", ["-C", process.env.H2F_WPT_REPO, "show", "d0cf7b5be:tools/wpt/manifest.json"], { encoding: "utf8", maxBuffer: 1 << 26 })); } catch {}
  const here = new Set(tests.map((t) => t.path));
  const oldIn = old ? old.tests.filter((t) => t.path.startsWith("css/") && MODULES.some((m) => t.path.startsWith("css/" + m + "/"))) : [];
  const total = Object.values(counts).reduce((a, c) => ({ files: a.files + c.files, taken: a.taken + c.reftest + c.visual }), { files: 0, taken: 0 });
  const excluded: Record<string, number> = {};
  for (const c of Object.values(counts)) for (const [k, n] of Object.entries(c.excluded)) excluded[k] = (excluded[k] ?? 0) + n;
  const out = {
    corpus: name, checkout: W, commit, viewport: { width: 800, height: 600 }, modules: modules.map(([m, f]) => m + ": " + f),
    rules: "select.ts classify(): reftests and visual tests; left out: manual, crashtest, print/paged, testharness.js (with check-layout-th.js), reftest-wait, testdriver, subframe, animation/transition. Split: sha1('wpt:<path>')[0] < 8 dev.",
    totals: { ...total, excluded, dev: tests.filter((t) => t.split === "dev").length, heldout: tests.filter((t) => t.split === "heldout").length },
    old: old ? { manifest: "web_scrape d0cf7b5be tools/wpt/manifest.json", tests: old.tests.length, inTheseModules: oldIn.length, taken: oldIn.filter((t) => here.has(t.path)).length, oldCheckLayout: oldIn.filter((t) => t.kind === "checklayout").length } : null,
    counts, tests,
  };
  mkdirSync(OUT, { recursive: true });
  writeFileSync(join(OUT, name + ".json"), JSON.stringify(out, null, 1) + "\n");
  console.log(JSON.stringify({ totals: out.totals, old: out.old, counts }, null, 1));
}

function taffy() {
  const repo = flag("--repo", process.env.H2F_WPT_REPO ?? "")!;
  const rev = flag("--rev", "4bf98e164^")!;
  const dir = join(OUT, "taffy");
  mkdirSync(dir, { recursive: true });
  // git archive: the files as they were, binary safe (Ahem.ttf)
  execFileSync("sh", ["-c", 'git -C "$0" archive "$1" fixtures/taffy | tar -x -C "$2" --strip-components=2', repo, rev, dir]);
  const pages = readdirSync(dir).filter((f) => f.endsWith(".html")).sort();
  const tests = pages.map((f) => {
    const id = f.replace(/\.html$/, "");
    const words = id.split("_");
    const text = readFileSync(join(dir, f), "utf8");
    const w = /id="test-root" style="[^"]*?(?:^|[;"\s])width:\s*([\d.]+)px/.exec(text)?.[1];
    return { path: f, id, family: words[0]!, group: words.slice(0, 2).join("_"), rootWidth: w ? Number(w) : null, split: split("taffy", f) };
  });
  const families: Record<string, number> = {};
  for (const t of tests) families[t.family] = (families[t.family] ?? 0) + 1;
  const out = {
    corpus: "taffy", source: repo + " " + rev + ":fixtures/taffy", license: "MIT (LICENSE-taffy)", dir,
    rules: "every page; viewport 800 wide (the root keeps its own declared size; " + tests.filter((t) => (t.rootWidth ?? 0) > 800).length + " roots wider than 800). Split: sha1('taffy:<file>')[0] < 8 dev.",
    totals: { pages: tests.length, families, dev: tests.filter((t) => t.split === "dev").length, heldout: tests.filter((t) => t.split === "heldout").length, rootWidthAuto: tests.filter((t) => t.rootWidth == null).length },
    tests,
  };
  writeFileSync(join(OUT, "taffy.json"), JSON.stringify(out, null, 1) + "\n");
  console.log(JSON.stringify(out.totals, null, 1), out.rules);
}

if (import.meta.main) {
  if (args[0] === "wpt") wpt();
  else if (args[0] === "wptpaint") wpt("wptpaint", PAINT_MODULES);
  else if (args[0] === "taffy") taffy();
  else { console.error("usage: bun select.ts wpt|taffy [...]"); process.exit(64); }
}
