// The style sheets a page applies, as rules in cascade order: the browser's own (ua.css) and the page's (<style> blocks,
// linked sheets and what they @import). Each declaration keeps where it was written; what isn't read gives a message there.
// The page's CSS is read as the resolver serves it: the font map's stand-in put into font lists (standins.ts), the
// stand-in faces declared first, image addresses as picture:<id>.
import UA_CSS from "./ua.css" with { type: "text" };
import UA_SVG_CSS from "./ua-svg.css" with { type: "text" };
import UA_MARKER_CSS from "./ua-marker.css" with { type: "text" };
import { validRegistration } from "./registered.ts";
import postcss, { type AtRule, type ChildNode as CssNode, type Declaration, type Root, type Rule as CssRule } from "postcss";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve as resolvePath } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Site } from "./site.ts";
import { STAND_IN_FACES, standIn } from "./standins.ts";
import { type Compiled, compileList } from "./selectors.ts";
import { mediaMatches, type Env } from "./media.ts";
import { parseContainerQuery, type ContainerQuery } from "./container.ts";
import { expand } from "./expand.ts";
import type { Messages } from "./messages.ts";
import { type Document, type Element, attr, elementChildren, isElement, locOf, tagOf, textContent } from "./parse.ts";

export type Origin = "ua" | "author";
/** unlisted: a presentation hint Chrome applies but CDP marks not parsed (parsedOk false), so the resolver leaves it out of style */
export type Decl = { name: string; value: string; important: boolean; at: string; unlisted?: boolean };
export type Rule = { sels: Compiled[]; decls: Decl[]; origin: Origin; layer: number; src: number; at: string; containers?: ContainerQuery[] };
/** display: the font-display descriptor (auto when not given) */
export type FontFace = { family: string; weight: string; style: string; stretch: string; urls: string[]; at: string; display?: string };
export type Sheets = {
  rules: Rule[];
  fonts: FontFace[];
  keyframes: Record<string, { at: string; text: string; node?: AtRule }>;
  /** (step 5) the style rules inside @starting-style that apply (their @media hold), nested ones with the parent's
   *  selector, in document order */
  starting?: Rule[];
  /** non-whitespace characters of the author CSS (sourceBytes.css) */
  cssBytes: number;
  /** layer names in cascade order (index = Rule.layer); unlayered rules have layer = LAYER_NONE */
  layers: string[];
  /** (M2) @property registrations, by name */
  properties?: Record<string, { syntax: string; inherits: boolean; initial: string | null }>;
  /** CSS Containment 3: whether any @container rule was encountered */
  hasContainer?: boolean;
};
export const LAYER_NONE = 1e6;

/** non-whitespace bytes (UTF-8), as the resolver counts them */
const nonWs = (s: string) => Buffer.byteLength(s.replace(/[ \t\n\r\f]+/g, ""), "utf8");

/** A place in a file: the style block's offset added to a position inside it. */
type Where = { file: string; line0: number; col0: number };
function at(w: Where, n: { source?: { start?: { line: number; column: number } } }): string {
  const s = n.source?.start;
  if (!s) return w.file;
  const line = w.line0 + s.line - 1;
  const col = s.line === 1 ? w.col0 + s.column - 1 : s.column;
  return `${w.file}:${line}:${col}`;
}

type Ctx = {
  origin: Origin;
  where: Where;
  env: Env;
  msgs: Messages;
  out: Sheets;
  layerPrefix: string;
  parentSel: string | null;
  base: string; // the address relative urls resolve against (the sheet's, or the page's for a <style>)
  anon: { n: number };
  site: Site | null;
  seenRule?: { v: boolean };
  ns?: { v: string | null }; // the sheet's default namespace
  depth?: number;
  /** (step 5) inside @starting-style: rules go to Sheets.starting */
  starting?: boolean;
  /** CSS Containment 3: enclosing @container size queries */
  containers?: ContainerQuery[];
  /** Per-page cache of parsed PostCSS roots so repeated reads across widths/schemes skip postcss.parse. */
  astCache?: Map<string, Root>;
  /** Active @import URL stack for cycle detection while still allowing legitimate repeated imports. */
  activeImports?: Set<string>;
};

const MAX_IMPORT_CSS_BYTES = 16 * 1024 * 1024;
const MAX_NESTED_SEL_LEN = 65_536;

/** url() images in a value as picture:<id> (local files of the site); other addresses stay, with a message. */
export function picUrls(value: string, base: string, site: Site | null, msgs: Messages, where: string): string {
  if (!site || !/url\(/i.test(value)) return value;
  return value.replace(/url\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|((?:[^)"'\s\\]|\\.)*))\s*\)/gi, (whole, a?: string, b?: string, c?: string) => {
    const u = (a ?? b ?? c ?? "").replace(/\\(["'()\\ ])/g, "$1").trim();
    if (!u || u.startsWith("#")) return whole;
    if (u.startsWith("picture:")) {
      if (!site.pics.named(u.slice(8))) msgs.add(where, "picture not in the picture store: " + u.slice(0, 120));
      return whole;
    }
    const pic = site.picture(u, base);
    if (!pic) { msgs.add(where, "image not read: " + u.slice(0, 120)); return /^data:/i.test(u) ? "none" : whole; }
    return 'url("' + pic.ref + '")';
  });
}

function layerIndex(out: Sheets, name: string): number {
  let i = out.layers.indexOf(name);
  if (i < 0) { out.layers.push(name); i = out.layers.length - 1; }
  return i;
}

/** CSS Cascade 5 §6.4.2: order layers by hierarchy tree post-order so sublayers
 *  come before their parent's own rules and sublayers declared later under an
 *  earlier parent (`@layer a.b, c, a.d`) stay inside parent `a` before `c`. */
function finalizeLayers(out: Sheets): void {
  if (out.layers.length < 2) return;
  type Node = { full: string; children: Map<string, Node>; order: string[] };
  const root: Node = { full: "", children: new Map(), order: [] };
  for (const full of out.layers) {
    let cur = root;
    let prefix = "";
    for (const seg of full.split(".")) {
      prefix = prefix ? prefix + "." + seg : seg;
      let child = cur.children.get(seg);
      if (!child) {
        child = { full: prefix, children: new Map(), order: [] };
        cur.children.set(seg, child);
        cur.order.push(seg);
      }
      cur = child;
    }
  }
  const ordered: string[] = [];
  const visit = (n: Node) => {
    for (const seg of n.order) visit(n.children.get(seg)!);
    if (n.full) ordered.push(n.full);
  };
  visit(root);
  const newIndex = new Map<string, number>();
  ordered.forEach((nm, idx) => newIndex.set(nm, idx));
  const remap = out.layers.map((nm) => newIndex.get(nm)!);
  for (const r of out.rules) if (r.layer !== LAYER_NONE) r.layer = remap[r.layer]!;
  if (out.starting) for (const r of out.starting) if (r.layer !== LAYER_NONE) r.layer = remap[r.layer]!;
  out.layers = ordered;
}

function nestSel(sel: string, parent: string | null): string | null {
  if (!parent) return sel.length > MAX_NESTED_SEL_LEN ? null : sel;
  if (parent.length > MAX_NESTED_SEL_LEN) return null;
  const wrap = ":is(" + parent + ")";
  const parts = splitTop(sel);
  const out: string[] = [];
  let total = 0;
  for (const x of parts) {
    let expanded: string;
    if (x.includes("&")) {
      const ampCount = x.split("&").length - 1;
      if (total + x.length + ampCount * wrap.length > MAX_NESTED_SEL_LEN) return null;
      expanded = x.replace(/&/g, wrap);
    } else {
      if (total + wrap.length + 1 + x.length > MAX_NESTED_SEL_LEN) return null;
      expanded = wrap + " " + x;
    }
    total += expanded.length + 2;
    if (total > MAX_NESTED_SEL_LEN) return null;
    out.push(expanded);
  }
  return out.join(", ");
}
export function splitTop(value: string): string[] {
  const out: string[] = [];
  let d = 0, start = 0, q: string | null = null;
  for (let i = 0; i < value.length; i++) {
    const c = value[i];
    if (q) { if (c === "\\") i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'") q = c;
    else if (c === "(" || c === "[") d++;
    else if (c === ")" || c === "]") d--;
    else if (c === "," && d === 0) { out.push(value.slice(start, i).trim()); start = i + 1; }
  }
  out.push(value.slice(start).trim());
  return out;
}

/** pics: url() images as pictures (not for @font-face descriptors, whose src names fonts) */
function declsOf(nodes: CssNode[] | undefined, c: Ctx, pics = true): Decl[] {
  const out: Decl[] = [];
  for (const n of nodes ?? []) if (n.type === "decl") {
    const d = n as Declaration;
    const w = at(c.where, d);
    // html.css's li { text-align: match-parent }: Chrome 156's parser drops it in its own sheet too
    if (c.origin === "ua" && /\bmatch-parent\b/i.test(d.value)) continue;
    const value = c.origin === "author" && pics ? picUrls(d.value.trim(), c.base, c.site, c.msgs, w) : d.value.trim();
    out.push({ name: d.prop.startsWith("--") ? d.prop : d.prop.toLowerCase(), value, important: !!d.important, at: w });
  }
  return out;
}

/** The blink-feature() switches Chrome 156 has on, as its UA sheet sees them (probed: a table's border colour is
 *  currentcolor, area is display: none, [unbounded] is hidden; menulist stays inline, AppearanceBase stays off). */
const BLINK_FEATURES = new Set(["TableDefaultBorderColorCurrentColor", "HTMLAreaElementDisplayNone", "UnboundedElement", "OverlayProperty", "OverlayGlobalRuleRemoval"]);
/** @supports: a declaration Chrome accepts, selector(), not / and / or; blink-feature() in the UA sheet only. */
function supports(cond: string, ua = false): boolean {
  const s = cond.trim();
  if (/^not\s*(?=\(|selector\(|font-tech\(|font-format\(|blink-feature\()/i.test(s)) {
    return !supports(s.replace(/^not\s*/i, ""), ua);
  }
  const bfTop = /^blink-feature\(\s*([A-Za-z0-9]+)\s*\)$/i.exec(s);
  if (bfTop) return ua && BLINK_FEATURES.has(bfTop[1]!);
  const parts: string[] = [];
  const ops: string[] = [];
  let d = 0, start = -1;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (d === 0) {
      const fnStart = /^(?:selector|font-tech|font-format|blink-feature)\(/i.exec(s.slice(i));
      if (fnStart) {
        start = i;
        i += fnStart[0].length - 1;
        d = 1;
        continue;
      }
    }
    if (c === "(") { if (d === 0) start = i; d++; }
    else if (c === ")") { d--; if (d === 0 && start >= 0) { parts.push(s.slice(start, i + 1)); start = -1; } }
    else if (d === 0) { const o = /^\s*(and|or)\s+/i.exec(s.slice(i)); if (o) { ops.push(o[1]!.toLowerCase()); i += o[0].length - 1; } }
  }
  if (!parts.length) return false;
  const one = (p: string): boolean => {
    const selDirect = /^selector\((.*)\)$/is.exec(p);
    if (selDirect) {
      const res = compileList(selDirect[1]!);
      return res.dropped.length === 0 && res.ok.length > 0;
    }
    const bfDirect = /^blink-feature\(\s*([A-Za-z0-9]+)\s*\)$/i.exec(p);
    if (bfDirect) return ua && BLINK_FEATURES.has(bfDirect[1]!);
    if (/^(?:font-tech|font-format)\(/i.test(p)) return true;
    if (!p.startsWith("(") || !p.endsWith(")")) return false;
    const inner = p.slice(1, -1).trim();
    if (inner.startsWith("(") || /^not\s/i.test(inner) || /^(?:blink-feature|selector|font-tech|font-format)\(/i.test(inner)) return supports(inner, ua);
    const k = inner.indexOf(":");
    if (k < 0) return false;
    const name = inner.slice(0, k).trim(), value = inner.slice(k + 1).trim();
    if (name.startsWith("--")) return true;
    return expand(name, value).length > 0;
  };
  const vals = parts.map(one);
  return ops.includes("or") ? vals.some(Boolean) : vals.every(Boolean);
}

function emitDeclBatch(batch: Declaration[], selText: string, comp: ReturnType<typeof compileList>, c: Ctx, fallbackWhere: string) {
  if (!batch.length || !comp.ok.length) return;
  const decls = declsOf(batch, c);
  if (!decls.length) return;
  const layer = c.layerPrefix ? layerIndex(c.out, c.layerPrefix) : LAYER_NONE;
  const into = c.starting ? (c.out.starting ??= []) : c.out.rules;
  into.push({
    sels: comp.ok,
    decls,
    origin: c.origin,
    layer,
    src: into.length,
    at: fallbackWhere || at(c.where, batch[0]!),
    ...(c.containers?.length ? { containers: c.containers } : {}),
  });
}

function walk(nodes: CssNode[] | undefined, c: Ctx) {
  // Emit declarations interleaved with nested rules in exact CSS Nesting 1 source order.
  const parentComp = c.parentSel !== null && (nodes ?? []).some((n) => n.type === "decl")
    ? compileList(c.parentSel, c.ns?.v ?? null)
    : null;
  let pendingParentDecls: Declaration[] = [];
  const flushParentDecls = () => {
    if (pendingParentDecls.length && parentComp && c.parentSel !== null) {
      emitDeclBatch(pendingParentDecls, c.parentSel, parentComp, c, at(c.where, pendingParentDecls[0]!));
    }
    pendingParentDecls = [];
  };
  for (const n of nodes ?? []) {
    if (n.type === "comment") continue;
    if (n.type === "decl") {
      if (parentComp) pendingParentDecls.push(n as Declaration);
      continue;
    }
    flushParentDecls();
    if (n.type === "rule") {
      if (c.seenRule) c.seenRule.v = true;
      const r = n as CssRule;
      const where = at(c.where, r);
      const selText = nestSel(r.selector, c.parentSel);
      if (selText === null) {
        if (c.origin === "author") c.msgs.add(where, "nested selector exceeded maximum length (" + MAX_NESTED_SEL_LEN + " chars); skipped");
        continue;
      }
      const comp = compileList(selText, c.ns?.v ?? null);
      if (c.origin === "author") for (const d of comp.dropped) c.msgs.add(where, "selector not matched: " + d.text + " (" + d.why + ")");
      const children = r.nodes ?? [];
      let declBatch: Declaration[] = [];
      let emittedFirst = false;
      const flushRuleDecls = () => {
        if (declBatch.length) {
          emitDeclBatch(declBatch, selText, comp, c, emittedFirst ? at(c.where, declBatch[0]!) : where);
          emittedFirst = true;
          declBatch = [];
        }
      };
      for (const ch of children) {
        if (ch.type === "comment") continue;
        if (ch.type === "decl") {
          declBatch.push(ch as Declaration);
        } else {
          flushRuleDecls();
          walk([ch], { ...c, parentSel: selText });
        }
      }
      flushRuleDecls();
      continue;
    }
    if (n.type !== "atrule") continue;
    const a = n as AtRule;
    const name = a.name.toLowerCase();
    const where = at(c.where, a);
    if (name === "import") {
      if (c.seenRule?.v) { c.msgs.add(where, "@import after other rules: ignored, as Chrome does"); continue; }
      importSheet(a, c, where);
      continue;
    }
    if (c.seenRule && name !== "charset" && !(name === "layer" && !a.nodes)) c.seenRule.v = true;
    if (name === "media") { c.env.mediaRules?.push(a.params); if (mediaMatches(a.params, c.env, c.origin === "author" ? c.msgs : undefined, where)) walk(a.nodes, c); else seenUnder(a.nodes, c.env); continue; }
    if (name === "container") {
      const cq = parseContainerQuery(a.params, c.origin === "author" ? c.msgs : undefined, where);
      if (cq.expr) {
        c.out.hasContainer = true;
        walk(a.nodes, { ...c, containers: [...(c.containers ?? []), cq] });
      }
      continue;
    }
    if (name === "supports") { if (supports(a.params, c.origin === "ua")) walk(a.nodes, c); else seenUnder(a.nodes, c.env); continue; }
    if (name === "layer") {
      const names = a.params.split(",").map((x) => x.trim()).filter(Boolean);
      if (!a.nodes) { for (const nm of names) layerIndex(c.out, c.layerPrefix ? c.layerPrefix + "." + nm : nm); continue; }
      const nm = names[0] ?? "(anonymous " + c.anon.n++ + ")";
      walk(a.nodes, { ...c, layerPrefix: c.layerPrefix ? c.layerPrefix + "." + nm : nm });
      continue;
    }
    if (name === "font-face") {
      const ds = declsOf(a.nodes, c, false);
      const get = (p: string) => ds.findLast((d) => d.name === p)?.value;
      const fam = (get("font-family") ?? "").replace(/^["']|["']$/g, "");
      const src = get("src") ?? "";
      // Skip sources in unsupported formats (e.g. embedded OpenType) before picking a local file.
      const supported = splitTop(src).filter(item => {
        const format = /\bformat\(\s*["']?([^"'\s)]+)["']?\s*\)/i.exec(item);
        return !format || /^(?:woff2?|truetype|opentype|collection)(?:-variations)?$/i.test(format[1]!);
      }).join(",");
      const urls = [...supported.matchAll(/url\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s]*))\s*\)/g)].map((m) => m[1] ?? m[2] ?? m[3] ?? "").map((u) => {
        if (!c.site) return /^[a-z]+:/i.test(u) ? u : /^file:/.test(c.base) ? fileURLToPath(new URL(u, c.base)) : u;
        const abs = c.site.abs(u, c.base);
        return (abs && c.site.fileOf(abs)) ?? abs ?? u;
      });
      c.out.fonts.push({ family: fam, weight: get("font-weight") ?? "normal", style: get("font-style") ?? "normal", stretch: get("font-stretch") ?? "normal", urls, at: where, display: (get("font-display") ?? "auto").toLowerCase() });
      continue;
    }
    // the last @keyframes of a name whose @media hold wins (CSS Animations 1)
    if (name === "keyframes" || name === "-webkit-keyframes") {
      const kf = c.astCache ? a.clone() : a;
      if (c.origin === "author") kf.walkDecls((d) => {
        d.value = picUrls(d.value, c.base, c.site, c.msgs, at(c.where, d));
      });
      c.out.keyframes[kf.params.trim().replace(/^["']|["']$/g, "")] = { at: where, text: kf.toString(), node: kf };
      continue;
    }
    // (step 5) @starting-style: its rules are the style an element starts from on its first render
    if (name === "starting-style") { if (c.origin === "author") walk(a.nodes, { ...c, starting: true }); continue; }
    if (name === "namespace") {
      const m = /^\s*(?:url\(\s*["']?([^"')]*)["']?\s*\)|"([^"]*)"|'([^']*)')\s*$/i.exec(a.params);
      if (m && c.ns) c.ns.v = m[1] ?? m[2] ?? m[3] ?? null;
      else if (c.origin === "author") c.msgs.add(where, "@namespace with a prefix not read");
      continue;
    }
    if (name === "charset") continue;
    // @property: valid with syntax and inherits, and an initial value that matches the syntax and is computationally
    // independent, unless the syntax is "*" (CSS Properties and Values 1; registered.ts)
    if (name === "property") {
      const ds = declsOf(a.nodes, c, false);
      const get = (p: string) => ds.find((d) => d.name === p)?.value?.trim();
      const syntax = get("syntax")?.replace(/^["']|["']$/g, "");
      const inh = get("inherits")?.toLowerCase();
      const init = get("initial-value");
      const pname = a.params.trim();
      if (pname.startsWith("--") && syntax !== undefined && (inh === "true" || inh === "false") && validRegistration(syntax, init ?? null)) {
        (c.out.properties ??= {})[pname] = { syntax, inherits: inh === "true", initial: init ?? null };
      } else if (c.origin === "author") c.msgs.add(where, "@property " + pname + " not valid (left out, as Chrome does)");
      continue;
    }
    if (c.origin === "author") c.msgs.add(where, "@" + name + " not read (rules inside left out)");
  }
  flushParentDecls();
}

/** The media texts inside a group rule that does not hold: the CSSOM keeps its rules, so the width ranges count them. */
function seenUnder(nodes: CssNode[] | undefined, env: Env) {
  if (!env.seen) return;
  for (const n of nodes ?? []) {
    if (n.type === "atrule" && (n as AtRule).name.toLowerCase() === "media") { env.seen.push((n as AtRule).params); env.mediaRules?.push((n as AtRule).params); }
    if ((n as any).nodes) seenUnder((n as any).nodes, env);
  }
}
/** @import url [layer|layer(name)] [supports(...)] [media]: the imported sheet's rules in place. */
function importSheet(a: AtRule, c: Ctx, where: string) {
  if (!c.site) { c.msgs.add(where, "@import not read here"); return; }
  if ((c.depth ?? 0) > 8) { c.msgs.add(where, "@import nested too deep"); return; }
  let p = a.params.trim();
  const m = /^(?:url\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s]*))\s*\)|"([^"]*)"|'([^']*)')\s*/i.exec(p);
  if (!m) { c.msgs.add(where, "@import address not read: " + p); return; }
  const href = m[1] ?? m[2] ?? m[3] ?? m[4] ?? m[5] ?? "";
  p = p.slice(m[0].length);
  let layer: string | null = null;
  const lm = /^layer(?:\(\s*([^)]*?)\s*\))?(?=\s|$)\s*/i.exec(p);
  if (lm) { layer = lm[1] ?? "(anonymous " + c.anon.n++ + ")"; p = p.slice(lm[0].length); }
  if (/^supports\(/i.test(p)) {
    let d = 0, i = 0;
    for (; i < p.length; i++) { if (p[i] === "(") d++; else if (p[i] === ")" && --d === 0) break; }
    const cond = p.slice(9, i);
    p = p.slice(i + 1).trim();
    if (!supports(/^\s*\(|^\s*not\s|^\s*selector\(/i.test(cond) ? cond : "(" + cond + ")")) return;
  }
  if (p) {
    c.env.seen?.push(p);
    c.env.mediaRules?.push(p);
    if (!mediaMatches(p, c.env, c.msgs, where)) return;
  }
  const abs = c.site.abs(href, c.base);
  if (!abs) { c.msgs.add(where, "@import address not read: " + href); return; }
  if (c.activeImports?.has(abs)) { c.msgs.add(where, "@import cycle ignored: " + href); return; }
  if (c.out.cssBytes > MAX_IMPORT_CSS_BYTES) { c.msgs.add(where, "@import byte limit exceeded"); return; }
  const got = c.site.sheet(abs, c.msgs, where);
  if (!got) return;
  readSheet(got.google || !c.site?.standIns ? got.text : standIn(got.text, "'"), got.url, got.counted, { ...c, layerPrefix: layer === null ? c.layerPrefix : c.layerPrefix ? c.layerPrefix + "." + layer : layer, depth: (c.depth ?? 0) + 1 });
}
/** One sheet (its text as served) walked in place, its source bytes counted. */
function readSheet(served: string, url: string, counted: string, c: Ctx) {
  if (c.activeImports?.has(url)) { c.msgs.add(url, "@import cycle ignored: " + url); return; }
  if (c.out.cssBytes > MAX_IMPORT_CSS_BYTES) { c.msgs.add(url, "@import byte limit exceeded"); return; }
  c.out.cssBytes += nonWs(counted);
  const file = c.site?.fileOf(url) ?? url;
  const cacheKey = file + "\0" + served;
  let root = c.astCache?.get(cacheKey);
  if (!root) {
    try { root = postcss.parse(served, { from: file }); } catch (e) { c.msgs.add(file, "stylesheet not parsed: " + (e as Error).message); return; }
    c.astCache?.set(cacheKey, root);
  }
  const nextActive = new Set(c.activeImports);
  nextActive.add(url);
  walk(root.nodes, { ...c, where: { file, line0: 1, col0: 1 }, base: url, parentSel: null, seenRule: { v: false }, ns: { v: null }, activeImports: nextActive });
}

// ------------------------------------------------------------------------------------------- the browser's sheet
let uaRoot: Root | null = null;
let uaMarkerRoot: Root | null = null;
let uaSvgRoot: Root | null = null;
const uaCache = new Map<string, Sheets>();
export function uaSheets(env: Env, msgs: Messages): Sheets {
  const key = env.width + "x" + env.height;
  const hit = uaCache.get(key);
  if (hit) return hit;
  // html.css writes the quirks-mode em as 1__qem (Chrome's parser reads it as em)
  if (!uaRoot) uaRoot = postcss.parse(UA_CSS.replace(/__qem\b/g, "em"), { from: "ua.css" });
  // The multi-field date/time control sheet is loaded separately from html.css.
  const dateCursor = 'input[type="date" i], input[type="datetime-local" i], input[type="month" i], input[type="time" i], input[type="week" i] { cursor: default }';
  const out: Sheets = { rules: [], fonts: [], keyframes: {}, cssBytes: 0, layers: [] };
  if (!uaSvgRoot) uaSvgRoot = postcss.parse(UA_SVG_CSS, { from: "ua-svg.css" });
  if (!uaMarkerRoot) uaMarkerRoot = postcss.parse(UA_MARKER_CSS, { from: "ua-marker.css" });
  const base = "file:///h2f-ua/";
  walk(uaRoot.nodes, { origin: "ua", where: { file: "ua.css", line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base, site: null, anon: { n: 0 }, ns: { v: null } });
  walk(uaSvgRoot.nodes, { origin: "ua", where: { file: "ua-svg.css", line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base, site: null, anon: { n: 0 }, ns: { v: null } });
  walk(uaMarkerRoot.nodes, { origin: "ua", where: { file: "ua-marker.css", line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base, site: null, anon: { n: 0 }, ns: { v: null } });
  walk(postcss.parse(dateCursor).nodes, { origin: "ua", where: { file: "multi-field date/time controls", line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base, site: null, anon: { n: 0 }, ns: { v: null } });
  finalizeLayers(out);
  uaCache.set(key, out);
  return out;
}

// ------------------------------------------------------------------------------------------- the page's sheets
/** The page's <style> blocks and linked sheets in document order, after the font map's stand-in faces. */
export function authorSheets(doc: Document, file: string, env: Env, msgs: Messages, site: Site | null = null, astCache?: Map<string, Root>, extraCss: string[] = []): Sheets {
  const out: Sheets = { rules: [], fonts: [], keyframes: {}, cssBytes: 0, layers: [] };
  const base = site ? site.baseUrl : pathToFileURL(file).href;
  // the stand-in rule (--stand-ins): native's faces declared ahead of the page's own, from the folder given
  if (site?.standIns) for (const f of STAND_IN_FACES) {
    const file = join(site.standIns, f.file);
    if (!existsSync(file)) msgs.add("fontmap.json", "stand-in face " + f.family + " " + f.weight + ": no " + f.file + " in " + site.standIns);
    out.fonts.push({ family: f.family, weight: f.weight, style: f.style, stretch: f.stretch ?? "normal", urls: [file], at: "fontmap.json", display: "swap" });
  }
  const anon = { n: 0 };
  const visit = (el: Element) => {
    const t = tagOf(el);
    if (t === "template") return;
    if (t === "style") {
      const media = attr(el, "media");
      const l = locOf(el);
      const where0 = l ? `${file}:${l.line}:${l.col}` : file;
      const text = textContent(el);
      if (media) {
        env.seen?.push(media);
        env.mediaRules?.push(media);
        if (!mediaMatches(media, env, msgs, where0)) return;
      }
      out.cssBytes += nonWs(text);
      const tl = (el.children[0] as any)?.sourceCodeLocation;
      const where: Where = { file, line0: tl ? tl.startLine : l?.line ?? 1, col0: tl ? tl.startCol : l?.col ?? 1 };
      const served = site?.standIns ? standIn(text, '"') : text;
      const cacheKey = where0 + "\0" + served;
      let root = astCache?.get(cacheKey);
      if (!root) {
        try { root = postcss.parse(served, { from: file }); } catch (e) { msgs.add(where0, "style block not parsed: " + (e as Error).message); return; }
        astCache?.set(cacheKey, root);
      }
      walk(root.nodes, { origin: "author", where, env, msgs, out, layerPrefix: "", parentSel: null, base, anon, site, seenRule: { v: false }, ns: { v: null }, astCache });
      return;
    }
    if (t === "link" && /(^|\s)stylesheet(\s|$)/i.test(attr(el, "rel") ?? "")) {
      const l = locOf(el);
      const where0 = l ? `${file}:${l.line}:${l.col}` : file;
      const href = attr(el, "href");
      if (/(^|\s)alternate(\s|$)/i.test(attr(el, "rel") ?? "") || attr(el, "disabled") !== null || !href?.trim()) return;
      if (!site) { msgs.add(where0, "linked stylesheet not read (no site): " + href); return; }
      const media = attr(el, "media");
      if (media) {
        env.seen?.push(media);
        env.mediaRules?.push(media);
        if (!mediaMatches(media, env, msgs, where0)) return;
      }
      const abs = site.abs(href, base);
      const got = abs ? site.sheet(abs, msgs, where0) : null;
      if (!got) return;
      readSheet(got.google || !site.standIns ? got.text : standIn(got.text, "'"), got.url, got.counted, { origin: "author", where: { file, line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base, anon, site, astCache });
      return;
    }
    if (t === "svg") {
      // an svg's own <style> styles the page too
      for (const k of elementChildren(el)) visit(k);
      return;
    }
    for (const k of elementChildren(el)) visit(k);
  };
  for (const k of elementChildren(doc)) visit(k);
  for (const cssPath of extraCss) {
    const absPath = resolvePath(cssPath);
    if (!existsSync(absPath)) {
      msgs.add(cssPath, "extra stylesheet not found: " + cssPath);
      continue;
    }
    let text = readFileSync(absPath, "utf8");
    if (text.startsWith("\ufeff")) text = text.slice(1);
    const cssUrl = site ? site.urlOfFile(absPath) : pathToFileURL(absPath).href;
    readSheet(
      site?.standIns ? standIn(text, "'") : text,
      cssUrl,
      text,
      { origin: "author", where: { file: absPath, line0: 1, col0: 1 }, env, msgs, out, layerPrefix: "", parentSel: null, base: cssUrl, anon, site, astCache },
    );
  }
  finalizeLayers(out);
  return out;
}

/** A style attribute's declarations. */
export function inlineDecls(el: Element, file: string, msgs: Messages, site: Site | null = null): Decl[] {
  const s = attr(el, "style");
  if (s === null || !s.trim()) return [];
  const l = (el as any).sourceCodeLocation?.attrs?.style;
  const where = l ? `${file}:${l.startLine}:${l.startCol}` : file;
  if (!site) return declList(s, where, msgs);
  return declList(site.standIns ? standIn(s, '"') : s, where, msgs).map((d) => ({ ...d, value: picUrls(d.value, site.baseUrl, site, msgs, where) }));
}
/** A declaration list read with CSS's error recovery: each part up to a top-level ";" is a declaration when it is
 * <name>: <value>; a part that isn't is dropped (with a message) and the rest are kept, as browsers do. */
export function declList(s: string, where: string, msgs: Messages): Decl[] {
  const out: Decl[] = [];
  let depth = 0, q: string | null = null, start = 0;
  const text = s.replace(/\/\*[\s\S]*?\*\//g, " ");
  for (let i = 0; i <= text.length; i++) {
    const c = text[i];
    if (q) { if (c === "\\") i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'") q = c;
    else if (c === "(" || c === "[" || c === "{") depth++;
    else if (c === ")" || c === "]" || c === "}") depth--;
    else if ((c === ";" && depth <= 0) || i === text.length) {
      const d = text.slice(start, i).trim();
      start = i + 1;
      if (!d) continue;
      const m = /^(--[\w-]*|-?[a-zA-Z][\w-]*)\s*:([\s\S]*)$/.exec(d);
      if (!m) { msgs.add(where, "declaration not read: " + d.slice(0, 80)); continue; }
      let value = m[2]!.trim();
      const important = /!\s*important\s*$/i.test(value);
      value = value.replace(/\s*!\s*important\s*$/i, "");
      out.push({ name: m[1]!.startsWith("--") ? m[1]! : m[1]!.toLowerCase(), value, important, at: where });
    }
  }
  return out;
}
export { isElement, nonWs };
