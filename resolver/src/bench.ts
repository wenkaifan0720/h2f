#!/usr/bin/env bun
/**
 * h2f bench (M5): the design bench's screens as h2f fixtures (FORMAT v2.2: hook, darkSource).
 *
 *   bun src/bench.ts prepare --app <apps/design_bench> --bench <designbench dir> --work <dir> --fixtures <fixtures/v2>
 *                            --pool <fixtures/pics>
 *     For each run and screen, the page the bench serves (GET /api/runs/<id>/screen/<screen>: its own screenDocument and
 *     sanitizedPage, imported from the bench's worktree, never edited) three ways:
 *       plain   from a copy of the run folders: checked byte-equal to designbench/served
 *       marked  from a copy whose raw.html has a numbered comment before each placeholder the bench expands (status-bar,
 *               tab-bar, home-indicator, icon) and before each region its shell made of the screen tags (the root div:
 *               screen; Head: screen-head; Content: screen-body; Dock: screen-dock; Layer: screen-layer). After the
 *               bench has served it, each comment becomes data-h2f-hook="<tag>" and data-h2f-hook-attrs='<JSON>' on the
 *               first element after it (the expanded
 *               root; before the bench's sanitizer, which drops comments and passes data-*), which the resolver reads as
 *               page.json's hook. Checked: the marked page without data-h2f-hook is
 *               the plain page, byte for byte.
 *       dark    for a light run, the dark serve (?mode=dark), marked the same way
 *     A picture: is page.json's picture:<id> already (the resolver reads /api/runs/<run>/pictures/<id> back as it), so
 *     it needs no mark. The bench's fonts (/api/font?file=) are copied to <fixtures>/fonts/bench; each picture id gets a
 *     stand-in from the pool, chosen by hash, copied as <fixtures>/pics/<id>.jpg and <pool>/<id>.jpg; each page gets a
 *     <page>.host.json for the resolver (board, routes, darkSource).
 *     Writes <work>/{pages,plain,dark,dark-plain}/<r>/<screen>.html, <work>/lists/*.txt and <work>/prepare.json.
 *   bun src/bench.ts merge-dark <light page folder> <dark page folder> <darkSource>
 *     The dark rendering's differences as scheme:dark entries of the light page.json (style, text, svg: the states pass's
 *     own diff), its frames as the @scheme_dark oracle, darkSource set. Exit 2 (nothing written) when the element trees
 *     differ.
 *   bun src/bench.ts merge-set <light set folder> <dark set folder> <dark pages folder> <list>
 *     merge-dark for each page of the list (r1/today.html: page r1__today, darkSource <dark pages>/r1/today.html); counts.
 *   bun src/bench.ts compare <folder a> <folder b>
 *     The served-against-marked check over two resolved sets: page.json equal without hook and source, oracle.json and
 *     every boxes.chrome.* byte-equal, every shot.chrome.* equal within Chrome's run-to-run noise (no channel off by
 *     more than NOISE; two runs of the same page differ that much on a few anti-aliased pixels), the noise counted.
 */
import { copyFileSync, cpSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { createHash } from "node:crypto";
import { PNG } from "pngjs";
import { diffStyle, diffText } from "./states.ts";
import { writeAtomic } from "./resolve.ts";

const args = process.argv.slice(2);
const flag = (name: string) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const need = (name: string) => {
  const v = flag(name);
  if (!v) throw new Error("missing " + name);
  return resolve(v);
};

type Hook = { tag: string; attrs: Record<string, string> };
export const SETS: Record<string, string[]> = { bench: ["r1", "r3", "r5", "r7"], "bench-heldout": ["r2", "r4", "r6", "r8"] };
const PLACEHOLDERS = ["status-bar", "tab-bar", "home-indicator", "icon"];
const REGIONS: Record<string, string> = { Head: "screen-head", Content: "screen-body", Layer: "screen-layer" };
const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]);

/** a tag's attributes (a bare one: "") */
export function tagAttrs(tag: string): Record<string, string> {
  const out: Record<string, string> = {};
  const body = tag.replace(/<\/[^>]+>$/, "").replace(/^<[a-zA-Z][\w:-]*/, "").replace(/\/?>$/, "");
  for (const m of body.matchAll(/([^\s"'=<>\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g)) out[m[1]!.toLowerCase()] = m[2] ?? m[3] ?? m[4] ?? "";
  return out;
}

/** the written screen's region tags in order, their attributes (style left out) */
function writtenRegions(written: string): Record<string, Record<string, string>[]> {
  const out: Record<string, Record<string, string>[]> = {};
  for (const m of written.matchAll(/<(screen(?:-head|-body|-dock|-layer)?)\b(?:[^>"']|"[^"]*"|'[^']*')*>/g)) {
    const a = tagAttrs(m[0]);
    // style and class (the written shorthand's) are the raw.html's inline styles by now
    delete a.style;
    delete a.class;
    (out[m[1]!] ??= []).push(a);
  }
  return out;
}

/** raw.html with a numbered comment before each region div the shell made and around each placeholder */
export function markRaw(raw: string, written: string, table: Hook[]): string {
  const re = /<!--[\s\S]*?-->|<(\/?)([a-zA-Z][\w:-]*)((?:[^>"']|"[^"]*"|'[^']*')*?)(\/?)>/g;
  const stack: { name: string; layer: string | undefined }[] = [];
  const at: { offset: number; tag: string }[] = [];
  for (const m of raw.matchAll(re)) {
    if (m[0].startsWith("<!--")) continue;
    const [, close, nameRaw, attrs, self] = m;
    const name = nameRaw!.toLowerCase();
    if (close) {
      while (stack.length && stack.pop()!.name !== name) {}
      continue;
    }
    const layer = /\blayer-name="([^"]*)"/.exec(attrs ?? "")?.[1];
    if (name === "div") {
      if (stack.length === 0) at.push({ offset: m.index!, tag: "screen" });
      else if (stack.length === 1 && layer && REGIONS[layer]) at.push({ offset: m.index!, tag: REGIONS[layer]! });
      else if (stack.length === 2 && layer === "Dock" && stack[1]!.layer === "Foot") at.push({ offset: m.index!, tag: "screen-dock" });
    }
    if (!self && !VOID.has(name) && !PLACEHOLDERS.includes(name)) stack.push({ name, layer });
  }
  const given = writtenRegions(written);
  const count: Record<string, number> = {};
  for (const a of at) count[a.tag] = (count[a.tag] ?? 0) + 1;
  const nth: Record<string, number> = {};
  const marks = at.map((a) => {
    const k = (nth[a.tag] = (nth[a.tag] ?? -1) + 1);
    // the written tag's own attributes when the shell kept one region per written tag of its kind
    const attrs = given[a.tag]?.length === count[a.tag] ? given[a.tag]![k]! : {};
    table.push({ tag: a.tag, attrs });
    return { offset: a.offset, n: table.length - 1 };
  });
  let out = raw;
  for (const m of marks.reverse()) out = out.slice(0, m.offset) + "<!--h2f+" + m.n + "-->" + out.slice(m.offset);
  for (const tag of PLACEHOLDERS) {
    out = out.replace(new RegExp("<" + tag + "\\b[^>]*?\\/?>(?:<\\/" + tag + ">)?", "g"), (whole) => {
      table.push({ tag, attrs: tagAttrs(whole) });
      const n = table.length - 1;
      return "<!--h2f:" + n + "-->" + whole + "<!--/h2f:" + n + "-->";
    });
  }
  return out;
}

/** the marking convention (shared with drip's expandChrome): data-h2f-hook="<tag>" data-h2f-hook-attrs='<JSON>' */
export const hookAttrs = (hook: Hook) =>
  ` data-h2f-hook="${hook.tag.replace(/&/g, "&amp;").replace(/"/g, "&quot;")}" data-h2f-hook-attrs='${JSON.stringify(hook.attrs).replace(/&/g, "&amp;").replace(/'/g, "&#39;")}'`;
const HOOK_ATTR = / data-h2f-hook="[^"]*" data-h2f-hook-attrs='[^']*'/g;

/** the served page's markers as data-h2f-hook on the first element after each; counts */
export function hooksFromMarkers(html: string, table: Hook[]) {
  const parts = html.split(/<!--(\/?)h2f([:+])(\d+)-->/);
  let out = parts[0]!;
  let pending: number[] = [];
  const empty: string[] = [];
  const doubled: string[] = [];
  const byTag: Record<string, number> = {};
  const place = (seg: string) => {
    if (!pending.length) return seg;
    const m = /<([a-zA-Z][\w:-]*)/.exec(seg);
    if (!m) return seg;
    const [first, ...rest] = pending;
    for (const n of rest) doubled.push(table[n]!.tag);
    const hook = table[first!]!;
    byTag[hook.tag] = (byTag[hook.tag] ?? 0) + 1;
    pending = [];
    const end = m.index + m[0].length;
    return seg.slice(0, end) + hookAttrs(hook) + seg.slice(end);
  };
  out = place(out);
  for (let i = 1; i < parts.length; i += 4) {
    const close = parts[i] === "/";
    const n = Number(parts[i + 2]);
    if (close) {
      if (pending.includes(n)) {
        empty.push(table[n]!.tag);
        pending = pending.filter((x) => x !== n);
      }
    } else pending.push(n);
    out += place(parts[i + 3]!);
  }
  for (const n of pending) empty.push(table[n]!.tag);
  return { html: out, byTag, empty, doubled };
}

const sha = (s: string | Buffer) => createHash("sha256").update(s).digest("hex");

async function prepare() {
  const app = need("--app"), bench = need("--bench"), work = need("--work"), fixtures = need("--fixtures"), pool = need("--pool");
  const runsMd = readFileSync(join(bench, "RUNS.md"), "utf8");
  const runs: { label: string; id: string }[] = [];
  for (const line of runsMd.split("\n")) {
    const m = /^\|\s*(r\d+)\s*\|\s*`([0-9a-z]+)`/.exec(line);
    if (m) runs.push({ label: m[1]!, id: m[2]! });
  }
  if (runs.length !== 8) throw new Error("RUNS.md: " + runs.length + " runs, not 8");
  const homePlain = join(work, "home-plain"), homeMarked = join(work, "home-marked");
  for (const h of [homePlain, homeMarked]) {
    rmSync(h, { recursive: true, force: true });
    mkdirSync(h, { recursive: true });
  }
  const tables: Record<string, Hook[]> = {};
  for (const r of runs) {
    cpSync(join(bench, "runs", r.id), join(homePlain, r.id), { recursive: true });
    cpSync(join(bench, "runs", r.id), join(homeMarked, r.id), { recursive: true });
    for (const f of readdirSync(join(homeMarked, r.id))) {
      const m = /^(.+?)\.(other\.)?raw\.html$/.exec(f);
      if (!m) continue;
      const writtenFile = join(homeMarked, r.id, m[1] + ".written.html");
      const written = existsSync(writtenFile) ? readFileSync(writtenFile, "utf8") : "";
      const table: Hook[] = (tables[r.id + "/" + m[1]] ??= []);
      writeFileSync(join(homeMarked, r.id, f), markRaw(readFileSync(join(homeMarked, r.id, f), "utf8"), written, table));
    }
  }
  const runsMod = await import(join(app, "src/runs.ts"));
  const frameMod = await import(join(app, "src/frame.ts"));
  const catalogMod = await import(join(app, "src/catalog.ts"));
  // the bench's answer: screenDocument through sanitizedPage. The sanitizer drops comments, so a marked page's
  // markers become data-h2f-hook (which it passes) in between.
  const serve = (home: string, id: string, screen: string, mode?: string, table?: Hook[]) => {
    process.env.DESIGN_BENCH_HOME = home;
    const doc = runsMod.screenDocument(id, screen, mode ?? null, {});
    if (typeof doc !== "string") throw new Error(id + "/" + screen + ": the bench answered a stream (a live screen)");
    if (!table) return { html: frameMod.sanitizedPage(doc) as string, byTag: {}, empty: [] as string[], doubled: [] as string[] };
    const marked = hooksFromMarkers(doc, table);
    return { ...marked, html: frameMod.sanitizedPage(marked.html) as string };
  };
  const report: any[] = [];
  const pics = new Set<string>();
  const fonts = new Map<string, string>(); // route key -> font name
  const picRoutes = new Map<string, string>(); // route key -> picture id
  const pages: { kind: string; label: string; screen: string; html: string }[] = [];
  const darkTrees: string[] = [];
  for (const r of runs) {
    process.env.DESIGN_BENCH_HOME = homePlain;
    const run = runsMod.readDesignRun(r.id);
    const light = run.mode !== "dark";
    for (const s of run.screens) {
      const screen = s.id as string;
      const table = tables[r.id + "/" + screen] ?? [];
      const row: any = { label: r.label, run: r.id, screen, mode: run.mode, system: run.system };
      const plain = serve(homePlain, r.id, screen).html;
      const servedFile = join(bench, "served", r.id, screen + ".html");
      row.plainEqualsServed = existsSync(servedFile) && readFileSync(servedFile, "utf8") === plain;
      const marked = serve(homeMarked, r.id, screen, undefined, table);
      row.markedEqualsPlain = marked.html.replace(HOOK_ATTR, "") === plain;
      row.hooks = marked.byTag;
      if (marked.empty.length) row.empty = marked.empty;
      if (marked.doubled.length) row.doubled = marked.doubled;
      pages.push({ kind: "pages", label: r.label, screen, html: marked.html }, { kind: "plain", label: r.label, screen, html: plain });
      if (light) {
        const darkPlain = serve(homePlain, r.id, screen, "dark").html;
        const dark = serve(homeMarked, r.id, screen, "dark", table);
        row.darkMarkedEqualsDarkPlain = dark.html.replace(HOOK_ATTR, "") === darkPlain;
        row.darkHooks = dark.byTag;
        if (dark.empty.length) row.darkEmpty = dark.empty;
        pages.push({ kind: "dark", label: r.label, screen, html: dark.html }, { kind: "dark-plain", label: r.label, screen, html: darkPlain });
      }
      report.push(row);
    }
  }
  for (const p of pages) {
    for (const m of p.html.matchAll(/\/api\/font\?file=[^"')\s&]+/g)) {
      const u = new URL(m[0], "http://h");
      fonts.set(u.pathname + u.search, decodeURIComponent(u.searchParams.get("file") ?? ""));
    }
    for (const m of p.html.matchAll(/\/api\/runs\/[^/"')\s]+\/pictures\/([0-9a-zA-Z_-]+)(?:\?[^"')\s]*)?/g)) {
      const u = new URL(m[0].replace(/&amp;/g, "&"), "http://h");
      picRoutes.set(u.pathname + u.search, m[1]!);
      pics.add(m[1]!);
    }
  }
  // fonts: the bench's own files, copied
  const fontDir = join(fixtures, "fonts", "bench");
  mkdirSync(fontDir, { recursive: true });
  const fontFiles: Record<string, string> = {};
  const missingFonts: string[] = [];
  for (const [key, name] of fonts) {
    const src = catalogMod.fontFile(name) as string | null;
    if (!src || !existsSync(src)) {
      missingFonts.push(name);
      continue;
    }
    const dst = join(fontDir, basename(name));
    if (!existsSync(dst) || sha(readFileSync(dst)) !== sha(readFileSync(src))) copyFileSync(src, dst);
    fontFiles[key] = dst;
  }
  // pictures: a fixed stand-in per id, chosen by hash from the pool (the pool without the ids themselves)
  const poolFiles = readdirSync(pool).filter((f) => /\.jpe?g$/i.test(f) && !pics.has(f.replace(/\.jpe?g$/i, ""))).sort();
  const picFiles: Record<string, string> = {};
  const standIns: Record<string, string> = {};
  const kept: string[] = [];
  for (const id of [...pics].sort()) {
    const chosen = poolFiles[parseInt(sha(id).slice(0, 8), 16) % poolFiles.length]!;
    standIns[id] = chosen;
    for (const dir of [join(fixtures, "pics"), pool]) {
      const dst = join(dir, id + ".jpg");
      if (existsSync(dst) && sha(readFileSync(dst)) !== sha(readFileSync(join(pool, chosen)))) {
        kept.push(dst);
        continue;
      }
      if (!existsSync(dst)) copyFileSync(join(pool, chosen), dst);
    }
    picFiles[id] = join(fixtures, "pics", id + ".jpg");
  }
  const routes: Record<string, string> = { ...fontFiles };
  for (const [key, id] of picRoutes) routes[key] = picFiles[id]!;
  // the pages, each with its host.json
  for (const kind of ["pages", "plain", "dark", "dark-plain"]) rmSync(join(work, kind), { recursive: true, force: true });
  for (const p of pages) {
    const file = join(work, p.kind, p.label, p.screen + ".html");
    mkdirSync(join(work, p.kind, p.label), { recursive: true });
    writeFileSync(file, p.html);
    const host: any = { board: "board", routes };
    const darkFile = join(work, "dark", p.label, p.screen + ".html");
    if (p.kind === "pages" && pages.some((q) => q.kind === "dark" && q.label === p.label && q.screen === p.screen)) host.darkSource = darkFile;
    if (p.kind === "plain" && pages.some((q) => q.kind === "dark" && q.label === p.label && q.screen === p.screen)) host.darkSource = join(work, "dark-plain", p.label, p.screen + ".html");
    writeFileSync(file.replace(/\.html$/, ".host.json"), JSON.stringify(host, null, 1) + "\n");
  }
  mkdirSync(join(work, "lists"), { recursive: true });
  for (const [set, labels] of Object.entries(SETS)) {
    const rows = report.filter((r) => labels.includes(r.label));
    writeFileSync(join(work, "lists", set + ".txt"), rows.map((r) => r.label + "/" + r.screen + ".html").join("\n") + "\n");
    writeFileSync(join(work, "lists", set + "-dark.txt"), rows.filter((r) => r.mode !== "dark").map((r) => r.label + "/" + r.screen + ".html").join("\n") + "\n");
  }
  const totals: any = { screens: report.length, plainEqualsServed: report.filter((r) => r.plainEqualsServed).length, markedEqualsPlain: report.filter((r) => r.markedEqualsPlain).length, dark: report.filter((r) => r.mode !== "dark").length, darkMarkedEqualsDarkPlain: report.filter((r) => r.darkMarkedEqualsDarkPlain).length, hooks: {} as Record<string, number>, empty: {} as Record<string, number>, fonts: Object.keys(fontFiles).length, missingFonts, pictures: pics.size, standIns, keptExisting: kept };
  for (const r of report) {
    for (const [t, n] of Object.entries(r.hooks as Record<string, number>)) totals.hooks[t] = (totals.hooks[t] ?? 0) + n;
    for (const t of r.empty ?? []) totals.empty[t] = (totals.empty[t] ?? 0) + 1;
  }
  writeFileSync(join(work, "prepare.json"), JSON.stringify({ totals, screens: report }, null, 1) + "\n");
  console.log(JSON.stringify(totals));
}

// ------------------------------------------------------------------------------------------------ merge-dark
const flatNodes = (el: any, out: any[] = []) => {
  out.push(el);
  for (const which of ["before", "after", "placeholder"]) if (el.pseudo?.[which]) out.push(el.pseudo[which]);
  for (const k of el.children ?? []) if (k?.id) flatNodes(k, out);
  return out;
};
const shapeOf = (n: any) =>
  JSON.stringify([n.id, n.tag, n.hook?.tag ?? null, (n.children ?? []).map((k: any) => (k?.id ? k.id : "#" + (k?.text ?? ""))), Object.keys(n.pseudo ?? {}).sort(), "text" in n, n.tag === "svg" ? null : n.attrs ?? null]);

export function mergeDark(lightDir: string, darkDir: string, darkSource: string) {
  const light = JSON.parse(readFileSync(join(lightDir, "page.json"), "utf8"));
  const dark = JSON.parse(readFileSync(join(darkDir, "page.json"), "utf8"));
  const L = flatNodes(light.root), D = flatNodes(dark.root);
  const differ: string[] = [];
  if (L.length !== D.length) differ.push("elements " + L.length + " vs " + D.length);
  for (let i = 0; i < Math.min(L.length, D.length) && differ.length < 5; i++) if (shapeOf(L[i]) !== shapeOf(D[i])) differ.push(shapeOf(L[i]).slice(0, 160) + " | " + shapeOf(D[i]).slice(0, 160));
  if (differ.length) return { ok: false, differ };
  const ids: string[] = [];
  const unexpressed: string[] = [];
  for (let i = 0; i < L.length; i++) {
    const l = L[i], d = D[i];
    const entry: any = {};
    const st = diffStyle(l.style ?? {}, d.style ?? {});
    if (Object.keys(st).length) entry.style = st;
    const tx = diffText(l.text, d.text);
    if (tx) entry.text = tx;
    if (l.tag === "svg" && typeof d.svg === "string" && d.svg !== l.svg) entry.svg = d.svg;
    if (JSON.stringify(l.ranges ?? []) !== JSON.stringify(d.ranges ?? [])) unexpressed.push(l.id + ": ranges");
    if (Object.keys(entry).length) {
      (l.states ??= {})["scheme:dark"] = entry;
      ids.push(l.id);
    }
  }
  const out: any = {};
  for (const [k, v] of Object.entries(light)) {
    out[k] = v;
    if (k === "source") out.darkSource = darkSource;
  }
  if (!("darkSource" in out)) out.darkSource = darkSource;
  // a face only the dark rendering draws joins the list
  const faceKey = (f: any) => [f.family, f.file, f.weight, f.style].join("|");
  const have = new Set((out.fonts ?? []).map(faceKey));
  for (const f of dark.fonts ?? []) if (!have.has(faceKey(f))) (out.fonts ??= []).push(f);
  if (ids.length) out.stateIndex = { ...(out.stateIndex ?? {}), "scheme:dark": ids };
  // the oracle: the dark rendering's frames as @scheme_dark (new files: an oracle file may be a hard link)
  const widths = readdirSync(darkDir).map((f) => /^boxes\.chrome\.(\d+)\.json$/.exec(f)?.[1]).filter(Boolean).map(Number).sort((a, b) => a - b);
  if (ids.length) {
    for (const w of widths) {
      for (const [from, to] of [["boxes.chrome." + w + ".json", "boxes.chrome." + w + "@scheme_dark.json"], ["shot.chrome." + w + ".png", "shot.chrome." + w + "@scheme_dark.png"]]) {
        const tmp = join(lightDir, to + ".tmp-" + process.pid);
        copyFileSync(join(darkDir, from!), tmp);
        renameSync(tmp, join(lightDir, to!));
      }
    }
    const oracleFile = join(lightDir, "oracle.json");
    const oracle = existsSync(oracleFile) ? JSON.parse(readFileSync(oracleFile, "utf8")) : { widths, states: [], motion: [] };
    if (!oracle.states.includes("scheme:dark")) oracle.states.push("scheme:dark");
    writeAtomic(oracleFile, JSON.stringify(oracle, null, 1) + "\n");
  }
  writeAtomic(join(lightDir, "page.json"), JSON.stringify(out, null, 1) + "\n");
  return { ok: true, entries: ids.length, unexpressed };
}

// ------------------------------------------------------------------------------------------------ compare
/** two screenshots: the pixels that differ and the largest channel difference (null: sizes differ) */
export function pixelDiff(fa: string, fb: string): { pixels: number; max: number } | null {
  const A = PNG.sync.read(readFileSync(fa)), B = PNG.sync.read(readFileSync(fb));
  if (A.width !== B.width || A.height !== B.height) return null;
  let pixels = 0, max = 0;
  for (let i = 0; i < A.data.length; i += 4) {
    let d = 0;
    for (let k = 0; k < 4; k++) d = Math.max(d, Math.abs(A.data[i + k]! - B.data[i + k]!));
    if (d) {
      pixels++;
      max = Math.max(max, d);
    }
  }
  return { pixels, max };
}
export const NOISE = 3;

export function compareSets(a: string, b: string) {
  const strip = (pj: any) => {
    delete pj.source;
    delete pj.darkSource;
    const walk = (el: any) => {
      delete el.hook;
      for (const k of el.children ?? []) if (k?.id) walk(k);
    };
    walk(pj.root);
    return JSON.stringify(pj);
  };
  const out = { pages: 0, equal: 0, files: 0, shots: 0, shotsByteEqual: 0, noise: { shots: 0, pixels: 0, max: 0 }, differ: {} as Record<string, string[]> };
  for (const id of readdirSync(a).filter((f) => existsSync(join(a, f, "page.json"))).sort()) {
    out.pages++;
    const bad: string[] = [];
    if (!existsSync(join(b, id, "page.json"))) bad.push("missing");
    else {
      if (strip(JSON.parse(readFileSync(join(a, id, "page.json"), "utf8"))) !== strip(JSON.parse(readFileSync(join(b, id, "page.json"), "utf8")))) bad.push("page.json");
      const files = readdirSync(join(a, id)).filter((f) => f === "oracle.json" || /^(boxes|shot)\.chrome\./.test(f));
      const filesB = new Set(readdirSync(join(b, id)).filter((f) => f === "oracle.json" || /^(boxes|shot)\.chrome\./.test(f)));
      if (files.length !== filesB.size) bad.push("files " + files.length + " vs " + filesB.size);
      for (const f of files) {
        out.files++;
        if (/^shot\./.test(f)) out.shots++;
        if (!filesB.has(f)) {
          bad.push(f + " missing");
          continue;
        }
        if (readFileSync(join(a, id, f)).equals(readFileSync(join(b, id, f)))) {
          if (/^shot\./.test(f)) out.shotsByteEqual++;
          continue;
        }
        const d = /\.png$/.test(f) ? pixelDiff(join(a, id, f), join(b, id, f)) : null;
        if (d && d.max <= NOISE) {
          out.noise.shots++;
          out.noise.pixels += d.pixels;
          out.noise.max = Math.max(out.noise.max, d.max);
        } else bad.push(f + (d ? ` (${d.pixels} px, max ${d.max})` : ""));
      }
    }
    if (bad.length) out.differ[id] = bad.slice(0, 8);
    else out.equal++;
  }
  return out;
}

if (import.meta.main) {
  const cmd = args[0];
  if (cmd === "prepare") await prepare();
  else if (cmd === "merge-dark") {
    const r = mergeDark(resolve(args[1]!), resolve(args[2]!), args[3]!);
    console.log(JSON.stringify(r));
    if (!r.ok) process.exit(2);
  } else if (cmd === "merge-set") {
    const [lightSet, darkSet, darkPages, list] = args.slice(1).map((a) => resolve(a));
    const sum = { pages: 0, merged: 0, entries: 0, noEntries: [] as string[], treesDiffer: {} as Record<string, string[]>, unexpressed: {} as Record<string, string[]> };
    for (const rel of readFileSync(list!, "utf8").split("\n").map((l) => l.trim()).filter(Boolean)) {
      const id = rel.replace(/\.html$/, "").split("/").join("__");
      sum.pages++;
      const r = mergeDark(join(lightSet!, id), join(darkSet!, id), join(darkPages!, rel));
      if (!r.ok) sum.treesDiffer[id] = (r as any).differ;
      else {
        sum.merged++;
        sum.entries += r.entries!;
        if (!r.entries) sum.noEntries.push(id);
        if (r.unexpressed?.length) sum.unexpressed[id] = r.unexpressed.slice(0, 5);
      }
    }
    console.log(JSON.stringify(sum, null, 1));
  } else if (cmd === "compare") console.log(JSON.stringify(compareSets(resolve(args[1]!), resolve(args[2]!)), null, 1));
  else throw new Error("usage: bench.ts prepare|merge-dark|compare");
}
