#!/usr/bin/env bun
/**
 * C1 scorecard: the guard's score over the corpora, per corpus, split, module and feature group, and the failures
 * grouped by the feature responsible.
 *
 *   bun report.ts score  --run <run dir>     # symlink views per corpus/split/module, score.ts on each (no sheet pictures)
 *   bun report.ts report --run <run dir>     # <run>/report.json, <run>/sheet.html
 *   [--only <file>]                           # only these page folders (one a line)
 *
 * A page passes when the score found every element it compares within 2 px and no element Chrome drew is missing
 * (edges_ok 1, no chrome_only). A page that did not get that far fails at its step: resolve, emit, compile, draw.
 * A failing page's cause, first that holds:
 *   - its step, when it stopped before the score;
 *   - "emitter gap: <what>": the emitter said it does not do something on this page (its stats.gaps), and pages with
 *     that gap fail at least half the time (dev); of several, the one that fails most;
 *   - a CSS feature on a failing element or an ancestor (FEATURES, most specific first);
 *   - "missing: not in page.json" (Chrome drew an element the resolver left out) or "missing: not drawn";
 *   - the score's own cause of its worst element (text height, flex item, block flow, ...).
 * Work lists come from the dev split only; held-out gives numbers.
 */
import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { execFileSync } from "node:child_process";

const args = process.argv.slice(2);
const flag = (k: string, d?: string) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const RUN = flag("--run")!;
const I = process.env.H2F_CONFORMANCE_DIR ?? "scratch/I";
const FX = process.env.H2F_FIXTURES ?? "scratch/fixtures/v2";
const SCORE = join(import.meta.dir, "..", "guard", "score.ts");
const W = 800;
/** --corpora wpt,taffy (the default) or any of wpt, taffy, wptpaint (C3's paint modules, under fixtures/v2/wpt/ too). */
const CORPORA = (flag("--corpora") ?? "wpt,taffy").split(",");
const corpora: Record<string, any> = Object.fromEntries(CORPORA.map((c) => [c, JSON.parse(readFileSync(join(I, "corpora", c + ".json"), "utf8"))]));
/** compat.ts: document.compatMode of each page, "wpt:<path>" / "taffy:<path>" */
const COMPAT: Record<string, string> = existsSync(join(I, "corpora/compat.json")) ? JSON.parse(readFileSync(join(I, "corpora/compat.json"), "utf8")) : {};
const ONLY = flag("--only") ? new Set(readFileSync(flag("--only")!, "utf8").split("\n").filter(Boolean)) : null;
type T = { corpus: string; module: string; id: string; path: string; group: string; split: string; kind?: string; scripted?: boolean; dir: string; set: string };
const tests: T[] = CORPORA.flatMap((c) =>
  c === "taffy"
    ? corpora.taffy.tests.map((t: any) => ({ ...t, corpus: "taffy", module: "taffy/" + t.family, dir: join(FX, "taffy", t.id), set: "taffy-" + t.split }))
    : corpora[c].tests.map((t: any) => ({ ...t, corpus: c, dir: join(FX, "wpt", t.module, t.id), set: c + "-" + t.split + "-" + t.module })),
).filter((t) => !ONLY || ONLY.has(t.dir));

function score() {
  const sets = new Map<string, T[]>();
  for (const t of tests) (sets.get(t.set) ?? sets.set(t.set, []).get(t.set)!).push(t);
  for (const [set, ts] of sets) {
    const view = join(I, "score-sets", (ONLY ? "only-" : "") + set);
    rmSync(view, { recursive: true, force: true });
    mkdirSync(view, { recursive: true });
    for (const t of ts) if (existsSync(t.dir)) symlinkSync(t.dir, join(view, t.id));
    const out = join(RUN, "score", set);
    const t0 = Date.now();
    const r = execFileSync("nice", ["-n", "19", "bun", SCORE, view, "--widths", String(W), "--sheet-widths", "1", "--out", out], { encoding: "utf8", maxBuffer: 1 << 26 });
    console.log(set + " " + ts.length + " pages " + Math.round((Date.now() - t0) / 1000) + " s " + r.trim().split("\n").pop()!.slice(0, 200));
  }
}

const jsonl = (f: string) => (existsSync(f) ? readFileSync(f, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l)) : []);

type Style = Record<string, string>;
const has = (s: Style, k: string, re: RegExp) => re.test(s[k] ?? "");
const any = (s: Style, keys: string[], re: RegExp) => keys.some((k) => re.test(s[k] ?? ""));
const SIZE = ["width", "height", "min-width", "max-width", "min-height", "max-height", "flex-basis", "inline-size", "block-size"];
const BOX = ["padding-top", "padding-right", "padding-bottom", "padding-left", "margin-top", "margin-right", "margin-bottom", "margin-left"];
/** CSS features, most specific first: [name, test on an element's style (and tag)]. */
export const FEATURES: Array<[string, (s: Style, tag: string) => boolean]> = [
  ["writing-mode: vertical", (s) => has(s, "writing-mode", /vertical|sideways/)],
  ["text-orientation / text-combine-upright", (s) => !!s["text-orientation"] && s["text-orientation"] !== "mixed" || !!s["text-combine-upright"] && s["text-combine-upright"] !== "none"],
  ["direction: rtl / bidi override", (s) => s.direction === "rtl" || has(s, "unicode-bidi", /override|plaintext/)],
  ["subgrid", (s) => any(s, ["grid-template-columns", "grid-template-rows"], /subgrid/)],
  ["grid-lanes / masonry", (s) => has(s, "display", /grid-lanes|masonry/) || any(s, ["grid-template-columns", "grid-template-rows"], /masonry/)],
  ["table layout", (s) => has(s, "display", /table/)],
  ["multi-column", (s) => (!!s["column-count"] && s["column-count"] !== "auto") || (!!s["column-width"] && s["column-width"] !== "auto")],
  ["position: sticky", (s) => s.position === "sticky"],
  ["position: fixed", (s) => s.position === "fixed"],
  ["float / clear", (s) => (!!s.float && s.float !== "none") || (!!s.clear && s.clear !== "none")],
  ["line-clamp", (s) => !!(s["line-clamp"] || s["-webkit-line-clamp"]) && (s["line-clamp"] ?? s["-webkit-line-clamp"]) !== "none"],
  ["margin-trim", (s) => !!s["margin-trim"] && s["margin-trim"] !== "none"],
  ["containment / content-visibility", (s) => (!!s.contain && s.contain !== "none") || (!!s["content-visibility"] && s["content-visibility"] !== "visible") || Object.keys(s).some((k) => k.startsWith("contain-intrinsic"))],
  ["display: contents", (s) => s.display === "contents"],
  ["ruby", (s, tag) => /ruby/.test(s.display ?? "") || tag === "ruby" || tag === "rt"],
  ["list-item / markers", (s, tag) => s.display === "list-item" || tag === "li"],
  ["aspect-ratio", (s) => !!s["aspect-ratio"] && s["aspect-ratio"] !== "auto"],
  ["form control", (_s, tag) => ["input", "button", "select", "textarea", "fieldset", "legend", "progress", "meter"].includes(tag)],
  ["replaced element (img/svg/canvas/video/iframe)", (_s, tag) => ["img", "svg", "canvas", "video", "object", "embed", "iframe"].includes(tag)],
  ["intrinsic size keyword (min/max/fit-content, stretch)", (s) => any(s, SIZE, /(min|max|fit)-content|stretch|fill-available|\bcontain\b/)],
  ["calc() / min() / max() / clamp()", (s) => Object.values(s).some((v) => /\b(calc|min|max|clamp)\(/.test(v))],
  ["% padding / margin", (s) => any(s, BOX, /%/)],
  ["overflow: scroll / auto / hidden / clip", (s) => any(s, ["overflow-x", "overflow-y"], /scroll|auto|hidden|clip/)],
  ["text: white-space / text-wrap", (s) => any(s, ["white-space", "white-space-collapse", "text-wrap", "text-wrap-mode", "text-wrap-style"], /pre|nowrap|break-spaces|balance|pretty|stable/)],
  ["text: word-break / overflow-wrap / line-break / hyphens", (s) => any(s, ["word-break", "overflow-wrap", "word-wrap", "line-break", "hyphens"], /break-all|keep-all|break-word|anywhere|strict|loose|auto|manual/) && !(s.hyphens === "manual" && Object.keys(s).length && !s["word-break"] && !s["overflow-wrap"] && !s["line-break"])],
  ["text: text-align justify / text-align-last", (s) => has(s, "text-align", /justify/) || (!!s["text-align-last"] && s["text-align-last"] !== "auto") || (!!s["text-justify"] && s["text-justify"] !== "auto")],
  ["text: letter-spacing / word-spacing", (s) => (!!s["letter-spacing"] && s["letter-spacing"] !== "normal") || (!!s["word-spacing"] && s["word-spacing"] !== "normal" && s["word-spacing"] !== "0px")],
  ["text: text-indent / hanging-punctuation", (s) => (!!s["text-indent"] && s["text-indent"] !== "0px") || (!!s["hanging-punctuation"] && s["hanging-punctuation"] !== "none")],
  ["text: text-transform", (s) => !!s["text-transform"] && s["text-transform"] !== "none"],
  ["text: tab-size", (s) => !!s["tab-size"]],
  ["vertical-align", (s) => !!s["vertical-align"] && s["vertical-align"] !== "baseline"],
  ["absolute positioning", (s) => s.position === "absolute"],
  ["position: relative offsets", (s) => s.position === "relative" && ["top", "left", "right", "bottom", "inset-block-start", "inset-inline-start"].some((k) => !!s[k] && s[k] !== "auto")],
  ["inline-block / inline-flex / inline-grid", (s) => /^inline-(block|flex|grid)$/.test(s.display ?? "")],
  ["grid layout", (s) => /grid/.test(s.display ?? "")],
  ["flex layout", (s) => /flex/.test(s.display ?? "")],
];

/** Paint features, most specific first, for a page whose boxes pass and whose pixels do not. */
const none = (s: Style, k: string) => !s[k] || /^(none|normal|auto|0px|1|visible)$/.test(s[k]!);
export const PAINT_FEATURES: Array<[string, (s: Style, tag: string) => boolean]> = [
  ["mix-blend-mode / background-blend-mode", (s) => !none(s, "mix-blend-mode") || !!s["background-blend-mode"] && /[a-z]/.test(s["background-blend-mode"]!.replace(/normal|,|\s/g, ""))],
  ["isolation", (s) => s.isolation === "isolate"],
  ["backdrop-filter", (s) => !none(s, "backdrop-filter")],
  ["filter: url()", (s) => has(s, "filter", /url\(/)],
  ["filter: drop-shadow()", (s) => has(s, "filter", /drop-shadow/)],
  ["filter: blur()", (s) => has(s, "filter", /blur/)],
  ["filter: colour functions", (s) => !none(s, "filter")],
  ["clip-path", (s) => !none(s, "clip-path")],
  ["mask", (s) => ["mask-image", "-webkit-mask-image", "mask-border-source", "-webkit-mask-box-image-source"].some((k) => !none(s, k))],
  ["transform: 3d / perspective / backface", (s) => has(s, "transform", /matrix3d|perspective|rotate[xy3]|translate3d|translatez|scale3d|scalez/i) || !none(s, "perspective") || s["transform-style"] === "preserve-3d" || s["backface-visibility"] === "hidden"],
  ["transform: 2d", (s) => !none(s, "transform") || !none(s, "rotate") || !none(s, "scale") || !none(s, "translate")],
  ["text-emphasis", (s) => !none(s, "text-emphasis-style")],
  ["text-decoration", (s) => any(s, ["text-decoration-line", "text-decoration"], /underline|overline|line-through|spelling|grammar/)],
  ["text-shadow", (s) => !none(s, "text-shadow")],
  ["border-image", (s) => !none(s, "border-image-source")],
  ["box-shadow: inset", (s) => has(s, "box-shadow", /inset/)],
  ["box-shadow", (s) => !none(s, "box-shadow")],
  ["background-clip: text", (s) => has(s, "background-clip", /text/) || has(s, "-webkit-background-clip", /text/)],
  ["background-attachment: fixed / local", (s) => has(s, "background-attachment", /fixed|local/)],
  ["background-image: image-set / cross-fade / element / paint", (s) => has(s, "background-image", /image-set|cross-fade|-webkit-canvas|element\(|paint\(/)],
  ["background-image: url()", (s) => has(s, "background-image", /url\(/)],
  ["background-image: conic-gradient", (s) => has(s, "background-image", /conic-gradient/)],
  ["background-image: repeating gradient", (s) => has(s, "background-image", /repeating-/)],
  ["background-image: radial-gradient", (s) => has(s, "background-image", /radial-gradient/)],
  ["background-image: linear-gradient", (s) => has(s, "background-image", /linear-gradient/)],
  ["border-style: dotted / dashed / double / 3d", (s) => any(s, ["border-top-style", "border-right-style", "border-bottom-style", "border-left-style"], /dotted|dashed|double|groove|ridge|inset|outset/)],
  ["outline", (s) => !none(s, "outline-style")],
  ["colour: color() / lab / lch / oklab / oklch / color-mix / relative", (s) => Object.values(s).some((v) => /\b(color|lab|lch|oklab|oklch|color-mix|light-dark)\(|\bfrom\b/.test(v))],
  ["object-fit / object-position", (s) => !none(s, "object-fit") && s["object-fit"] !== "fill" || !!s["object-position"] && s["object-position"] !== "50% 50%"],
  ["image-rendering", (s) => !none(s, "image-rendering")],
  ["replaced element (img/svg/canvas/video)", (_s, tag) => ["img", "svg", "canvas", "video", "object", "embed", "picture", "image"].includes(tag)],
  ["list marker", (s, tag) => s.display === "list-item" || tag === "li"],
  ["form control", (_s, tag) => ["input", "button", "select", "textarea", "fieldset", "legend", "progress", "meter"].includes(tag)],
  ["border-radius", (s) => ["border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius"].some((k) => /[1-9]/.test(s[k] ?? ""))],
  ["opacity", (s) => !!s.opacity && s.opacity !== "1"],
  ["border", (s) => ["border-top-style", "border-right-style", "border-bottom-style", "border-left-style"].some((k) => !none(s, k))],
  ["background-color", (s) => !!s["background-color"] && !/rgba\(0, 0, 0, 0\)|transparent/.test(s["background-color"]!)],
];

function paintFeatureOf(els: Map<string, El>, ids: string[]): string | null {
  for (const [name, test] of PAINT_FEATURES) {
    for (const id of ids) {
      for (let e = els.get(id), d = 0; e && d < 3; e = e.parent ? els.get(e.parent) : undefined, d++) if (test(e.style, e.tag)) return name;
    }
  }
  return null;
}

type El = { id: string; tag: string; style: Style; parent: string | null };
function indexPage(dir: string): Map<string, El> | null {
  const f = join(dir, "page.json");
  if (!existsSync(f)) return null;
  const pj = JSON.parse(readFileSync(f, "utf8"));
  const m = new Map<string, El>();
  const walk = (e: any, parent: string | null) => {
    m.set(e.id, { id: e.id, tag: e.tag, style: e.style ?? {}, parent });
    for (const [k, p] of Object.entries(e.pseudo ?? {}) as any) if (p?.id) m.set(p.id, { id: p.id, tag: "::" + k, style: p.style ?? {}, parent: e.id });
    for (const k of e.children ?? []) if (k.id) walk(k, e.id);
  };
  walk(pj.root, null);
  return m;
}

function featureOf(els: Map<string, El>, ids: string[]): string | null {
  for (const [name, test] of FEATURES) {
    for (const id of ids) {
      // the element, then its ancestors (a flex item's container is its parent)
      for (let e = els.get(id), d = 0; e && d < 3; e = e.parent ? els.get(e.parent) : undefined, d++) {
        if (name === "grid layout" || name === "flex layout") { if (d !== 1) continue; }
        if (test(e.style, e.tag)) return name;
      }
    }
  }
  return null;
}

/** An emitter gap as a cause: numbers out, sides merged, CSS length units by kind. */
const groupGap = (g: string) => {
  const u = /^[\w-]+:\s*-?[\d.]+(in|cm|mm|q|pt|pc)$/i.exec(g);
  if (u) return "length unit: in / cm / mm / pt / pc";
  if (/^[\w-]+:\s*-?[\d.]+r?lh$/i.test(g)) return "length unit: lh / rlh";
  return g.replace(/\d+(\.\d+)?/g, "N").replace(/-(left|right|top|bottom)\b/, "-*");
};

function report() {
  const pages: any[] = [];
  const byDir = new Map<string, any>();
  // score reports
  const scored = new Map<string, any>();
  for (const set of existsSync(join(RUN, "score")) ? readdirSync(join(RUN, "score")) : []) {
    const f = join(RUN, "score", set, "report.json");
    if (!existsSync(f)) continue;
    for (const p of JSON.parse(readFileSync(f, "utf8")).pages) scored.set(set + "/" + p.id, p);
  }
  const resolveLog = new Map<string, any>();
  for (const c of CORPORA) for (const r of jsonl(join(RUN, "resolve." + c + ".jsonl"))) resolveLog.set(c + ":" + r.id + ":" + (r.module ?? ""), r);
  const emitLog = new Map<string, any>();
  for (const c of CORPORA) for (const r of jsonl(join(RUN, "flutter." + c, "emit.jsonl"))) emitLog.set(r.dir, { ...(emitLog.get(r.dir) ?? {}), ...r });
  const flutterErrors: Record<string, string[]> = {};
  for (const c of CORPORA) {
    const f = join(RUN, "flutter." + c, "errors.json");
    if (existsSync(f)) Object.assign(flutterErrors, JSON.parse(readFileSync(f, "utf8")));
  }
  // first pass: each gap's fail rate over the dev pages that carry it (a gap that is mostly harmless is no cause)
  const gapRate = new Map<string, { with: number; fail: number }>();
  for (const t of tests) {
    if (t.split !== "dev") continue;
    const el = emitLog.get(t.dir), sp = scored.get(t.set + "/" + t.id);
    if (!el?.gaps || !sp || sp.status !== "scored") continue;
    const pass = sp.pass ?? (sp.edges_ok === 1 && (sp.widths?.[String(W)]?.missing?.chrome_only ?? []).length === 0);
    for (const g of new Set(Object.keys(el.gaps).map(groupGap))) { const s = gapRate.get(g) ?? { with: 0, fail: 0 }; s.with++; if (!pass) s.fail++; gapRate.set(g, s); }
  }
  const rate = (g: string) => { const s = gapRate.get(g); return s && s.with >= 3 ? s.fail / s.with : 0; };
  for (const t of tests) {
    const rec: any = { corpus: t.corpus, module: t.module, group: t.group, split: t.split, id: t.id, path: t.path, kind: t.kind, xhtml: /\.(xht|xhtml)$/i.test(t.path) || undefined, scripted: t.scripted || undefined };
    const rl = resolveLog.get(t.corpus + ":" + t.id + ":" + (t.corpus !== "taffy" ? t.module : ""));
    const el = emitLog.get(t.dir);
    const sp = scored.get(t.set + "/" + t.id);
    if (rl && rl.ms) rec.resolveMs = rl.ms;
    rec.compat = COMPAT[t.corpus + ":" + t.path] ?? undefined;
    // resolver signals: images it could not load, requests the checkout could not serve, font files it did not get
    if (rl?.broken?.length) rec.brokenImages = rl.broken.length;
    const nf = (rl?.notes ?? []).filter((n: string) => /^not found: /.test(n));
    if (nf.length) rec.notFound = nf.map((n: string) => n.slice(11));
    const nofile = (rl?.notes ?? []).filter((n: string) => /no file served|no file in the system font/.test(n));
    if (nofile.length) rec.fontNoFile = nofile;
    if (el?.emitMs != null) rec.emitMs = el.emitMs;
    if (el?.gaps && Object.keys(el.gaps).length) rec.gaps = el.gaps;
    if (!existsSync(join(t.dir, "page.json"))) { rec.step = "resolve"; rec.cause = "resolve: " + String(rl?.error ?? "not run").replace(/\/[^\s:]+/g, "<path>").slice(0, 80); }
    else if (el?.error) { rec.step = "emit"; rec.cause = "emit threw: " + String(el.error).replace(/e\d+/g, "eN").replace(/\/[^\s:]+/g, "<path>").slice(0, 80); }
    else if (el?.compile === false) { rec.step = "compile"; rec.cause = "does not compile: " + (/Error: ([^|]*)/.exec(el.error ?? "")?.[1] ?? "").replace(/'[^']*'/g, "'…'").slice(0, 80); }
    else if (!sp || sp.status !== "scored") { rec.step = "draw"; rec.cause = "not drawn: " + ((flutterErrors[t.id] ?? [])[0] ?? "flutter test failed").split("\n")[0]!.replace(/\d+(\.\d+)?/g, "N").slice(0, 80); }
    else {
      rec.step = "scored";
      rec.edges_ok = sp.edges_ok; rec.compared = sp.compared; rec.ok = sp.ok; rec.mae = sp.mae;
      const w = sp.widths?.[String(W)] ?? {};
      rec.chrome_elements = w.chrome_elements; rec.missing = (w.missing?.chrome_only ?? []).length;
      // pass (lane R's score): the boxes and the pixels; pass_boxes the boxes alone, as C1 and C2 scored
      rec.pass_boxes = sp.pass_boxes ?? (sp.edges_ok === 1 && rec.missing === 0);
      rec.pixels_ok = sp.pixels_ok ?? undefined;
      rec.pass = sp.pass ?? rec.pass_boxes;
      if (!rec.pass && rec.pass_boxes) {
        // the boxes are right and the paint is not: the region with most pixels off, its family, and the paint
        // feature on its element (or an ancestor), else an emitter gap that fails pages, else the family alone
        const els = indexPage(t.dir)!;
        const regions: any[] = [...(w.regions ?? [])].sort((a, b) => b.px - a.px);
        const top = regions[0];
        rec.paint = true;
        rec.family = top?.family ?? "unknown";
        rec.regionPx = regions.reduce((a, r) => a + r.px, 0);
        const gaps = [...new Set(Object.keys(rec.gaps ?? {}).map(groupGap))].filter((g) => rate(g) >= 0.5).sort((a, b) => rate(b) - rate(a));
        const pf = paintFeatureOf(els, regions.slice(0, 3).map((r) => String(r.id).replace(/::.*/, "")));
        rec.feature = pf ?? undefined;
        rec.cause = "paint (" + rec.family + "): " + (pf ?? (gaps.length ? "emitter gap: " + gaps[0] : "no paint feature found"));
      } else if (!rec.pass) {
        const els = indexPage(t.dir)!;
        const worst: string[] = (sp.worst ?? []).map((e: any) => e.id);
        const missing: string[] = w.missing?.chrome_only ?? [];
        const notInPage = missing.filter((id) => !els.has(id.replace(/::.*/, "")));
        const gaps = [...new Set(Object.keys(rec.gaps ?? {}).map(groupGap))].filter((g) => rate(g) >= 0.5).sort((a, b) => rate(b) - rate(a));
        const feat = featureOf(els, [...worst, ...missing.filter((id) => els.has(id))]);
        rec.feature = feat ?? undefined;
        rec.scoreCause = sp.worst?.[0]?.cause;
        if (gaps.length) rec.cause = "emitter gap: " + gaps[0];
        else if (feat) rec.cause = feat;
        else if ((rec.notFound ?? []).some((u: string) => /^\/fonts\//.test(u))) rec.cause = "corpus: page font not in the sparse checkout";
        else if (notInPage.length) rec.cause = "missing: not in page.json";
        else if (missing.length && !worst.length) rec.cause = "missing: not drawn";
        else rec.cause = "score: " + (rec.scoreCause ?? "unknown");
        if (notInPage.length) rec.notInPage = notInPage.length;
      }
    }
    pages.push(rec);
    byDir.set(t.dir, rec);
  }
  const agg = (ps: any[]) => {
    const sc = ps.filter((p) => p.step === "scored");
    const cmp = sc.reduce((a, p) => a + p.compared, 0), ok = sc.reduce((a, p) => a + p.ok, 0);
    const ce = sc.reduce((a, p) => a + (p.chrome_elements ?? 0), 0);
    return {
      pages: ps.length, scored: sc.length, pass: sc.filter((p) => p.pass).length,
      pass_boxes: sc.filter((p) => p.pass_boxes).length,
      pixels_ok: sc.some((p) => p.pixels_ok != null) ? +(sc.reduce((a, p) => a + (p.pixels_ok ?? 0), 0) / sc.filter((p) => p.pixels_ok != null).length).toFixed(4) : null,
      pass_pct: ps.length ? +(100 * sc.filter((p) => p.pass).length / ps.length).toFixed(1) : null,
      edges_ok: cmp ? +(ok / cmp).toFixed(4) : null,
      edges_ok_of_chrome: ce ? +(ok / ce).toFixed(4) : null,
      edges_ok_page_mean: sc.length ? +(sc.reduce((a, p) => a + p.edges_ok, 0) / sc.length).toFixed(4) : null,
      mae: sc.length ? +(sc.reduce((a, p) => a + p.mae, 0) / sc.length).toFixed(3) : null,
      not_scored: Object.fromEntries(["resolve", "emit", "compile", "draw"].map((s) => [s, ps.filter((p) => p.step === s).length]).filter(([, n]) => n)),
    };
  };
  const by = (key: (p: any) => string, ps = pages) => {
    const m = new Map<string, any[]>();
    for (const p of ps) (m.get(key(p)) ?? m.set(key(p), []).get(key(p))!).push(p);
    return Object.fromEntries([...m].sort((a, b) => a[0].localeCompare(b[0])).map(([k, v]) => [k, agg(v)]));
  };
  const causes = (ps: any[]) => {
    const m = new Map<string, any[]>();
    for (const p of ps) if (p.cause) (m.get(p.cause) ?? m.set(p.cause, []).get(p.cause)!).push(p);
    return [...m].sort((a, b) => b[1].length - a[1].length).map(([cause, v]) => ({
      cause, pages: v.length,
      elements_off: v.reduce((a, p) => a + ((p.compared ?? 0) - (p.ok ?? 0)) + (p.missing ?? 0), 0),
      by_corpus: Object.fromEntries(CORPORA.map((c) => [c, v.filter((p) => p.corpus === c).length])),
      by_module: Object.fromEntries([...new Set(v.map((p) => p.module))].map((mo) => [mo, v.filter((p) => p.module === mo).length]).sort((a: any, b: any) => b[1] - a[1]).slice(0, 5)),
      pixels_off: v.reduce((a, p) => a + (p.regionPx ?? 0), 0),
      examples: v.sort((a, b) => (a.pixels_ok ?? a.edges_ok ?? -1) - (b.pixels_ok ?? b.edges_ok ?? -1)).slice(0, 5).map((p) => p.corpus + ":" + (p.corpus !== "taffy" ? p.path : p.id)),
    }));
  };
  // emitter gaps: how often a page that has one fails, against pages without it (dev)
  const dev = pages.filter((p) => p.split === "dev");
  const gapStats = new Map<string, { with: number; fail: number }>();
  for (const p of dev.filter((p) => p.step === "scored")) for (const g of new Set(Object.keys(p.gaps ?? {}).map(groupGap))) { const s = gapStats.get(g) ?? { with: 0, fail: 0 }; s.with++; if (!p.pass) s.fail++; gapStats.set(g, s); }
  const featureStats = new Map<string, number>();
  for (const p of dev) if (p.feature) featureStats.set(p.feature, (featureStats.get(p.feature) ?? 0) + 1);
  // the run's resolver settings, read back from a WPT page.json: viewport, and whether XHTML tests went through site.ts
  const probe = tests.find((t) => t.corpus !== "taffy" && /\.(xht|xhtml)$/i.test(t.path) && existsSync(join(t.dir, "page.json")));
  const pj = probe ? JSON.parse(readFileSync(join(probe.dir, "page.json"), "utf8")) : null;
  // --settings "<viewport>|<xhtml>" names them when the fixtures have since been resolved again (a rerun overwrites them)
  const settings = flag("--settings")?.split("|");
  const viewport = settings?.[0] ?? (pj?.viewport ? pj.viewport.width + "x" + pj.viewport.height : "?");
  const xhtmlMode = settings?.[1] ?? (pj ? (/\.html$/i.test(pj.source ?? "") ? "as HTML (site.ts copy)" : "as XHTML") : "?");
  // who fixes it: lane R (resolver, page.json format), lane E (emitter, css_box), or nobody yet (the score saw an
  // element off and no feature or gap explains it)
  const laneOf = (c: string) =>
    /^resolve:|^missing: not in page\.json|^emitter gap: img src not a picture/.test(c) ? "R"
    : /^score: /.test(c) ? "triage" : /^corpus: /.test(c) ? "corpus" : "E";
  for (const p of pages) if (p.cause) p.lane = p.paint ? "I" : laneOf(p.cause);
  const devFail = dev.filter((p) => !p.pass);
  const held = pages.filter((p) => p.split === "heldout" && !p.pass);
  // ranked by the standards-mode pages a cause fails (real inputs always have a doctype); a cause seen only on
  // quirks-mode pages goes last, marked quirks_only
  const worklist = (lane: string) => causes(devFail.filter((p) => p.lane === lane)).map((c) => {
    const ps = devFail.filter((p) => p.cause === c.cause), q = ps.filter((p) => p.compat === "BackCompat").length;
    return { ...c, standards_pages: ps.length - q, quirks_pages: q, quirks_only: q > 0 && q === ps.length, heldout_pages: held.filter((p) => p.cause === c.cause).length };
  }).sort((a, b) => Number(a.quirks_only) - Number(b.quirks_only) || b.standards_pages - a.standards_pages || b.elements_off - a.elements_off)
    .map((c, i) => ({ rank: i + 1, ...c }));
  // resolver signals over all pages (they are inputs, not fixes, so held-out counts are fine to show)
  const sig = (f: (p: any) => boolean) => { const ps = pages.filter(f); return { pages: ps.length, dev_failing: ps.filter((p) => p.split === "dev" && !p.pass).length, examples: ps.slice(0, 4).map((p) => p.corpus + ":" + (p.path ?? p.id)) }; };
  const nfTally = new Map<string, number>();
  for (const p of pages) for (const u of new Set<string>(p.notFound ?? [])) nfTally.set(u.replace(/\d+/g, "N"), (nfTally.get(u.replace(/\d+/g, "N")) ?? 0) + 1);
  const resolverSignals = {
    resolve_failed: sig((p) => p.step === "resolve"),
    broken_images: sig((p) => p.brokenImages > 0),
    img_src_file_path: sig((p) => !!p.gaps?.["img src not a picture"]),
    corpus_file_not_in_sparse_checkout: { ...sig((p) => p.notFound?.length > 0), top: [...nfTally].sort((a, b) => b[1] - a[1]).slice(0, 10) },
    font_loaded_no_file: sig((p) => p.fontNoFile?.length > 0),
    elements_not_in_page_json: sig((p) => p.notInPage > 0),
  };
  const out = {
    generated: new Date().toISOString(), run: RUN, width: W, viewport, xhtml: xhtmlMode,
    note: "pass: lane R's score, the boxes (every compared element within 2 px, no Chrome element missing) and the pixels; pass_boxes: the boxes alone. edges_ok: element share within 2 px (score.ts). Viewport " + viewport + ", XHTML tests served " + xhtmlMode + ".",
    overall: agg(pages),
    corpus: by((p) => p.corpus), corpus_split: by((p) => p.corpus + " " + p.split),
    module: by((p) => p.module), module_split: by((p) => p.module + " " + p.split),
    xhtml_split: { wpt_xhtml: agg(pages.filter((p) => p.xhtml)), wpt_html: agg(pages.filter((p) => p.corpus !== "taffy" && !p.xhtml)) },
    kind: by((p) => p.corpus + " " + (p.kind ?? "taffy") + (p.scripted ? " scripted" : "")),
    compat_mode: by((p) => p.corpus + " " + (p.compat ?? "unknown")),
    group_dev: by((p) => p.group, dev),
    causes_dev: causes(dev.filter((p) => !p.pass)),
    causes_heldout: causes(pages.filter((p) => p.split === "heldout" && !p.pass)).slice(0, 25).map(({ examples, ...r }) => r),
    worklist_paint: worklist("I"), worklist_E: worklist("E"), worklist_R: worklist("R"), unattributed_dev: worklist("triage"), corpus_dev: worklist("corpus"), resolver_signals: resolverSignals,
    gaps_dev: [...gapStats].map(([gap, s]) => ({ gap, pages: s.with, failing: s.fail, fail_pct: +(100 * s.fail / s.with).toFixed(1) })).sort((a, b) => b.failing - a.failing),
    timing: {
      resolve_ms_mean: Math.round(pages.filter((p) => p.resolveMs).reduce((a, p) => a + p.resolveMs, 0) / Math.max(1, pages.filter((p) => p.resolveMs).length)),
      emit_ms_mean: +(pages.filter((p) => p.emitMs != null).reduce((a, p) => a + p.emitMs, 0) / Math.max(1, pages.filter((p) => p.emitMs != null).length)).toFixed(1),
    },
    pages,
  };
  writeFileSync(join(RUN, "report.json"), JSON.stringify(out, null, 1) + "\n");
  writeFileSync(join(RUN, "sheet.html"), sheet(out, byDir));
  console.log(JSON.stringify({ overall: out.overall, corpus_split: out.corpus_split, top: out.causes_dev.slice(0, 15).map((c) => c.cause + " " + c.pages) }, null, 1));
}

const esc = (s: string) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
function shot(dir: string, side: string): string {
  const f = join(dir, "shot." + side + "." + W + ".png");
  return existsSync(f) ? "data:image/png;base64," + readFileSync(f).toString("base64") : "";
}
function sheet(r: any, byDir: Map<string, any>): string {
  const pct = (x: number | null) => (x == null ? "" : (100 * x).toFixed(1) + "%");
  const table = (o: Record<string, any>, label: string) => "<table><tr><th>" + label + "</th><th>pages</th><th>scored</th><th>pass</th><th>edges_ok</th><th>of Chrome</th><th>mae</th><th>not scored</th></tr>" +
    Object.entries(o).map(([k, a]: any) => "<tr><td>" + esc(k) + "</td><td>" + a.pages + "</td><td>" + a.scored + "</td><td>" + a.pass + " (" + a.pass_pct + "%)</td><td>" + pct(a.edges_ok) + "</td><td>" + pct(a.edges_ok_of_chrome) + "</td><td>" + (a.mae ?? "") + "</td><td>" + esc(JSON.stringify(a.not_scored)) + "</td></tr>").join("") + "</table>";
  const wl = (title: string, list: any[]) => "<h2>" + esc(title) + "</h2><p>Ranked by failing dev pages in standards mode; causes seen only on quirks-mode pages come last.</p><table><tr><th>#</th><th>cause</th><th>dev pages (standards / quirks)</th><th>held-out pages</th><th>elements off</th><th>modules</th><th>examples</th></tr>" +
    list.map((c: any) => "<tr><td>" + c.rank + "</td><td>" + esc(c.cause) + (c.quirks_only ? " <b>(quirks only)</b>" : "") + "</td><td>" + c.pages + " (" + (c.standards_pages ?? c.pages) + " / " + (c.quirks_pages ?? 0) + ")</td><td>" + c.heldout_pages + "</td><td>" + c.elements_off + "</td><td>" + esc(JSON.stringify(c.by_module)) + "</td><td class=exs>" + c.examples.slice(0, 3).map(esc).join("<br>") + "</td></tr>").join("") + "</table>";
  const dirOf = (ex: string) => { const [c, rest] = [ex.split(":")[0], ex.slice(ex.indexOf(":") + 1)]; const t = tests.find((t) => t.corpus === c && (c !== "taffy" ? t.path === rest : t.id === rest)); return t?.dir ?? ""; };
  const causeRows = r.causes_dev.slice(0, 15).map((c: any, i: number) => {
    const ex = c.examples.slice(0, 2).map((e: string) => { const d = dirOf(e); const p = byDir.get(d); return "<div class=ex><div class=cap>" + esc(e) + " · edges_ok " + pct(p?.edges_ok ?? null) + "</div>" + (shot(d, "chrome") ? "<img src='" + shot(d, "chrome") + "'><img src='" + shot(d, "flutter") + "'>" : "<i>no shots</i>") + "</div>"; }).join("");
    return "<tr><td>" + (i + 1) + "</td><td>" + esc(c.cause) + "</td><td>" + c.pages + "</td><td>" + c.elements_off + "</td><td>" + esc(JSON.stringify(c.by_module)) + "</td><td class=exs>" + c.examples.map(esc).join("<br>") + "</td></tr><tr><td></td><td colspan=5>" + ex + "</td></tr>";
  }).join("");
  return "<!doctype html><html><head><meta charset=utf-8><title>h2f C1 conformance scorecard</title><style>body{font:13px system-ui;margin:20px;color:#222}table{border-collapse:collapse;margin:8px 0 20px}td,th{border:1px solid #ddd;padding:3px 6px;text-align:left;vertical-align:top}th{background:#f4f4f4}.ex{display:inline-block;margin:4px 12px 4px 0}.ex img{width:300px;border:1px solid #ccc;margin-right:4px}.cap{font-size:11px;color:#555}.exs{font-size:11px}</style></head><body>" +
    "<h1>h2f C1: WPT and Taffy through resolver, emitter and guard</h1><p>" + esc(r.note) + " Viewport " + esc(r.viewport) + ". Generated " + esc(r.generated) + ".</p>" +
    "<h2>Corpus × split</h2>" + table(r.corpus_split, "corpus split") +
    "<h2>Module</h2>" + table(r.module, "module") +
    "<h2>XHTML tests (served " + esc(r.xhtml) + ")</h2>" + table(r.xhtml_split, "") +
    "<h2>Kind</h2>" + table(r.kind, "kind") +
    "<h2>document.compatMode (compat.ts)</h2>" + table(r.compat_mode, "corpus mode") +
    "<h2>Top 15 causes of failing dev pages</h2><p>Images: Chrome left, Flutter right (" + W + " wide).</p><table><tr><th>#</th><th>cause</th><th>pages</th><th>elements off</th><th>modules</th><th>examples</th></tr>" + causeRows + "</table>" +
    wl("Work list: lane E (emitter, css_box)", r.worklist_E) + wl("Work list: lane R (resolver, page.json format)", r.worklist_R) + wl("Not attributed (the score's own cause; no feature or gap found)", r.unattributed_dev.slice(0, 10)) + wl("Corpus (lane I: the sparse checkout lacks a file the page loads)", r.corpus_dev) +
    "<h2>Resolver signals (all pages)</h2><table><tr><th>signal</th><th>pages</th><th>failing dev pages</th><th>examples</th></tr>" + Object.entries(r.resolver_signals).map(([k, s]: any) => "<tr><td>" + esc(k.replace(/_/g, " ")) + "</td><td>" + s.pages + "</td><td>" + s.dev_failing + "</td><td class=exs>" + s.examples.map(esc).join("<br>") + (s.top ? "<br>top: " + esc(s.top.map((x: any) => x[0] + " " + x[1]).join(", ")) : "") + "</td></tr>").join("") + "</table>" +
    "<h2>Emitter gaps on dev pages</h2><table><tr><th>gap</th><th>pages with it</th><th>failing</th><th>fail %</th></tr>" + r.gaps_dev.slice(0, 40).map((g: any) => "<tr><td>" + esc(g.gap) + "</td><td>" + g.pages + "</td><td>" + g.failing + "</td><td>" + g.fail_pct + "</td></tr>").join("") + "</table>" +
    "<h2>Feature groups (dev), worst 60 by pass rate (at least 5 pages)</h2>" + table(Object.fromEntries(Object.entries(r.group_dev).filter(([, a]: any) => a.pages >= 5).sort((a: any, b: any) => a[1].pass_pct - b[1].pass_pct).slice(0, 60)), "group") +
    "</body></html>";
}

if (import.meta.main) {
  if (args[0] === "score") score();
  else if (args[0] === "report") report();
  else { console.error("usage: bun report.ts score|report --run <dir>"); process.exit(64); }
}
