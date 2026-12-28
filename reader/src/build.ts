// page.json (FORMAT v2.5, the Chrome resolver's meaning) from an HTML file, read without a browser.
import { counterStyle, markerText, representation } from "./counters.ts";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, readSync, renameSync, writeFileSync } from "node:fs";
import { serializeOuter } from "parse5";
import { adapter } from "parse5-htmlparser2-tree-adapter";
import { svgMarkup, svgTextRuns, type SvgCtx } from "./svg";
import { coverageOf, fontInfo } from "./cmap.ts";
import { fallbackClass, sysCoverage, systemFallback } from "./fallback.ts";
import { authorSheets, inlineDecls, nonWs, uaSheets } from "./sheets.ts";
import { candsFor, customProps, hintsOf, resolveVars, varSource, subst, physical, setRegistered, winners, type Cand, type ContainerCtx, type WinnerOut } from "./cascade.ts";
import { containerQueriesMatch, containerQueryResiduals, estimateBox, resolveContainerUnits, type BoxEst, type ContainerQuery } from "./container.ts";
import { clearFontPending, fontPending } from "./registered.ts";
import { compileList, compileTokens, disabledEl as isEffectivelyDisabled, menuSelect, selectSize, setForce, type Compiled, type Force } from "./selectors.ts";
import type { Rule } from "./sheets.ts";
import type { AtRule, Root } from "postcss";
import { analyseTokens, ORDER, tokensHaveAttribute, tokensHaveState } from "./states.ts";
import { INHERITED, setFaceMetrics, setScheme, setViewport, topLevelItems, type Style, type FaceMetrics } from "./computed.ts";
import { expand } from "./expand.ts";
import { parts, splitComma, tokenize } from "./values.ts";
import {
  combineMediaPreds,
  exactWidthBounds,
  extractMediaPredicates,
  hasColorSchemeQuery,
  hasViewportHeightOrOrientationQuery,
  inWidthRange,
  mediaPredImplies,
  serializeMediaPred,
  widthRanges,
  type Env,
  type MediaPred,
  type WidthRange,
} from "./media.ts";
import { densityAdjusted, imageCandidate } from "./srcset.ts";
import { layerKeys } from "./state_layers.ts";
import { Messages } from "./messages.ts";
import { ORIGIN, Site } from "./site.ts";
import { basename, dirname, resolve } from "node:path";
import { createHash } from "node:crypto";
import SYSFONTS from "./sysfonts.json" with { type: "json" };
import { Element as DomElement, Text as DomText } from "domhandler";
import { type AnyNode, type Document, type Element, attr, documentElement, elementChildren, getById, isElement, isText, locOf, parentElement, parseHtml, parseXhtml, isXhtmlPath, tagOf, textContent } from "./parse.ts";
import { isJsxPath, lowerJsxFile, prepareTailwind, type ComponentDeclInfo } from "./jsx/index.ts";
import { parseEventBindings } from "./jsx/events.ts";

const SKIP_TAGS = new Set(["script", "style", "noscript", "template", "meta", "link", "title", "head", "base"]);
const FALLBACK_HOSTS = new Set(["video", "audio", "canvas", "iframe", "meter", "progress"]);
const ATTRS = ["id", "src", "alt", "href", "role", "aria-label", "aria-current", "aria-selected", "aria-pressed",
  "aria-expanded", "aria-controls", "aria-checked", "aria-disabled", "title", "name", "type", "value", "placeholder",
  "checked", "disabled", "selected", "multiple", "readonly", "required", "rows", "cols", "min", "max", "step",
  "maxlength", "size", "for", "class", "colspan", "rowspan", "open", "hidden", "data-state",
  "target", "download", "rel", "referrerpolicy", "action", "method", "enctype", "form", "formaction", "formmethod",
  "formtarget", "formenctype",
  "popover", "popovertarget", "popovertargetaction", "commandfor", "command", "closedby", "low", "high", "optimum",
  "poster", "aria-labelledby", "aria-describedby", "aria-hidden", "lang", "dir", "tabindex"];
const CONTROL_TAGS = new Set(["input", "textarea", "select", "button", "progress", "meter", "output", "video", "audio"]);
const TEXTUAL_INPUT = new Set(["text", "search", "url", "tel", "email", "password", "number"]);
const ICON_ATTRS = ["name", "size", "color", "weight"];
export const TEXT_PROPS = [
  "font-family", "font-size", "font-weight", "font-style", "font-stretch", "line-height", "color",
  "letter-spacing", "word-spacing", "white-space", "white-space-collapse", "text-wrap-mode", "text-wrap-style",
  "font-variation-settings", "font-feature-settings", "font-variant-numeric", "font-variant-caps",
  "font-variant-ligatures", "font-kerning", "font-optical-sizing", "font-synthesis", "text-align", "text-align-last",
  "text-transform", "text-indent", "text-shadow", "text-rendering", "-webkit-font-smoothing", "overflow-wrap",
  "word-break", "line-break", "hyphens", "tab-size", "direction", "writing-mode", "visibility",
  "-webkit-text-stroke-width", "-webkit-text-stroke-color", "-webkit-text-fill-color",
];
const PIC_PREFIX = "http://h2f.local/__h2f/pic/";
const BENCH_PIC = /(?:https?:\/\/[^\s"'()]*?)?\/api\/runs\/[^/\s"'()]+\/pictures\/([0-9a-zA-Z_-]+)(?:\?[^\s"'()]*)?/g;
const unPic = (s: string) => s.split(PIC_PREFIX).join("picture:").replace(BENCH_PIC, "picture:$1");
const OPEN_QUOTE = String.fromCodePoint(0x201c), CLOSE_QUOTE = String.fromCodePoint(0x201d);

/** siteRoot: the directory served as the site (root-relative addresses), default the page's; fontsDir: the resolver's
 * font store, read for its Google Fonts cache; picsDir: where picture files are copied (none: ids and sizes only). */
export type ReadOpts = { viewport: { width: number; height: number }; boardId?: string; siteRoot?: string; fontsDir?: string; picsDir?: string; standIns?: string;
  /** the read's preferred colour scheme; readPage writes the scheme:dark entries unless it is "light" (--no-scheme) */
  scheme?: "light" | "dark";
  /** (M2) the widths a range is resolved at when one lies inside it (the oracle widths; default 390, 768, 1440); ranges: false reads the base only */
  widths?: number[]; ranges?: boolean;
  /** (step 4) states: false leaves the states out (--no-states) */
  states?: boolean;
  /** Ordered standalone CSS files appended after document stylesheets (each resolved with its own URL). */
  extraCss?: string[];
  /** For `.jsx`/`.tsx` inputs: compile Tailwind CSS v4 utilities in-process (default true). */
  tailwind?: boolean;
  /** For `.jsx`/`.tsx` inputs: optional exported component name to render instead of the default export. */
  componentName?: string };
/** One reading at one width. allText: every node's computed text as textAll (a range pass diffs it); keepWs: whitespace
 *  runs another range keeps (parent id/child index); svgText: an svg's computed text as textAll too (a state entry
 *  compares an svg's currentColor text; a plain range entry does not). */
type OnceOpts = {
  allText?: boolean;
  keepWs?: Set<string>;
  svgText?: boolean;
  containerSigOnly?: boolean;
  deferHeightQueries?: boolean;
  mediaPredicates?: Set<string>;
};
type PlannedOwner = {
  id: string;
  states: string[];
  pairs?: [string, string][];
  base: Record<"checked" | "disabled" | "placeholderShown" | "open" | "modal" | "popoverOpen" | "indeterminate", boolean | null>;
};
type StatePlan = { owners: PlannedOwner[]; checkedChains: string[][] };
/** faces: the fonts entries, each with its @font-face index (null: a system face) */
type Once = { page: any; messages: Messages; media: string[]; mediaRules: string[]; wsKeys: Set<string>; faces: { f: any; order: number | null }[];
  /** (step 4) a condition's node outputs (probe), the owners (plan), a condition's force (condOf), declared openers and closers */
  probe: (c: any, extra?: Iterable<string>, all?: boolean) => ProbeOut; plan: (declared: Set<string>) => StatePlan; condOf: (owners: { id: string; states: string[] }[]) => any;
  declaredOpeners: () => Record<string, string[]>; declaredClosers: (key: string) => string[];
  /** the component states of a JSX screen, and what sets them */
  componentStates: (index: Map<string, any>) => ComponentStates;
  /** every node of the read (a whole-page condition: the dark scheme), svgs with their inside transition */
  everything: () => ProbeOut;
  hasContainer: boolean;
  containerThresholds: number[];
  containerSig: string;
  containerResiduals: Map<string, number>;
  hasWidthFluidFontSize: boolean };
/** A component state of a JSX screen (jsx/state.ts): the `:checked` key each value but the initial one is held by. */
type ComponentState = { name: string; owner: string; initial: unknown; values: { value: unknown; key: string }[] };
type ComponentStates = { states: ComponentState[]; openers: Record<string, string[]>; closers: Record<string, string[]> };
/** (step 4) a condition's truth: node outputs of what was built again, the elements whose style is taken (built), and
 *  those the condition reaches (affected: the text under them and their svgs are taken) */
type ProbeOut = { out: Map<string, any>; built: Set<string>; affected: Set<string> };
type ElState = { cands: Cand[]; customs: Map<string, string>; w: WinnerOut; cs: Style; textMemo?: Record<string, string> };

type PageCache = {
  buf: Buffer;
  html: string;
  doc: Document;
  docEl: Element;
  root: Element;
  ids: Map<Element, string>;
  fallbackHosts: Set<string>;
  allEls: Element[];
  elOf: Map<string, Element>;
  byIdAttrMap: Map<string, Element>;
  svgBytes: number;
  sources: string[];
  fragmentTargets: Set<string>;
  cssAstCache: Map<string, Root>;
  baseHref: string | null;
  components?: Record<string, { props: string[]; callbacks: string[] } & Pick<ComponentDeclInfo, "source" | "defaults" | "propTypes" | "variants" | "callbackParams">>;
  jsxWarnings?: { at: string; what: string }[];
};

const compileOne = (text: string): Compiled | null => { const r = compileList(text); return r.ok.length === 1 && !r.dropped.length ? r.ok[0]! : null; };
const FOCUSABLE_SELS = compileList('a[href], area[href], button, input:not([type=hidden]), select, textarea, summary, [tabindex], [contenteditable=""], [contenteditable=true], iframe, audio[controls], video[controls]').ok;
const DISABLED_SEL = compileOne(":disabled")!;
const PLACEHOLDER_SEL = compileOne(":placeholder-shown")!;
const CHECKED_SEL = compileOne(":checked")!;

function mapsDiffer(a: Map<string, string> | undefined, b: Map<string, string> | undefined): boolean {
  if (a === b) return false;
  if (!a || !b) return true;
  if (a.size !== b.size) return true;
  for (const [k, v] of a) if (b.get(k) !== v) return true;
  return false;
}

function buildPageCacheFromHtml(html: string, isXhtml: boolean, boardId?: string): PageCache {
  const buf = Buffer.from(html, "utf8");
  const doc = isXhtml ? parseXhtml(html) : parseHtml(html);
  const docEl = documentElement(doc);
  if (!docEl) throw new Error("no html element");
  const board = getById(doc, boardId ?? "h2f-board");
  let root: Element = docEl;
  if (board) {
    const kids = elementChildren(board);
    if (kids.length !== 1) throw new Error("the board holds " + kids.length + " elements, not one root");
    root = kids[0]!;
  }
  // HTML §4.11.1: a <details> with no direct <summary> child gets an implicit
  // UA disclosure summary labelled "Details".
  const synthImplicitSummaries = (el: Element) => {
    const t = tagOf(el);
    if (SKIP_TAGS.has(t) || t === "svg" || FALLBACK_HOSTS.has(t)) return;
    const ns = (el as any).namespace ?? "http://www.w3.org/1999/xhtml";
    if (t === "details" && ns === "http://www.w3.org/1999/xhtml") {
      if (!elementChildren(el).some((k) => tagOf(k) === "summary")) {
        const txt = new DomText("Details");
        const sum = new DomElement("summary", {}, [txt]);
        txt.parent = sum;
        txt.prev = null;
        txt.next = null;
        (sum as any).namespace = ns;
        (sum as any).sourceCodeLocation = (el as any).sourceCodeLocation;
        (sum as any).__h2fImplicitSummary = true;
        const kids = el.children as AnyNode[];
        const first = kids[0] ?? null;
        sum.parent = el;
        sum.prev = null;
        sum.next = first;
        if (first) first.prev = sum;
        kids.unshift(sum);
      }
    }
    for (const k of elementChildren(el)) synthImplicitSummaries(k);
  };
  synthImplicitSummaries(root);
  const ids = new Map<Element, string>();
  const fallbackHosts = new Set<string>();
  let n = 0;
  const stamp = (el: Element) => {
    if (SKIP_TAGS.has(tagOf(el))) return;
    const id = "e" + n++;
    ids.set(el, id);
    if (tagOf(el) === "svg") return;
    if (FALLBACK_HOSTS.has(tagOf(el))) { fallbackHosts.add(id); return; }
    for (const k of elementChildren(el)) stamp(k);
  };
  stamp(root);
  const allEls: Element[] = [];
  const byIdAttrMap = new Map<string, Element>();
  const sources: string[] = [];
  const fragmentTargets = new Set<string>();
  const walkEls = (e: Element) => {
    allEls.push(e);
    const idAttr = attr(e, "id");
    if (idAttr && !byIdAttrMap.has(idAttr)) byIdAttrMap.set(idAttr, e);
    const t = tagOf(e);
    if (t === "a" || t === "area") {
      const href = attr(e, "href")?.trim();
      if (href && href.startsWith("#") && href.length > 1) fragmentTargets.add(href.slice(1));
    }
    for (const k of elementChildren(e)) {
      if (tagOf(k) === "source" && t === "picture" && attr(k, "media")) sources.push(attr(k, "media")!);
      walkEls(k);
    }
  };
  walkEls(docEl);
  const elOf = new Map<string, Element>();
  for (const [e, id] of ids) elOf.set(id, e);
  const svgBytes = svgSpans(html).reduce((a, s) => a + nonWs(s), 0);
  // HTML §4.2.3: only the first <base href="..."> (outside <template>/<svg>) sets the document base URL.
  let baseHref: string | null = null;
  const findBase = (el: Element) => {
    if (baseHref !== null) return;
    const t = tagOf(el);
    if (t === "template" || t === "svg") return;
    if (t === "base") {
      const h = attr(el, "href");
      if (h !== null) { baseHref = h; return; }
    }
    for (const k of elementChildren(el)) findBase(k);
  };
  findBase(docEl);
  return { buf, html, doc, docEl, root, ids, fallbackHosts, allEls, elOf, byIdAttrMap, svgBytes, sources, fragmentTargets, cssAstCache: new Map(), baseHref };
}

export function textOf(cs: Style): Record<string, string> {
  const t: Record<string, string> = {};
  for (const p of TEXT_PROPS) {
    const v = cs.resolved(p);
    if (v !== "") t[p] = v;
  }
  if (t["-webkit-text-stroke-width"] === "0px") delete t["-webkit-text-stroke-color"];
  if (t["-webkit-text-fill-color"] === t.color) delete t["-webkit-text-fill-color"];
  return t;
}

function textOfState(st: ElState): Record<string, string> {
  if (!st.textMemo) st.textMemo = textOf(st.cs);
  return st.textMemo;
}

function readOnce(site: Site, opts: ReadOpts, x: OnceOpts = {}, cache?: PageCache): Once {
  const htmlPath = site.htmlPath;
  const pc = cache ?? buildPageCache(htmlPath, opts.boardId);
  setViewport(opts.viewport);
  let msgs = new Messages();
  const { buf, html, doc, docEl, root, ids, fallbackHosts, allEls, elOf, byIdAttrMap, svgBytes, sources, fragmentTargets } = pc;
  const scheme = opts.scheme ?? "light";
  setScheme(scheme);
  const env: Env = {
    width: opts.viewport.width,
    height: opts.viewport.height,
    scheme,
    ...(x.deferHeightQueries ? { deferHeightQueries: true } : {}),
    ...(x.mediaPredicates ? { mediaPredicates: x.mediaPredicates } : {}),
  };
  const ua = uaSheets(env, msgs);
  const seen: string[] = [], mediaRules: string[] = [];
  const author = authorSheets(doc, htmlPath, { ...env, seen, mediaRules }, msgs, site, pc.cssAstCache, opts.extraCss ?? []);
  setRegistered(new Map(Object.entries(author.properties ?? {})));

  // the page's @font-face faces by family, and CSS font matching among them
  const weightOf = (w: string) => { const k = w.trim().toLowerCase(); return k === "normal" ? "400" : k === "bold" ? "700" : k; };
  const facesOf = new Map<string, typeof author.fonts>();
  for (const f of author.fonts) { const k = f.family.toLowerCase(); if (!facesOf.has(k)) facesOf.set(k, []); facesOf.get(k)!.push(f); }
  const STRETCH_KW: Record<string, number> = { "ultra-condensed": 50, "extra-condensed": 62.5, condensed: 75, "semi-condensed": 87.5, normal: 100, "semi-expanded": 112.5, expanded: 125, "extra-expanded": 150, "ultra-expanded": 200 };
  const stretchPct = (s: string) => STRETCH_KW[s.trim().toLowerCase()] ?? (parseFloat(s) || 100);
  /** the face of an @font-face family CSS font matching picks: font-stretch, then font-style, then font-weight */
  const authorFace = (faces: NonNullable<ReturnType<typeof facesOf.get>>, cs: Style) => {
    const style = cs.get("font-style"), wt = parseFloat(cs.get("font-weight")) || 400, want = stretchPct(cs.get("font-stretch"));
    const sRange = (f: (typeof faces)[0]) => { const p = (f.stretch || "normal").trim().split(/\s+/).map(stretchPct); return [p[0]!, p[1] ?? p[0]!] as [number, number]; };
    const sDist = (f: (typeof faces)[0]) => {
      const [lo, hi] = sRange(f);
      if (want >= lo && want <= hi) return 0;
      const near = want < lo ? lo : hi;
      // at or under 100% narrower faces first, else wider first
      return want <= 100 ? (near < want ? want - near : 1000 + near - want) : (near > want ? near - want : 1000 + want - near);
    };
    const bestS = Math.min(...faces.map(sDist));
    const byStretch = faces.filter((f) => sDist(f) === bestS);
    const sameStyle = byStretch.filter((f) => (f.style || "normal").toLowerCase().startsWith(style === "normal" ? "normal" : "italic") || ((f.style || "normal") === "oblique" && style !== "normal"));
    const pool = sameStyle.length ? sameStyle : byStretch;
    const range = (f: (typeof faces)[0]) => { const p = weightOf(f.weight).split(/\s+/).map(Number); return [p[0]!, p[1] ?? p[0]!] as [number, number]; };
    const dist = (f: (typeof faces)[0]) => {
      const [lo, hi] = range(f);
      if (wt >= lo && wt <= hi) return 0;
      // CSS font matching: 400-500 look up to 500 then down then up; under 400 down first; over 500 up first
      const near = wt < lo ? lo : hi;
      const below = near < wt;
      if (wt >= 400 && wt <= 500) return near > wt && near <= 500 ? near - wt : below ? 1000 + (wt - near) : 2000 + (near - wt);
      if (wt < 400) return below ? wt - near : 1000 + (near - wt);
      return below ? 1000 + (wt - near) : near - wt;
    };
    return [...pool].sort((a, b) => dist(a) - dist(b))[0] ?? null;
  };
  const fileOfFaceCache = new Map<(typeof author.fonts)[0], string | null>();
  const fileOfFace = (f: (typeof author.fonts)[0]) => {
    let v = fileOfFaceCache.get(f);
    if (v === undefined) {
      v = f.urls.find((u) => !/^[a-z]+:/i.test(u) && existsSync(u)) ?? null;
      fileOfFaceCache.set(f, v);
    }
    return v;
  };
  // a face whose sources are all files of the page's site (its own addresses) that are not there fails to load; a source
  // on another host (served to Chrome from the font cache) is taken as loading
  const failedFace = (f: (typeof author.fonts)[0]) => f.urls.length > 0 && f.urls.every((u) => !/^[a-z]+:/i.test(u) || /^file:/i.test(u) || u.startsWith(ORIGIN + "/")) && !fileOfFace(f);
  // ch and ex: the primary face's metrics (the first family the page or the machine has)
  const faceMetrics = (cs: Style): FaceMetrics | null => {
    for (const { name: fam, unknown, generic } of fontFamilies(cs)) {
      if (!generic) {
        const faces = facesOf.get(fam);
        if (faces) {
          const f = authorFace(faces, cs);
          const file = f ? fileOfFace(f) : null;
          if (file) {
            const info = fontInfo(file);
            if (!info) return null;
            if (!info.zeroAt) return info;
            const axes: Record<string, number> = {};
            const wt = parseFloat(cs.get("font-weight"));
            if (Number.isFinite(wt)) axes.wght = wt;
            const st = parseFloat(cs.get("font-stretch"));
            if (Number.isFinite(st)) axes.wdth = st;
            if (cs.get("font-optical-sizing") !== "none") axes.opsz = cs.fontSize();
            const fvs = cs.get("font-variation-settings");
            if (fvs && fvs !== "normal") {
              for (const m of fvs.matchAll(/["']([A-Za-z0-9 ]{4})["']\s+(-?(?:\d+\.?\d*|\.\d+))/g)) {
                axes[m[1]!] = parseFloat(m[2]!);
              }
            }
            const zero = info.zeroAt(axes) ?? info.zero;
            return { zero, xHeight: info.xHeight, line: info.line };
          }
          if (f && failedFace(f)) {
            if (unknown) return null;
            continue;
          }
          return null;
        }
      }
      if (unknown) return null;
      const sys = sysFamily(fam);
      const f = sys ? nearestFace(sys, cs.get("font-style"), parseFloat(cs.get("font-weight")) || 400) : null;
      // a system face's metrics come from the table (recorded once), not from the machine's font file
      if (f) return { zero: f.zero ?? null, xHeight: f.xHeight ?? null };
    }
    return null;
  };
  setFaceMetrics(faceMetrics);
  const where = (n: AnyNode) => { const l = locOf(n); return l ? `${htmlPath}:${l.line}:${l.col}` : htmlPath; };

  // the cascade, parents first
  let states = new Map<Element, ElState>();
  let boxMemo = new Map<Element, BoxEst>();
  const boxInFlight = new Set<Element>();
  let rootState: ElState | null = null;
  let pseudoMemo = new Map<Element, Map<string, WinnerOut | null>>();
  // (step 4) a probe's cascade: an element it does not reach keeps the base's state; one whose matched rules are the
  // base's keeps its candidates (its parent may differ)
  let baseStates: Map<Element, ElState> | null = null, probeAffected: Set<Element> | null = null, probeChanged: Set<Element> | null = null;
  let baseRootState: ElState | null = null;
  let baseBoxMemo: Map<Element, BoxEst> | null = null;
  let probeBoxDirty: Set<Element> | null = null;
  let basePseudoMemo: Map<Element, Map<string, WinnerOut | null>> | null = null;
  let baseNoneMemo: Map<Element, boolean> | null = null;
  let probeImpact: Map<Element, 0 | 1 | 2> | null = null;
  let probeHasChangedDesc: Set<Element> | null = null;
  let probeNeedWalk: Set<Element> | null = null;
  let probeDisplayDirty: Set<Element> | null = null;
  let probeCountersDirty = false;
  let probeAll = false;
  let probing = false;
  let activeForce: Force | null = null;
  const NO_AUTHOR = { rules: [], fonts: [], keyframes: {}, cssBytes: 0, layers: [] };
  const displayParent = (el: Element): Element | null => {
    let p = parentElement(el);
    while (p && stateOf(p).cs.get("display") === "contents") p = parentElement(p);
    return p;
  };
  const boxOf = (el: Element): BoxEst => {
    const hit = boxMemo.get(el);
    if (hit) return hit;
    if (baseBoxMemo && probeBoxDirty && !probeBoxDirty.has(el) && rootState === baseRootState) {
      const b = baseBoxMemo.get(el);
      if (b) return b;
    }
    if (boxInFlight.has(el)) {
      const dp = displayParent(el);
      return dp ? boxOf(dp) : { contentW: opts.viewport.width, contentH: opts.viewport.height, containers: [], cbW: opts.viewport.width, cbH: opts.viewport.height };
    }
    boxInFlight.add(el);
    try {
      const dp = displayParent(el);
      let pBox = dp ? boxOf(dp) : null;
      // Do not mutate a cached base BoxEst's gridChildW map when computing a dirty child.
      if (pBox && baseBoxMemo && dp && pBox === baseBoxMemo.get(dp)) {
        pBox = { contentW: pBox.contentW, contentH: pBox.contentH, containers: pBox.containers, cbW: pBox.cbW, cbH: pBox.cbH };
      }
      const pCs = dp ? stateOf(dp).cs : null;
      const st = stateOf(el);
      const rootFs = rootState ? rootState.cs.fontSize() : (st.cs.fontSize() || 16);
      const b = estimateBox(el, st.cs, dp, pBox, pCs, (sib) => stateOf(sib).cs, rootFs, opts.viewport.width, opts.viewport.height);
      boxMemo.set(el, b);
      return b;
    } finally {
      boxInFlight.delete(el);
    }
  };
  const containerCtxFor = (el: Element | null): ContainerCtx | undefined => {
    if (!author.hasContainer || !el) return undefined;
    const stack = boxOf(el).containers;
    const rootFs = rootState ? rootState.cs.fontSize() : 16;
    return { stack, rootFontSize: rootFs, vw: opts.viewport.width, vh: opts.viewport.height };
  };
  // an element's custom properties and winners; a registered property's em and rem are computed against the element's
  // font size and the root's (CSS Properties and Values 1, 2.4), so where one holds them the custom properties are
  // computed again once the font size is known
  const styled = (cands: Cand[], parentCustoms: Map<string, string> | null, ctx: Parameters<typeof winners>[2]) => {
    clearFontPending();
    let customs = customProps(cands, parentCustoms);
    let w = winners(cands, customs, ctx);
    if (fontPending()) {
      clearFontPending();
      const em = w.cs.fontSize();
      customs = customProps(cands, parentCustoms, { em, rem: ctx.root ? ctx.root.fontSize() : em });
      w = winners(cands, customs, ctx);
    }
    return { customs, w };
  };
  const classifyImpact = (st: ElState, base: ElState | undefined, parentImp: 0 | 1 | 2): 0 | 1 | 2 => {
    if (parentImp === 2 || !base) return 2;
    if (mapsDiffer(st.customs, base.customs)) return 2;
    if (st.cs.get("display") !== base.cs.get("display")) return 2;
    let nonInhDiff = false;
    const checkKey = (k: string): boolean => {
      if (INHERITED.has(k) || k.startsWith("counter-") || k === "display") return true;
      nonInhDiff = true;
      return false;
    };
    const s1 = st.w.style, s2 = base.w.style;
    for (const k in s1) if (s1[k] !== s2[k] && checkKey(k)) return 2;
    for (const k in s2) if (!(k in s1) && checkKey(k)) return 2;
    const w1 = st.cs.winners, w2 = base.cs.winners;
    for (const [k, v] of w1) {
      const o = w2.get(k);
      if ((!o || o.value !== v.value || o.computed !== v.computed) && checkKey(k)) return 2;
    }
    for (const k of w2.keys()) if (!w1.has(k) && checkKey(k)) return 2;
    return nonInhDiff ? 1 : 0;
  };
  const stateOf = (el: Element): ElState => {
    const hit = states.get(el);
    if (hit) return hit;
    if (baseStates && !probeAffected!.has(el)) { const b = baseStates.get(el); if (b) return b; }
    const parent = parentElement(el);
    const ps = parent ? stateOf(parent) : null;
    const prev = baseStates && !probeChanged!.has(el) ? baseStates.get(el) : undefined;
    if (prev && probeImpact && rootState === baseRootState) {
      const pImp = parent ? (probeImpact.get(parent) ?? 0) : 0;
      if (pImp === 0 || (pImp === 1 && !prev.w.readsNonInheritedParent)) {
        states.set(el, prev);
        probeImpact.set(el, 0);
        return prev;
      }
    }
    const at = where(el);
    const effAuthor = (el as any).__h2fImplicitSummary ? NO_AUTHOR : author;
    const cands = prev ? prev.cands : candsFor(el, null, ua, effAuthor, inlineDecls(el, htmlPath, msgs, site), hintsOf(el, at), containerCtxFor(parent));
    const dp = parent ? displayParent(el) : null;
    const flexParent = !!dp && /^(inline-)?(flex|grid)$/.test(stateOf(dp).cs.get("display"));
    const containerSize = () => {
      const stack = dp ? boxOf(dp).containers : [];
      return stack.length ? resolveContainerUnits(stack, opts.viewport.width, opts.viewport.height) : null;
    };
    const { customs, w } = styled(cands, ps ? ps.customs : null, { parent: ps ? ps.cs : null, root: rootState ? rootState.cs : null, isRoot: el === docEl, pseudo: null, tag: tagOf(el), menuSelect: menuSelect(el), flexParent, containerSize, note: (m) => msgs.add(at, m) });
    const st: ElState = { cands, customs, w, cs: w.cs };
    states.set(el, st);
    if (el === docEl) rootState = st;
    if (probeImpact) {
      const pImp = parent ? (probeImpact.get(parent) ?? 0) : 0;
      probeImpact.set(el, classifyImpact(st, baseStates!.get(el), pImp));
    }
    return st;
  };
  stateOf(docEl);

  const computeContainerProbe = (): { sig: string; residuals: Map<string, number> } => {
    const residuals = new Map<string, number>();
    if (!author.hasContainer) return { sig: "", residuals };
    const cRules = author.rules.filter((r) => r.containers?.length);
    const allQueries: ContainerQuery[] = [];
    const seenQ = new Set<string>();
    for (const r of cRules) {
      for (const cq of r.containers!) {
        const qk = (cq.name ?? "") + "|" + cq.raw;
        if (!seenQ.has(qk)) { seenQ.add(qk); allQueries.push(cq); }
      }
    }
    const declRules = author.rules.filter((r) =>
      r.decls.some((d) => d.name === "container-type" || d.name === "container" || d.name === "all"),
    );
    const declSels = declRules.flatMap((r) => r.sels.filter((s) => s.pseudo === null));
    const bits: string[] = [];
    const rootFs = rootState ? rootState.cs.fontSize() : 16;
    for (const [el, id] of ids) {
      const inlineStyle = attr(el, "style");
      const mayBeContainer = (!!inlineStyle && /\b(?:container(?:-type)?|all)\s*:/i.test(inlineStyle))
        || declSels.some((s) => s.test(el));
      if (!mayBeContainer) continue;
      const st = boxOf(el);
      if (!st.containers.length) continue;
      const last = st.containers[st.containers.length - 1]!;
      // Only include container-defining elements (where stack grew over parent).
      const dp = displayParent(el);
      const pLen = dp ? boxOf(dp).containers.length : 0;
      if (st.containers.length === pLen) continue;
      const matchedBits = cRules.map((r) =>
        containerQueriesMatch(r.containers!, st.containers, rootFs, opts.viewport.width, opts.viewport.height) ? "1" : "0",
      ).join("");
      bits.push(`${id}:${last.names.join(",")}:${matchedBits}`);
      for (const { key, residual } of containerQueryResiduals(allQueries, last, rootFs, opts.viewport.width, opts.viewport.height)) {
        residuals.set(`${id}|${key}`, residual);
      }
    }
    return { sig: bits.join("|"), residuals };
  };
  const collectContainerThresholds = (): number[] => {
    if (!author.hasContainer) return [];
    const rootFs = rootState ? rootState.cs.fontSize() : 16;
    const out = new Set<number>();
    const re = /(\d+(?:\.\d+)?|\.\d+)\s*(px|em|rem|in|cm|mm|pt|pc|q)\b/gi;
    for (const r of author.rules) {
      if (!r.containers?.length) continue;
      for (const cq of r.containers) {
        let m: RegExpExecArray | null;
        re.lastIndex = 0;
        while ((m = re.exec(cq.raw))) {
          const v = Number.parseFloat(m[1]!);
          if (!Number.isFinite(v) || v <= 0) continue;
          const u = m[2]!.toLowerCase();
          const pxVal =
            u === "px" ? v :
            u === "em" || u === "rem" ? v * rootFs :
            u === "in" ? v * 96 :
            u === "cm" ? (v * 96) / 2.54 :
            u === "mm" ? (v * 96) / 25.4 :
            u === "pt" ? (v * 96) / 72 :
            u === "pc" ? v * 16 :
            (v * 96) / 101.6;
          if (pxVal >= 1 && pxVal <= 2400) {
            out.add(Math.floor(pxVal));
            out.add(Math.ceil(pxVal));
          }
        }
      }
    }
    return [...out].sort((a, b) => a - b);
  };
  if (x.containerSigOnly) {
    const cProbe = computeContainerProbe();
    setFaceMetrics(null);
    setRegistered(new Map());
    return {
      page: null, messages: msgs, media: [...sources, ...seen], mediaRules, wsKeys: new Set(), faces: [],
      probe: () => ({ out: new Map(), built: new Set(), affected: new Set() }),
      plan: () => ({ owners: [], checkedChains: [] }), condOf: () => null, declaredOpeners: () => ({}), declaredClosers: () => [],
      componentStates: () => ({ states: [], openers: {}, closers: {} }),
      everything: () => ({ out: new Map(), built: new Set(), affected: new Set() }),
      hasContainer: !!author.hasContainer, containerThresholds: [], containerSig: cProbe.sig, containerResiduals: cProbe.residuals, hasWidthFluidFontSize: false,
    };
  }

  let svgAt = "";
  const svgCtx: SvgCtx = {
    cs: (el) => stateOf(el).cs,
    under: (el, parent) => { const st = stateOf(el); return winners(st.cands, st.customs, { parent, root: rootState!.cs, isRoot: false, pseudo: null, tag: tagOf(el), flexParent: false, note: () => {} }).cs; },
    withColor: (el, color) => {
      const st = stateOf(el), p = parentElement(el);
      const set: Cand = { name: "color", value: color, important: true, origin: "author", order: Number.MAX_SAFE_INTEGER, at: "probe" };
      return winners([...st.cands, set], st.customs, { parent: p ? stateOf(p).cs : null, root: rootState!.cs, isRoot: el === docEl, pseudo: null, tag: tagOf(el), flexParent: false, note: () => {} }).cs;
    },
    bare: (el, parent) => winners(candsFor(el, null, ua, NO_AUTHOR, [], hintsOf(el, "bare")), new Map(), { parent, root: rootState!.cs, isRoot: false, pseudo: null, tag: tagOf(el), flexParent: false, note: () => {} }).cs,
    note: (m) => msgs.add(svgAt, m),
    resolveExternalSvg: (rawUrl, baseUrl) => site.readSvgFile(rawUrl, baseUrl ?? site.baseUrl),
    baseUrl: site.baseUrl,
  };

  // an element in a display: none tree (its own or an ancestor's): Chrome keeps no style for it, and CDP's matched rules
  // for its ::before / ::after leave the browser's own out (probed, Chrome 156); nothing of it is laid out
  let noneMemo = new Map<Element, boolean>();
  const inNone = (el: Element): boolean => {
    let v = noneMemo.get(el);
    if (v === undefined) {
      const p = parentElement(el);
      v = stateOf(el).cs.get("display") === "none" || (!!p && inNone(p));
      noneMemo.set(el, v);
    }
    return v;
  };
  const baseInNone = (el: Element): boolean => {
    let v = baseNoneMemo!.get(el);
    if (v === undefined) {
      const p = parentElement(el);
      v = (baseStates!.get(el)?.cs.get("display") === "none") || (!!p && baseInNone(p));
      baseNoneMemo!.set(el, v);
    }
    return v;
  };
  // ComputedStyle::MarkerShouldBeInside: list-style-position: inside, or an inline list item
  const markerInside = (cs: Style) => cs.get("list-style-position") === "inside" || /^inline\b.*\blist-item\b/.test(cs.get("display"));
  const pseudoOf = (el: Element, which: string): WinnerOut | null => {
    let pm = pseudoMemo.get(el);
    if (pm && pm.has(which)) return pm.get(which)!;
    const st = stateOf(el);
    if (basePseudoMemo && !probeChanged!.has(el) && rootState === baseRootState && st === baseStates!.get(el) && inNone(el) === baseInNone(el)) {
      const bm = basePseudoMemo.get(el);
      if (bm && bm.has(which)) {
        const bv = bm.get(which)!;
        if (!pm) { pm = new Map(); pseudoMemo.set(el, pm); }
        pm.set(which, bv);
        return bv;
      }
    }
    const effAuthor = (el as any).__h2fImplicitSummary ? NO_AUTHOR : author;
    const cands = candsFor(el, which, ua, effAuthor, [], [], containerCtxFor(el));
    let res: WinnerOut | null;
    if (!cands.length && which !== "marker" && which !== "placeholder") {
      res = null;
    } else {
      const ctx = { parent: st.cs, root: rootState!.cs, isRoot: false, pseudo: which, tag: "::" + which, flexParent: /^(inline-)?(flex|grid)$/.test(st.cs.get("display")), note: (m: string) => msgs.add(where(el) + "::" + which, m), markerOutside: which === "marker" && !markerInside(st.cs) };
      const all = styled(cands, st.customs, ctx).w;
      if ((which !== "before" && which !== "after") || !inNone(el) || !cands.some((c) => c.origin === "ua")) {
        res = all;
      } else {
        // the style written from the author's rules alone; the computed style (content, text) from all of them
        const own = cands.filter((c) => c.origin !== "ua");
        const w = styled(own, st.customs, { ...ctx, note: () => {} }).w;
        res = { ...w, cs: all.cs };
      }
    }
    if (!pm) { pm = new Map(); pseudoMemo.set(el, pm); }
    pm.set(which, res);
    return res;
  };

  // (v2.5) a control's standard parts (FORMAT: parts): for each part an author rule targets, the winning declarations
  // of its rules, only the longhands an author rule declares. A part inherits from the host, the thumb from the track,
  // a progress or meter value from its bar. Chrome sets the value's inline-size in its own style attribute, which wins
  // over an author rule.
  const num = (v: string | null): number | null => (v !== null && /^\s*[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?\s*$/i.test(v) ? parseFloat(v) : null);
  const partNames = (el: Element, tag: string, itype: string): string[] => {
    if (tag === "progress") return ["progress-bar", "progress-value"];
    if (tag === "meter") return ["meter-bar", "meter-" + meterRegion(el)];
    if (tag !== "input") return [];
    if (itype === "file") return ["file-selector-button"];
    if (itype === "range") return ["slider-track", "slider-thumb"];
    if (itype === "color") return ["color-swatch"];
    if (/^(date|datetime-local|month|week|time)$/.test(itype)) return ["calendar-picker-indicator"];
    if (itype === "search") return ["search-cancel-button"];
    return [];
  };
  const meterNums = (el: Element) => {
    const min = num(attr(el, "min")) ?? 0;
    const max = Math.max(min, num(attr(el, "max")) ?? Math.max(min, 1));
    const clamp = (x: number) => Math.min(max, Math.max(min, x));
    const value = clamp(num(attr(el, "value")) ?? 0);
    const low = clamp(num(attr(el, "low")) ?? min);
    const high = Math.max(low, clamp(num(attr(el, "high")) ?? max));
    const optimum = clamp(num(attr(el, "optimum")) ?? (min + max) / 2);
    return { min, max, value, low, high, optimum };
  };
  // HTMLMeterElement::GetGaugeRegion
  const meterRegion = (el: Element): string => {
    const { value, low, high, optimum } = meterNums(el);
    if (optimum < low) return value <= low ? "optimum" : value <= high ? "suboptimum" : "even-less-good";
    if (high < optimum) return high <= value ? "optimum" : low <= value ? "suboptimum" : "even-less-good";
    return low <= value && value <= high ? "optimum" : "suboptimum";
  };
  const valueWidth = (el: Element, tag: string): number | null => {
    if (tag === "meter") { const m = meterNums(el); return m.max > m.min ? ((m.value - m.min) / (m.max - m.min)) * 100 : 0; }
    const v = num(attr(el, "value"));
    if (v === null) return null; // indeterminate: no width set
    const max0 = num(attr(el, "max"));
    const max = max0 !== null && max0 > 0 ? max0 : 1;
    return (Math.min(max, Math.max(0, v)) / max) * 100;
  };
  const PART_TEXT = ["font-family", "font-size", "font-weight", "font-style", "font-stretch", "line-height", "color", "letter-spacing", "word-spacing", "text-align", "text-transform"];
  const partsOf = (el: Element, tag: string, itype: string): Record<string, any> | null => {
    const names = partNames(el, tag, itype);
    if (!names.length) return null;
    const st = stateOf(el);
    const csOf = new Map<string, Style>();
    const out: Record<string, any> = {};
    for (const name of names) {
      const cands = candsFor(el, "part:" + name, ua, author, [], []);
      const authored = cands.filter((c) => c.origin === "author" && !c.name.startsWith("--"));
      if (name === "progress-value" || name.startsWith("meter-") && name !== "meter-bar") {
        const w = valueWidth(el, tag);
        if (w !== null) cands.push({ name: "inline-size", value: fmtPct(w), important: false, origin: "author", order: 1e9, at: where(el) } as Cand);
      }
      const parent = name === "slider-thumb" ? csOf.get("slider-track") : name === "progress-value" ? csOf.get("progress-bar") : name.startsWith("meter-") && name !== "meter-bar" ? csOf.get("meter-bar") : null;
      const ctx = { parent: parent ?? st.cs, root: rootState!.cs, isRoot: false, pseudo: "part:" + name, tag: "::" + name, flexParent: false, note: (m: string) => msgs.add(where(el) + "::" + name, m) };
      const { w, customs } = styled(cands, st.customs, ctx);
      csOf.set(name, w.cs);
      if (!authored.length) continue;
      const wm = w.cs.get("writing-mode"), rtl = w.cs.get("direction") === "rtl";
      const mine = new Set(authored.flatMap((c) => {
        const value = subst(c.value, (key) => customs.get(key) ?? null);
        return expand(c.name, value ?? "unset").map(([lh]) => physical(lh, wm, rtl));
      }));
      const style = Object.fromEntries(Object.keys(w.style).sort().filter((k) => mine.has(k)).map((k) => [k, w.style[k]!]));
      if (!Object.keys(style).length) continue;
      const part: any = { style };
      if (name === "file-selector-button") { const t = textOf(w.cs); part.text = Object.fromEntries(PART_TEXT.filter((k) => k in t).map((k) => [k, t[k]])); }
      out[name] = part;
    }
    return Object.keys(out).length ? out : null;
  };
  const fmtPct = (x: number) => { const s = Number(x.toPrecision(6)); return String(s) + "%"; };

  const isInlineLevel = (k: AnyNode | null): boolean => {
    if (!k) return false;
    if (isText(k)) return k.data.trim() !== "";
    if (!isElement(k) || !ids.has(k)) return false;
    const cs = stateOf(k).cs;
    return cs.get("display").startsWith("inline") && cs.get("position") !== "absolute" && cs.get("position") !== "fixed" && cs.get("float") === "none";
  };
  // A trailing space in an inline element can separate its last glyph from
  // content outside that element. Follow the same inline formatting context.
  type Edge = "ink" | "space" | "break" | "empty";
  const inlineEdge = (n: AnyNode, last: boolean, allowReplaced = true): Edge => {
    if (isText(n)) {
      if (!n.data) return "empty";
      const c = last ? n.data.at(-1)! : n.data[0]!;
      if (!/[ \t\r\n]/.test(c)) return "ink";
      return last || !/[^ \t\r\n]/.test(n.data) ? "space" : "ink";
    }
    if (!isElement(n) || !ids.has(n)) return "empty";
    const cs = stateOf(n).cs, display = cs.get("display");
    if (display === "none" || cs.get("float") !== "none" || /^(absolute|fixed)$/.test(cs.get("position"))) return "empty";
    if (tagOf(n) === "br") return "break";
    const replaced = /^(img|input|select|textarea|button|svg|canvas|video|iframe|object|embed|meter|progress)$/.test(tagOf(n));
    // The advance after a replaced box depends on its used width and the line break.
    if (replaced && !allowReplaced) return "break";
    if (display !== "inline" && display !== "contents") return display.startsWith("inline") ? "ink" : "break";
    if (replaced) return "ink";
    const children = n.children as AnyNode[];
    for (let i = last ? children.length - 1 : 0; last ? i >= 0 : i < children.length; i += last ? -1 : 1) {
      const e = inlineEdge(children[i]!, last, allowReplaced);
      if (e !== "empty" && (last || e !== "space")) return e;
    }
    return "empty";
  };
  const followedByInlineInk = (el: Element): boolean => {
    for (let p: Element | null = el; p && /^(inline|contents)$/.test(stateOf(p).cs.get("display")); p = parentElement(p)) {
      const host = parentElement(p);
      if (!host) break;
      const inner = stateOf(p).cs, outer = stateOf(host).cs;
      // An orthogonal inline establishes its own formatting context. A wrap
      // opportunity inside a nowrap run can also discard the space at the break.
      if (inner.get("writing-mode").startsWith("horizontal") !== outer.get("writing-mode").startsWith("horizontal") ||
          (inner.get("text-wrap-mode") === "wrap" && outer.get("text-wrap-mode") === "nowrap")) break;
      for (let n = p.next; n; n = n.next) {
        const e = inlineEdge(n, false);
        if (e === "ink" || e === "break") return e === "ink";
      }
    }
    return false;
  };
  // whitespace runs kept here, by parent id and child index (a range pass keeps in the base what another width keeps)
  let wsKeys = new Set<string>();
  const wsKey = (t: AnyNode, parent: Element) => ids.get(parent) + "/" + (parent.children as AnyNode[]).indexOf(t);
  const keepText = (t: AnyNode & { data: string }, parent: Element): boolean => {
    if (t.data.trim() !== "") return true;
    if (t.data === "") return false;
    const key = wsKey(t, parent);
    if (x.keepWs?.has(key)) return true;
    const kept = keepText0(t, parent);
    if (kept) wsKeys.add(key);
    return kept;
  };
  const keepText0 = (t: AnyNode & { data: string }, parent: Element): boolean => {
    const pcs = stateOf(parent).cs;
    // A native select projects its options into the control. Whitespace in its
    // light DOM (and between an optgroup's options) has no text rectangle,
    // even when the inherited white-space value is pre.
    const parentTag = tagOf(parent);
    if (parentTag === "select" || parentTag === "optgroup") {
      let select: Element | null = parent;
      while (select && tagOf(select) !== "select") select = parentElement(select);
      if (select && stateOf(select).cs.get("appearance") !== "base-select") {
        return !/^(inline-)?(flex|grid)$|^none$|^contents$/.test(pcs.get("display")) && isInlineLevel(t.prev) && isInlineLevel(t.next);
      }
    }
    // CSS collapses segment breaks, tabs and U+0020. The other spacing characters
    // trimmed by JS (NBSP, ideographic space, etc.) still occupy a glyph advance.
    if (/[^\t\n\f\r \uFEFF]/u.test(t.data) && pcs.get("font-size") !== "0px" && !inNone(parent)) return true;
    if (/^(inline-)?(flex|grid)$|^none$|^contents$/.test(pcs.get("display"))) return false;
    if (/^(preserve|preserve-spaces|break-spaces)$/.test(pcs.get("white-space-collapse"))) return true;
    if (!t.next && t.prev && pcs.get("display") === "inline" && pcs.get("font-size") !== "0px" &&
        !inNone(parent) && inlineEdge(t.prev, true, false) === "ink" && followedByInlineInk(parent)) return true;
    // A hidden inline sibling contributes no box. Of the whitespace on both
    // sides of it, the first run gets the separator's advance.
    if (t.prev && isInlineLevel(t.prev) && inlineEdge(t.prev, true) === "ink" && isElement(t.next) &&
        stateOf(t.next).cs.get("display") === "none" && !inNone(parent) && pcs.get("font-size") !== "0px") {
      let n = t.next.next;
      while (n && (isText(n) && !n.data.trim() || isElement(n) && stateOf(n).cs.get("display") === "none")) n = n.next;
      if (n && isInlineLevel(n) && inlineEdge(n, false) === "ink") return true;
    }
    return isInlineLevel(t.prev) && isInlineLevel(t.next);
  };
  // Counter instances are shared with descendants and following siblings. A reset
  // in a child list shadows the outer counter until traversal leaves that list.
  type CounterFrame = { value: number; depth: number };
  type CounterScope = Map<string, CounterFrame[]>;
  const generatedCounters = new WeakMap<typeof states, Map<string, string[]>>();
  const counterStrings = () => {
    const known = generatedCounters.get(states);
    if (known) return known;
    const result = new Map<string, string[]>();
    const apply = (cs: Style, scope: CounterScope, depth: number) => {
      for (const prop of ["counter-reset", "counter-increment", "counter-set"]) {
        const value = cs.get(prop);
        if (!value || value === "none") continue;
        const tokens = parts(tokenize(value));
        for (let i = 0; i + 1 < tokens.length; i += 2) {
          const name = tokens[i]!, number = tokens[i + 1]!;
          if (name.t !== "ident" || number.t !== "num") continue;
          const stack = scope.get(name.v) ?? [];
          let frame = stack.at(-1);
          if (!frame || (prop === "counter-reset" && frame.depth !== depth)) {
            frame = { value: 0, depth };
            scope.set(name.v, [...stack, frame]);
          }
          frame.value = prop === "counter-increment" ? Math.max(-2147483648, Math.min(2147483647, frame.value + number.n)) : number.n;
        }
      }
    };
    const visit = (el: Element, scope: CounterScope, depth: number) => {
      const cs = stateOf(el).cs;
      if (cs.get("display") === "none") return;
      apply(cs, scope, depth);
      const nested = new Map(scope);
      const pseudo = (which: string) => {
        const p = pseudoOf(el, which);
        if (!p || p.cs.get("display") === "none") return;
        const content = p.cs.get("content");
        if (!content || content === "none" || content === "normal") return;
        apply(p.cs, nested, depth + 1);
        if (!/counters?\(/i.test(content)) return;
        const values: string[] = [];
        for (const t of tokenize(content)) {
          if (t.t !== "fn" || !/^counters?$/i.test(t.name)) continue;
          const args = splitComma(t.args).map(a => parts(a)[0]);
          const name = args[0];
          if (name?.t !== "ident") continue;
          const multi = t.name.toLowerCase() === "counters", separator = multi ? args[1] : null;
          const format = args[multi ? 2 : 1];
          const style = counterStyle(format?.t === "ident" ? format.v : "decimal") ?? counterStyle("decimal")!;
          const stack = nested.get(name.v)?.map(frame => frame.value) ?? [name.v === "list-item" && isListItem(el) ? ordinalOf(el) : 0];
          values.push((multi ? stack : stack.slice(-1)).map(v => representation(style, v)).join(separator?.t === "str" ? separator.v : ""));
        }
        result.set(ids.get(el) + "::" + which, values);
      };
      pseudo("before");
      for (const child of elementChildren(el)) if (ids.has(child)) visit(child, nested, depth + 1);
      pseudo("after");
    };
    visit(root, new Map(), 0);
    generatedCounters.set(states, result);
    return result;
  };
  const pseudoText = (pcs: Style, el: Element, which: string): { text: string } | null => {
    const c = pcs.get("content");
    if (!c || c === "none" || c === "normal") return null;
    const laidOut = !inNone(el);
    let text = "", counterIndex = 0;
    for (const t of tokenize(c)) {
      if (t.t === "str") text += t.v;
      else if (!laidOut) continue;
      else if (t.t === "ident" && t.v.toLowerCase() === "open-quote") text += OPEN_QUOTE;
      else if (t.t === "ident" && t.v.toLowerCase() === "close-quote") text += CLOSE_QUOTE;
      else if (t.t === "fn" && t.name.toLowerCase() === "attr") {
        const name = parts(t.args)[0];
        if (name?.t === "ident") text += attr(el, name.v.toLowerCase()) ?? "";
      } else if (t.t === "fn" && /^counters?$/i.test(t.name)) {
        text += counterStrings().get(ids.get(el) + "::" + which)?.[counterIndex++] ?? "";
      }
    }
    return { text };
  };

  // (v2.5) the ::marker of a list item: a symbol for disc/circle/square, else the counter text
  // the list item's ordinal (Blink's ListItemOrdinal, probed in Chrome 156): its list is the nearest ol, ul or menu
  // above it (else its parent), its items the list items under that list but not under a nearer list. An item's value
  // is its value attribute, else the one before plus its increment (counter-increment: list-item N, else 1; reversed:
  // minus). The first counts from an ol's start (else 1; reversed: the number of items). An author counter-reset of
  // list-item on the list does not move it.
  const htmlInt = (v: string | null): number | null => { const m = v === null ? null : /^\s*([+-]?\d+)/.exec(v); return m ? parseInt(m[1]!) : null; };
  const isList = (e: Element) => /^(ol|ul|menu)$/.test(tagOf(e));
  const isListItem = (e: Element) => ids.has(e) && !inNone(e) && stateOf(e).cs.get("display").includes("list-item");
  const ordinals = new Map<Element, Map<Element, number>>();
  const ordinalOf = (el: Element): number => {
    let owner = parentElement(el);
    while (owner && !isList(owner)) owner = parentElement(owner);
    owner ??= parentElement(el);
    if (!owner) return 1;
    let m = ordinals.get(owner);
    if (!m) {
      const items: Element[] = [];
      const walk = (p: Element) => { for (const k of elementChildren(p)) { if (isListItem(k)) items.push(k); if (!isList(k)) walk(k); } };
      walk(owner);
      const ol = tagOf(owner) === "ol";
      const reversed = ol && attr(owner, "reversed") !== null;
      const start = ol ? htmlInt(attr(owner, "start")) : null;
      let v = reversed ? (start ?? items.length) + 1 : (start ?? 1) - 1;
      m = new Map();
      for (const it of items) {
        const own = htmlInt(attr(it, "value"));
        if (own !== null) v = own;
        else {
          const inc = /(?:^|\s)list-item(?:\s+([+-]?\d+))?/.exec(stateOf(it).cs.get("counter-increment"));
          const n = inc ? (inc[1] !== undefined ? parseInt(inc[1]) : 1) : 1;
          v += reversed ? -n : n;
        }
        m.set(it, v);
      }
      ordinals.set(owner, m);
    }
    return m.get(el) ?? 1;
  };
  const counterText = (el: Element, type: string): string => {
    if (/^".*"$/.test(type)) return type.slice(1, -1);
    const v = ordinalOf(el);
    const t = markerText(type, v);
    if (t !== null) return t;
    msgs.add(where(el) + "::marker", "list-style-type " + type + ": no predefined counter style of that name (an @counter-style rule is not read here); decimal");
    return markerText("decimal", v)!;
  };
  const markerOf = (el: Element, id: string, cs: Style): any => {
    if (!cs.get("display").includes("list-item") || inNone(el)) return null;
    const type = cs.get("list-style-type"), image = cs.get("list-style-image");
    if (type === "none" && image === "none") return null;
    const p = pseudoOf(el, "marker")!;
    const o: any = { id: id + "::marker", tag: "::marker", name: null, attrs: {}, style: p.style, ...styleMetadata(p), ...(Object.keys(p.vars).length ? { vars: p.vars } : {}), position: cs.get("list-style-position") === "inside" ? "inside" : "outside", children: [], states: {}, ranges: [] };
    if (image !== "none") { const m = /url\(\s*["']?([^"')]+)["']?\s*\)/.exec(image); if (m) o.attrs.src = unPic(m[1]!); }
    else if (/^(disc|circle|square|disclosure-open|disclosure-closed)$/.test(type)) o.symbol = type;
    else o.children = [{ text: counterText(el, type) }];
    o.text = textOf(p.cs);
    return o;
  };
  const INPUT_TYPES = new Set(["text", "search", "url", "tel", "email", "password", "number", "checkbox", "radio", "button", "submit", "reset", "image", "file", "hidden", "range", "color", "date", "datetime-local", "month", "week", "time"]);
  const typeOf = (e: Element) => { const t = (attr(e, "type") ?? "text").toLowerCase(); return INPUT_TYPES.has(t) ? t : "text"; };
  const controlOf = (el: Element, tag: string): any => {
    const kind = tag === "input" ? (attr(el, "type") ?? "text").toLowerCase() : tag;
    const num = (a: string, d: number) => { const v = attr(el, a); const x = v === null ? NaN : parseFloat(v); return Number.isFinite(x) ? x : d; };
    if (tag === "progress") { const raw = num("max", 1), max = raw > 0 ? raw : 1; return { kind, value: attr(el, "value") === null ? null : Math.min(Math.max(num("value", 0), 0), max), max }; }
    if (tag === "meter") { const min = num("min", 0), max = num("max", 1); const value = Math.min(Math.max(num("value", 0), min), max); return { kind, value, min, max, low: num("low", min), high: num("high", max), optimum: num("optimum", (min + max) / 2) }; }
    if (tag === "output") return { kind, value: textContent(el) };
    if (tag === "video" || tag === "audio") return { kind, controls: attr(el, "controls") !== null };
    const disabled = isEffectivelyDisabled(el);
    const value = tag === "textarea" ? textContent(el) : tag === "select" ? "" : attr(el, "value") ?? (kind === "checkbox" || kind === "radio" ? "on" : "");
    const c: any = { kind, value, disabled };
    if (kind === "checkbox" || kind === "radio") { c.checked = attr(el, "checked") !== null; c.indeterminate = false; }
    if (tag === "textarea" || (tag === "input" && TEXTUAL_INPUT.has(kind))) c.placeholder = attr(el, "placeholder");
    if (tag === "select") {
      const opts: any[] = [];
      const walkOpts = (p: Element, groupDisabled: boolean) => {
        for (const k of elementChildren(p)) {
          if (tagOf(k) === "option") opts.push({ value: attr(k, "value") ?? textContent(k).replace(/\s+/g, " ").trim(), label: attr(k, "label") ?? textContent(k).replace(/\s+/g, " ").trim(), selected: attr(k, "selected") !== null, disabled: groupDisabled || attr(k, "disabled") !== null });
          else if (tagOf(k) === "optgroup") walkOpts(k, attr(k, "disabled") !== null);
        }
      };
      walkOpts(el, false);
      if (attr(el, "multiple") === null) {
        if (!opts.some((o) => o.selected)) { const first = opts.find((o) => !o.disabled) ?? opts[0]; if (first) first.selected = true; }
        else { let seen = false; for (let i = opts.length - 1; i >= 0; i--) if (opts[i].selected) { if (seen) opts[i].selected = false; seen = true; } }
      }
      c.options = opts;
      c.value = opts.find((o) => o.selected)?.value ?? "";
      c.selectedLabel = opts.find((o) => o.selected)?.label ?? "";
    }
    return c;
  };

  // The native list box shows its requested number of rows, each as tall as its
  // tallest option border box. Option margins do not enter the intrinsic height.
  const listHeight = (el: Element, cs: Style): string | null => {
    if (cs.inNoneTree() || cs.opts.flexParent || cs.get("writing-mode") !== "horizontal-tb" ||
        cs.get("field-sizing") === "content" || cs.get("appearance") === "base-select") return null;
    const minimum = cs.lengthPx(cs.get("min-height"), cs.fontSize());
    const maximum = cs.lengthPx(cs.get("max-height"), cs.fontSize());
    if (!/^(auto|[.\d]+px)$/.test(minimum) || !/^(none|[.\d]+px)$/.test(maximum)) return null;
    const paddingBorder = (style: Style) => {
      const sizes = ["padding-top", "padding-bottom", "border-top-width", "border-bottom-width"]
        .map(p => style.lengthPx(style.get(p), style.fontSize()));
      return sizes.every(v => /^[-.\d]+px$/.test(v)) ? sizes.reduce((n, v) => n + parseFloat(v), 0) : NaN;
    };
    let tallest = 0;
    for (const option of elementChildren(el)) {
      if (tagOf(option) !== "option" || elementChildren(option).length) return null;
      const row = stateOf(option).cs;
      if (row.inNoneTree()) continue;
      if (row.get("height") !== "auto" || row.get("white-space-collapse") === "preserve-breaks") return null;
      const fs = row.fontSize(), metrics = faceMetrics(row)?.line;
      if (!metrics || row.resolved("line-height") !== "normal") return null;
      const line = Math.round(metrics.ascent * fs) + Math.round(metrics.descent * fs) + Math.round(metrics.gap * fs);
      const minimum = row.lengthPx(row.get("min-height"), fs);
      if (!/^(auto|[.\d]+px)$/.test(minimum)) return null;
      const inset = paddingBorder(row);
      const minBox = (parseFloat(minimum) || 0) + (row.get("box-sizing") === "border-box" ? 0 : inset);
      tallest = Math.max(tallest, line + inset, minBox);
    }
    if (!tallest) return null;
    const height = tallest * (selectSize(el) || 4) + (cs.get("box-sizing") === "border-box" ? paddingBorder(cs) : 0);
    const constrained = Math.max(parseFloat(minimum) || 0, Math.min(height, maximum === "none" ? Infinity : parseFloat(maximum)));
    return Number.isFinite(constrained) ? String(constrained) + "px" : null;
  };
  type BaseSnap = Fields & {
    id: string; tag: string; attrs: Record<string, string>; style: Record<string, string>; text?: Record<string, string>;
    pseudo?: Record<string, Fields & { id: string; tag: string; style: Record<string, string>; text?: Record<string, string>; textAll?: Record<string, string> }>;
    childEls: Element[];
  };
  const baseSnapByEl = new Map<Element, BaseSnap>();
  const baseProbeCache = new Map<Element, any>();
  const baseSvgTr = new Map<Element, Record<string, string> | null>();
  const baseProbeNode = (el: Element): any => {
    const cached = baseProbeCache.get(el);
    if (cached) return cached;
    const snap = baseSnapByEl.get(el);
    if (!snap) return null;
    const st = baseStates!.get(el);
    if (!st) return null;
    const o: any = {
      id: snap.id,
      tag: snap.tag,
      attrs: snap.attrs, ...styleMetadata(snap), vars: snap.vars, parts: snap.parts, control: snap.control,
      style: snap.style,
      ...(snap.text !== undefined ? { text: snap.text } : {}),
      textAll: textOfState(st),
    };
    if (snap.svg !== undefined) {
      o.svg = snap.svg;
      let tr = baseSvgTr.get(el);
      if (tr === undefined) { tr = svgTransition(el); baseSvgTr.set(el, tr); }
      o.svgTr = tr;
    }
    if (snap.pseudo) {
      const pseudo: Record<string, any> = {};
      for (const [which, p] of Object.entries(snap.pseudo)) {
        const pw = basePseudoMemo?.get(el)?.get(which);
        const textAll = p.textAll ?? (pw ? textOf(pw.cs) : p.text);
        pseudo[which] = { id: p.id, tag: p.tag, style: p.style, ...styleMetadata(p), ...(p.text !== undefined ? { text: p.text } : {}), ...(textAll !== undefined ? { textAll } : {}) };
      }
      o.pseudo = pseudo;
    }
    const children: any[] = [];
    for (const ce of snap.childEls) {
      const cn = baseProbeNode(ce);
      if (cn) children.push(cn);
    }
    o.children = children;
    baseProbeCache.set(el, o);
    return o;
  };
  const node = (el: Element): any => {
    const id = ids.get(el)!;
    const tag = tagOf(el);
    const st = stateOf(el);
    if (probing && !probeCountersDirty && !probeChanged!.has(el) && !probeHasChangedDesc!.has(el) && !(probeDisplayDirty?.has(el)) && rootState === baseRootState && st === baseStates!.get(el) && inNone(el) === baseInNone(el)) {
      const reused = baseProbeNode(el);
      if (reused) return reused;
    }
    const { style, unresolved, vars } = st.w;
    if (unresolved.length) msgs.add(where(el), id + ": var() with no value in " + unresolved.join(", ") + " (computes as unset)");
    const attrs: Record<string, string> = {};
    for (const a of ATTRS) { const v = attr(el, a); if (v !== null) attrs[a] = unPic(v); }
    if (tag === "td" || tag === "th") {
      // HTML Living Standard §4.9.11: clamp table cell spans to browser limits.
      if (attrs.colspan !== undefined) {
        const m = /^[\t\n\f\r ]*\+?(\d+)/.exec(attrs.colspan);
        const n = m ? parseInt(m[1]!, 10) : 1;
        attrs.colspan = String(!Number.isFinite(n) || n <= 0 ? 1 : Math.min(1000, n));
      }
      if (attrs.rowspan !== undefined) {
        const m = /^[\t\n\f\r ]*\+?(\d+)/.exec(attrs.rowspan);
        const n = m ? parseInt(m[1]!, 10) : 1;
        attrs.rowspan = String(!Number.isFinite(n) || n < 0 ? 1 : Math.min(65534, n));
      }
    }
    if (site.hasBaseHref) {
      const resolveNavAttr = (attrName: string) => {
        const raw = attrs[attrName];
        if (!raw) return;
        const trimmed = raw.trim();
        if (!trimmed || trimmed.startsWith("#") || /^[a-z][a-z0-9+.-]*:/i.test(trimmed)) return;
        const abs = site.abs(trimmed, site.baseUrl);
        if (!abs) return;
        try {
          const u = new URL(abs);
          attrs[attrName] = u.origin === ORIGIN ? u.pathname + u.search + u.hash : abs;
        } catch {
          attrs[attrName] = abs;
        }
      };
      if (tag === "a" || tag === "area") resolveNavAttr("href");
      if (tag === "form") resolveNavAttr("action");
      if (tag === "button" || tag === "input") resolveNavAttr("formaction");
    }
    const candidate = tag === "img" ? imageCandidate(el, env, st.cs) : null;
    if (candidate) attrs.src = unPic(candidate.url);
    let natural: any = null;
    const picAttr = tag === "img" || (tag === "input" && (attr(el, "type") ?? "").toLowerCase() === "image") ? "src" : tag === "video" ? "poster" : null;
    if (picAttr && attrs[picAttr] !== undefined && !attrs[picAttr]!.startsWith("picture:")) {
      const raw = attrs[picAttr]!;
      const pic = site.picture(raw, site.baseUrl);
      if (pic) { attrs[picAttr] = pic.ref; natural = pic.natural; }
      else {
        msgs.add(where(el), id + ": " + picAttr + " not read as a picture: " + raw.slice(0, 120));
        delete attrs[picAttr];
      }
    } else if (picAttr && attrs[picAttr]?.startsWith("picture:")) {
        natural = site.pics.named(attrs[picAttr]!.slice(8));
        if (!natural) msgs.add(where(el), id + ": picture not in the picture store: " + attrs[picAttr]!.slice(0, 120));
      }
    if (tag === "icon") for (const a of ICON_ATTRS) { const v = attr(el, a); if (v !== null) attrs[a] = v; }
    const out: any = { id, tag, name: attr(el, "layer-name"), attrs, style, ...styleMetadata(st.w) };
    // Keep references and their labels together before hosts split regions.
    const referencedText = (ids: string) => ids.trim().split(/\s+/).map((id) => {
      const ref = getById(doc, id);
      return ref ? attr(ref, "aria-label") || textContent(ref) : "";
    }).join(" ").replace(/\s+/g, " ").trim();
    if (attrs["aria-labelledby"]) out.accessibleName = referencedText(attrs["aria-labelledby"]);
    if (attrs["aria-describedby"]) out.accessibleDescription = referencedText(attrs["aria-describedby"]);
    if (Object.keys(el.attribs).some((a) => /^on(click|pointer|touch|mouse|key|input|change)/i.test(a))) out.interactive = true;
    if (tag === "select" && !menuSelect(el) && style.height === "auto" && st.cs.winners.get("height")?.computed) {
      const height = listHeight(el, st.cs);
      if (height !== null) out.style = { ...style, height };
    }
    if ((tag === "img" || tag === "video") && natural) out.natural = candidate ? densityAdjusted(natural, candidate.density) : natural;
    if (Object.keys(vars).length) out.vars = vars;
    const hookTag = attr(el, "data-h2f-hook");
    if (hookTag) {
      let ha: any = {};
      const raw = attr(el, "data-h2f-hook-attrs");
      if (raw) { try { ha = JSON.parse(raw); } catch { msgs.add(where(el), id + ": data-h2f-hook-attrs is not JSON"); } }
      out.hook = { tag: hookTag, attrs: ha && typeof ha === "object" && !Array.isArray(ha) ? ha : {} };
    }
    const rawComp = attr(el, "data-h2f-component");
    const repeatName = attr(el, "data-h2f-repeat") || attr(el, "data-h2f-list");
    const itemAttr = attr(el, "data-h2f-item")?.trim() || null;
    const slotAttr = attr(el, "data-h2f-slot")?.trim() || null;
    const sourceAttr = attr(el, "data-h2f-source")?.trim() || null;
    const rawProps = attr(el, "data-h2f-props");
    const rawCbs = attr(el, "data-h2f-callbacks");
    const owner = attr(el, "data-h2f-owner");
    const slotOwner = attr(el, "data-h2f-slot-owner");
    const rawFrames = attr(el, "data-h2f-frames");
    const rawBind = attr(el, "data-h2f-bind");
    const rawCond = attr(el, "data-h2f-cond");
    const rawKey = attr(el, "data-h2f-key");
    if (
      rawComp || repeatName || itemAttr || slotAttr || slotOwner || sourceAttr ||
      rawProps || rawCbs || owner || rawFrames || rawBind || rawCond || rawKey
    ) {
      const comp: Record<string, unknown> = {};
      if (rawComp) {
        const parts = rawComp.split(">").map((s) => s.trim()).filter(Boolean);
        if (parts.length) {
          comp.name = parts[0];
          if (parts.length > 1) comp.chain = parts;
        }
      }
      if (rawProps) {
        try {
          const parsed = JSON.parse(rawProps);
          if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) comp.props = parsed;
        } catch {
          msgs.add(where(el), id + ": data-h2f-props is not JSON");
        }
      }
      if (rawCbs) {
        const list = rawCbs.split(",").map((s) => s.trim()).filter(Boolean);
        if (list.length) comp.callbacks = list;
      }
      if (repeatName) comp.repeat = repeatName;
      if (itemAttr) comp.itemOf = itemAttr;
      if (slotAttr) comp.slot = slotAttr;
      if (slotOwner) comp.slotOwner = slotOwner;
      if (sourceAttr) comp.sourceModule = sourceAttr;
      if (owner) comp.owner = owner;
      for (const key of ["frames", "bind", "cond"]) {
        const raw = attr(el, "data-h2f-" + key);
        if (!raw) continue;
        try {
          const value = JSON.parse(raw);
          if (value && typeof value === "object" && Array.isArray(value) === (key !== "bind")) comp[key] = value;
        } catch {
          msgs.add(where(el), id + ": data-h2f-" + key + " is not JSON");
        }
      }
      if (rawKey) {
        try {
          const { path, value } = JSON.parse(rawKey);
          if (typeof value === "string" || typeof value === "number") comp.itemKey = { ...(typeof path === "string" && { path }), value };
        } catch {
          msgs.add(where(el), id + ": data-h2f-key is not JSON");
        }
      }
      if (!comp.frames && comp.name && pc.components) {
        comp.frames = [{ name: comp.name, props: comp.props ?? {}, callbacks: comp.callbacks ?? [], source: sourceAttr ?? undefined }];
      }
      if (Object.keys(comp).length) out.component = comp;
    }
    const callbackAttr = attr(el, "data-h2f-callback");
    if (callbackAttr && callbackAttr.trim()) out.callback = callbackAttr.trim();
    const rawEvents = attr(el, "data-h2f-events");
    if (rawEvents) {
      const events = parseEventBindings(rawEvents);
      if (events) out.events = events;
      else msgs.add(where(el), id + ": data-h2f-events is not JSON");
    }
    if (tag === "icon" || hookTag === "icon") {
      const raw = out.hook?.attrs?.color ?? attrs.color;
      if (typeof raw === "string" && /var\(/i.test(raw)) {
        const resolved = subst(raw, (key) => st.customs.get(key) ?? null);
        const source = varSource(raw, st.customs);
        if (resolved != null) attrs.color = resolved.trim();
        if (source && !/^currentcolor$/i.test(attrs.color ?? "")) out.vars = { ...vars, color: source };
      }
      const named = typeof raw === "string" && /var\(/i.test(raw) ? attrs.color : raw;
      if (typeof named === "string" && /^currentcolor$/i.test(named.trim())) attrs.color = st.cs.resolved("color");
    }
    const cs = st.cs;
    if (tag === "svg") {
      svgAt = where(el);
      const strippedH2f: [Element, [string, string][]][] = [];
      const stripH2f = (n: Element) => {
        const saved: [string, string][] = [];
        for (const k of Object.keys(n.attribs)) {
          if (k.startsWith("data-h2f-")) {
            saved.push([k, n.attribs[k]!]);
            delete n.attribs[k];
          }
        }
        if (saved.length) strippedH2f.push([n, saved]);
        for (const c of n.children as AnyNode[]) if (isElement(c)) stripH2f(c);
      };
      stripH2f(el);
      try {
        out.svg = svgMarkup(el, svgCtx);
      } finally {
        for (const [n, saved] of strippedH2f) for (const [k, v] of saved) n.attribs[k] = v;
      }
      if (/currentColor/i.test(out.svg)) out.text = textOfState(st);
      if (x.svgText || probing) out.textAll = textOfState(st);
    } else {
      const children: any[] = [];
      let hasText = false;
      let lines = false;
      for (const k of fallbackHosts.has(id) ? [] : (el.children as AnyNode[])) {
        if (isElement(k)) {
          if (!ids.has(k)) continue;
          if (stateOf(k).cs.get("display").startsWith("inline")) lines = true;
          if (probing && !probeAll && !probeNeedWalk!.has(k)) continue;
          children.push(node(k));
        } else if (isText(k)) {
          if (!keepText(k, el)) continue;
          children.push({ text: k.data });
          lines = true;
          if (k.data.trim() !== "") hasText = true;
        }
      }
      const pseudo: any = {};
      const pw: Record<string, WinnerOut | null> = {};
      for (const which of ["before", "after"]) {
        pw[which] = pseudoOf(el, which);
        const p = pw[which];
        if (p && pseudoText(p.cs, el, which) && p.cs.get("display").startsWith("inline")) lines = true;
      }
      const isControl = CONTROL_TAGS.has(tag) && !(tag === "input" && (attr(el, "type") ?? "").toLowerCase() === "hidden");
      if (hasText || (lines && !/^(inline-)?(flex|grid)$/.test(cs.get("display"))) || isControl) out.text = textOfState(st);
      if (x.allText || probing) out.textAll = textOfState(st);
      for (const which of ["before", "after"]) {
        const p = pw[which];
        if (!p) continue;
        const content = pseudoText(p.cs, el, which);
        if (!content || p.cs.get("display") === "none") continue;
        const o: any = { id: id + "::" + which, tag: "::" + which, name: null, attrs: {}, style: p.style, ...styleMetadata(p), ...(Object.keys(p.vars).length ? { vars: p.vars } : {}), children: content.text ? [{ text: content.text }] : [], states: {}, ranges: [] };
        if (content.text.trim()) o.text = textOf(p.cs);
        if (x.allText || probing) o.textAll = textOf(p.cs);
        pseudo[which] = o;
      }
      const itype = (attr(el, "type") ?? "text").toLowerCase();
      if ((tag === "textarea" || (tag === "input" && TEXTUAL_INPUT.has(itype))) && (attr(el, "placeholder") ?? "") !== "") {
        const p = pseudoOf(el, "placeholder")!;
        pseudo.placeholder = { id: id + "::placeholder", tag: "::placeholder", name: null, attrs: {}, style: p.style, ...styleMetadata(p), ...(Object.keys(p.vars).length ? { vars: p.vars } : {}), text: textOf(p.cs), children: [{ text: attr(el, "placeholder") }], states: {}, ranges: [] };
        if (x.allText || probing) pseudo.placeholder.textAll = pseudo.placeholder.text;
      }
      const marker = markerOf(el, id, cs);
      if (marker) pseudo.marker = marker;
      const forcedElStates = activeForce?.states.get(el);
      if ((tag === "dialog" && forcedElStates?.has("modal")) || (attr(el, "popover") !== null && forcedElStates?.has("popover-open"))) {
        const bp = pseudoOf(el, "backdrop");
        if (bp && bp.cs.get("display") !== "none") {
          pseudo.backdrop = {
            id: id + "::backdrop",
            tag: "::backdrop",
            name: null,
            attrs: {},
            style: bp.style,
            ...styleMetadata(bp),
            ...(Object.keys(bp.vars).length ? { vars: bp.vars } : {}),
            children: [],
            states: {},
            ranges: [],
          };
        }
      }
      const parts = partsOf(el, tag, itype);
      if (parts) out.parts = parts;
      if (Object.keys(pseudo).length) out.pseudo = pseudo;
      if (isControl) {
        out.control = controlOf(el, tag);
        if (tag === "input" && /^(date|datetime-local|month|week)$/.test(itype) && !cs.winners.get("color")?.authored) {
          out.control.nativeColor = true;
        }
      }
      if (tag === "video" && !attr(el, "poster")) msgs.add(where(el), "video with no poster: its first frame is not drawn here");
      if (tag === "audio") delete attrs.src;
      if (tag === "canvas" || tag === "iframe" || tag === "embed" || tag === "object") msgs.add(where(el), tag + ": what it draws needs a browser (left out)");
      if (tag === "canvas") { const ft = textContent(el).replace(/\s+/g, " ").trim(); if (ft) out.fallbackText = ft; }
      out.children = children;
    }
    out.states = {};
    out.ranges = [];
    return out;
  };

  const tree = node(root);

  // fonts: the faces Chrome would load, one per (family, weight, style) some drawn text asks for: the first family of
  // its list that the page declares, the face of that family nearest the weight and style (CSS font matching)
  const fonts: any[] = [];
  const picked = new Set<any>();
  const sysPicked = new Map<string, any>();
  const passed = new Set<(typeof author.fonts)[0]>();
  // HTML elements only: an svg's inside is no CSS box, and replaced elements hold no line boxes
  const isHtml = (el: Element) => ((el as any).namespace ?? "http://www.w3.org/1999/xhtml") === "http://www.w3.org/1999/xhtml";
  const REPLACED = new Set(["img", "video", "canvas", "iframe", "embed", "object", "input", "select", "textarea", "button", "meter", "progress", "audio"]);
  const linesOwnFont = (el: Element, cs: Style): boolean => {
    if (!isHtml(el) || REPLACED.has(el.name)) return false;
    if (!/^(block|inline-block|list-item|flow-root|table-cell|table-caption)$/.test(cs.get("display"))) return false;
    for (const k of el.children as AnyNode[]) {
      const ks = states.get(k as Element);
      if (!ks || !isHtml(k as Element)) continue;
      const pos = ks.cs.get("position");
      if (/^inline/.test(ks.cs.get("display")) && pos !== "absolute" && pos !== "fixed" && ks.cs.get("float") === "none") return true;
    }
    return false;
  };
  /** The faces Chrome loads to draw text in this style. Character by character, the first family whose face has the
   * character draws it (a system face's characters from sysfonts-cmap.json); a face that lacks it passes it on, and a
   * later web face it reaches loads as well. A character no family has goes to Chrome's system fallback
   * (sysfallback.json) from the primary face: the first character left is asked for, and the face that gives draws every
   * character left that it has (FontFallbackIterator's hint), then the next one left is asked for. */
  let emojiDrawn = false;
  const FONT_DESC = ["font-family", "font-size", "font-weight", "font-style", "font-stretch", "font-variant-caps", "font-variant-numeric", "font-variant-ligatures", "font-variant-east-asian", "font-feature-settings", "font-variation-settings", "font-kerning", "font-optical-sizing", "letter-spacing", "word-spacing", "text-rendering", "-webkit-locale"];
  const sysCovers = (ps: string, cp: number) => { const c = sysCoverage(ps); return c ? c(cp) : true; };
  const siblingsOf = (ps: string) => SYS_BY_FAMILY.get(SYS_BY_PS.get(ps)?.family.toLowerCase() ?? "") ?? [];
  const want = (cs: Style, text: string, space = false, scanSystem = true) => {
    const style = cs.get("font-style"), wt = parseFloat(cs.get("font-weight")) || 400;
    type Fam = { kind: "author"; face: (typeof author.fonts)[0] } | { kind: "sys"; face: any } | { kind: "unknown"; name: string };
    const fams: Fam[] = [];
    for (const { name: fam, unknown, generic } of fontFamilies(cs)) {
      if (!generic) {
        const faces = facesOf.get(fam);
        // a web face whose file is not there fails to load in Chrome: it draws nothing, and the next family draws (with
        // none left, the default face); it is kept for the fonts message (probed, Chrome 156).
        // For quoted "system-ui" / BlinkMacSystemFont (unknown: true), Chrome falls through to .SF NS on failure.
        if (faces) {
          const best = authorFace(faces, cs);
          if (best && !failedFace(best)) { fams.push({ kind: "author", face: best }); continue; }
          if (best) picked.add(best);
          if (!unknown) continue;
        }
      }
      if (unknown) { fams.push({ kind: "unknown", name: fam }); continue; }
      const sys = sysFamily(fam);
      const f = sys ? nearestFace(sys, style, wt) : null;
      if (f) fams.push({ kind: "sys", face: f });
    }
    // an emoji sequence of more than one character (VS16, keycap, flag, modifier, ZWJ and tag sequences): Chrome draws it
    // in Apple Color Emoji, even when a family of the list has its first character (probed, Chrome 156: "☀️" in Apple
    // Symbols, "©️" in Helvetica). A single Emoji_Presentation character goes through the list as any character (Apple
    // Symbols draws "⌚"), and the system fallback gives Apple Color Emoji for it (sysfallback.json); so does VS15 when
    // no face of the list has the character (scripts/emoji-probe.ts)
    if (EMOJI_HINT.test(text)) text = text.replace(EMOJI_SEQ, (seq: string, at: number, all: string) => { if ([...seq].length < 2 || all[at + seq.length] === "\u{FE0E}") return seq; emojiDrawn ||= scanSystem; return ""; });
    // variation selectors and the zero width joiner draw no glyph of their own
    const chars = new Set([...text].map((ch) => ch.codePointAt(0)!).filter((cp) => cp !== 0 && cp !== 9 && cp !== 10 && cp !== 13 && cp !== 32 && cp !== 0xa0 && cp !== 0x200d && !(cp >= 0xfe00 && cp <= 0xfe0f)));
    // a space between words draws too (a glyph of the first family that has it)
    if (space || /\S\s+\S/.test(text)) chars.add(0x20);
    if (!fams.length) {
      // no family the page or the machine has: Chrome's default face
      const f = nearestFace(SYS_BY_FAMILY.get(localeGenerics(cs).standard)!, style, wt);
      if (!f) return;
      if (scanSystem) sysPicked.set(f.ps, f);
      if (!chars.size) return;
      fams.push({ kind: "sys", face: f });
    }
    // the primary font: Chrome passes every web face still loading until a face it can draw with now (a system face);
    // only the first web face starts loading (FontFallbackList::DeterminePrimarySimpleFontData)
    const firstWeb = fams.findIndex((f) => f.kind !== "author");
    for (const f of firstWeb < 0 ? fams : fams.slice(0, firstWeb)) if (f.kind === "author") passed.add(f.face);
    if (fams[0]?.kind === "author") picked.add(fams[0].face);
    // text presentation asked for (VS15) on an Emoji_Presentation character: CoreText's text fallback
    const vs15 = new Set<number>();
    if (text.includes("\u{FE0E}")) for (const m of text.matchAll(/(\p{Emoji_Presentation})\u{FE0E}/gu)) vs15.add(m[1]!.codePointAt(0)!);
    const left: number[] = [];
    for (const cp of chars) {
      let drawn = false;
      for (const f of fams) {
        if (f.kind === "unknown") {
          // the system UI faces: a character their face lacks passes on, as for any system family
          const ui = UI_FACE[f.name];
          if (ui && !sysCovers(ui, cp)) continue;
          if (scanSystem) msgs.add(htmlPath, "text in the " + f.name + " family: the face Chrome picks is not listed here");
          drawn = true;
          break;
        }
        if (f.kind === "sys") {
          if (!sysCovers(f.face.ps, cp)) continue;
          // Apple's colour face, listed as the resolver lists it (EMOJI_FACE)
          if (scanSystem) {
            if (f.face.family === EMOJI_FAMILY) emojiDrawn = true;
            else sysPicked.set(f.face.ps, f.face);
          }
          drawn = true;
          break;
        }
        picked.add(f.face);
        const file = fileOfFace(f.face);
        const cov = file ? coverageOf(file) : null;
        if (!cov || cov(cp)) { drawn = true; break; }
      }
      if (!drawn) left.push(cp);
    }
    if (!scanSystem || !left.length) return;
    // the system fallback's class: the primary face's (a web face, monospace or not, or a system family it records)
    const p = fams[0]!;
    const pFile = p.kind === "author" ? fileOfFace(p.face) : null;
    const cls = p.kind === "author" ? (pFile && fontInfo(pFile)?.fixed ? "web-mono" : "web") : p.kind === "sys" ? fallbackClass(String(p.face.family).toLowerCase()) ?? "web" : "web";
    const U = (cp: number) => "U+" + cp.toString(16).toUpperCase().padStart(4, "0") + " in " + cs.get("font-family");
    // by script run (Common and Inherited characters join the run before them, or the one after at the start): within a
    // run, Chrome asks the fallback for the first character left of the run's own script (else the first left), and the
    // face it gives draws every character left that it has; then the next (probed, Chrome 156: "→Ж" in Courier draws
    // Ж in Times and → in Menlo, though Menlo has Ж; "→Ȣ" draws both in Monaco, the face for Ȣ)
    const holes = new Set(left);
    const runs: number[][] = [];
    let cur: number[] | null = null, curScript: string | null = null, lead: number[] = [];
    for (const ch of text) {
      const cp = ch.codePointAt(0)!;
      const s = scriptOf(cp);
      if (s !== null && s !== curScript) { cur = [...lead]; lead = []; runs.push(cur); curScript = s; }
      const into = cur ?? lead;
      if (holes.has(cp) && !into.includes(cp)) into.push(cp);
    }
    if (lead.length) runs.push(lead);
    for (const run of runs) {
      const rest = run.filter((cp) => holes.has(cp));
      while (rest.length) {
        const cp = rest.find((c) => scriptOf(c) !== null) ?? rest[0]!;
        const ps = systemFallback(cls, cp, wt, style !== "normal", siblingsOf, sysCovers, vs15.has(cp));
        let face = ps ? SYS_BY_PS.get(ps) : undefined;
        // The fallback table is recorded without a language. Chrome uses the
        // language's CJK family when the primary face lacks an East Asian glyph.
        if (face?.family === "PingFang SC" && /[\p{Script_Extensions=Han}\p{Script_Extensions=Hiragana}\p{Script_Extensions=Katakana}\p{Script_Extensions=Hangul}\uFF00-\uFFEF]/u.test(String.fromCodePoint(cp))) {
          const locale = localeGenerics(cs);
          const local = locale !== LATIN_FACES ? SYS_BY_FAMILY.get(locale.standard) : undefined;
          const chosen = local && nearestFace(local, style, wt);
          if (chosen && sysCovers(chosen.ps, cp)) face = chosen;
        }
        if (!ps || !face) {
          msgs.add(htmlPath, U(cp) + (ps ? ": Chrome's system fallback draws it in " + ps + ", a face with no file in the system font folders (not listed)" : ": no listed face has it and the fallback table has no answer for it (not listed)"));
          rest.splice(rest.indexOf(cp), 1);
          continue;
        }
        if (face.family === EMOJI_FAMILY) emojiDrawn = true;
        else sysPicked.set(face.ps, face);
        for (let i = rest.length - 1; i >= 0; i--) if (rest[i] === cp || sysCovers(face.ps, rest[i]!)) rest.splice(i, 1);
      }
    }
  };
  void wantWeightDist;
  // a whitespace run the tree keeps (between inline-level boxes, or preserved) is laid out: collapsed, it draws one space
  // in its parent's font (CSS.getPlatformFontsForNode counts it, at font-size 0 too), unless a <br> is beside it (a
  // collapsible space before a forced break is removed, and one after it starts a line); preserved, its spaces and tabs
  const isBr = (n: AnyNode | null) => !!n && isElement(n) && tagOf(n) === "br";
  const keptWs = (k: AnyNode, el: Element) => isText(k) && k.data !== "" && k.data.trim() === "" && (wsKeys.has(wsKey(k, el)) || !!x.keepWs?.has(wsKey(k, el)));
  const drawsSpace = (el: Element) => (el.children as AnyNode[]).some((k) => keptWs(k, el) && (/^(preserve|preserve-spaces|break-spaces)$/.test(stateOf(el).cs.get("white-space-collapse")) ? /[ \t]/.test((k as any).data as string) : !isBr(k.prev) && !isBr(k.next)));
  const drawsText = (el: Element) => (el.children as AnyNode[]).some((k) => isText(k) && k.data.trim() !== "") || drawsSpace(el);
  const ownText = (el: Element) => (el.children as AnyNode[]).filter(isText).map((k) => (k as any).data as string).join("");
  // nothing in a display: none tree is laid out, so its text loads no face (the page's other widths are read too)
  // a paragraph's text in one font description is shaped as one (Chrome's fallback chains across its inline boxes, not
  // across blocks): the text of each element is put with its block container's, by font description, in document order
  const blockOf = (el: Element): Element => { const d = stateOf(el).cs.get("display"); const p = parentElement(el); return (d === "inline" || d === "contents") && p ? blockOf(p) : el; };
  const paragraphs = new Map<string, { cs: Style; text: string; space: boolean }>();
  const blockIds = new Map<Element, number>();
  for (const [el, st] of states) {
    // a textarea's text is in its inner editor, whose glyphs the node's platform fonts never count (probed, Chrome 156)
    if (!ids.has(el) || inNone(el) || !drawsText(el) || tagOf(el) === "textarea") continue;
    const b = blockOf(el);
    if (!blockIds.has(b)) blockIds.set(b, blockIds.size);
    const key = blockIds.get(b) + "|" + FONT_DESC.map((k) => st.cs.get(k)).join("|");
    const g = paragraphs.get(key);
    const space = drawsSpace(el);
    if (g) { g.text += ownText(el); g.space ||= space; }
    else paragraphs.set(key, { cs: st.cs, text: ownText(el), space });
  }
  // a marker's text (a string or a counter; Chrome paints the symbols disc, circle, square and the disclosure triangles as
  // shapes, no face): an outside marker is a block of its own, an inside one leads its list item's first line
  for (const [el, st] of states) {
    if (!ids.has(el) || inNone(el) || !st.cs.get("display").includes("list-item") || st.cs.get("list-style-image") !== "none") continue;
    const type = st.cs.get("list-style-type");
    if (/^(none|disc|circle|square|disclosure-open|disclosure-closed)$/.test(type)) continue;
    const p = pseudoOf(el, "marker");
    if (!p) continue;
    const text = counterText(el, type);
    if (!markerInside(st.cs)) { want(p.cs, text); continue; }
    if (!blockIds.has(el)) blockIds.set(el, blockIds.size);
    const key = blockIds.get(el) + "|" + FONT_DESC.map((k) => p.cs.get(k)).join("|");
    const g = paragraphs.get(key);
    if (g) g.text = text + g.text;
    else want(p.cs, text);
  }
  // ::before/::after content (strings, attr(), quotes) draws in the pseudo-element's style: an inline one is in its
  // element's paragraph, any other is a block of its own (the resolver reads a pseudo-element's fonts when it has text)
  const NO_PSEUDO = /^(input|textarea|select|img|video|audio|canvas|iframe|embed|object|br|wbr|meter|progress)$/;
  for (const [el] of states) {
    if (!ids.has(el) || inNone(el) || NO_PSEUDO.test(tagOf(el)) || !isHtml(el)) continue;
    for (const which of ["before", "after"]) {
      const p = pseudoOf(el, which);
      if (!p || p.cs.get("display") === "none") continue;
      const t = pseudoText(p.cs, el, which);
      if (!t || !/[^\t\r\n ]/.test(t.text)) continue;
      if (!/^(inline|contents)$/.test(p.cs.get("display"))) { want(p.cs, t.text); continue; }
      const b = blockOf(el);
      if (!blockIds.has(b)) blockIds.set(b, blockIds.size);
      const key = blockIds.get(b) + "|" + FONT_DESC.map((k) => p.cs.get(k)).join("|");
      const g = paragraphs.get(key);
      if (g) g.text = which === "before" ? t.text + g.text : g.text + t.text;
      else paragraphs.set(key, { cs: p.cs, text: t.text, space: false });
    }
  }
  // a control's own text, as CSS.getPlatformFontsForNode counts it (probed, Chrome 156): a text input's value, else its
  // placeholder (in ::placeholder's style); a submit, reset or button input's label; a textarea's placeholder while it
  // is empty (never its text)
  const LABEL: Record<string, string> = { submit: "Submit", reset: "Reset", button: "" };
  for (const [el, st] of states) {
    if (!ids.has(el) || inNone(el)) continue;
    const tag = tagOf(el);
    if (tag !== "input" && tag !== "textarea") continue;
    const type = typeOf(el);
    const textual = tag === "input" && TEXTUAL_INPUT.has(type);
    const ph = attr(el, "placeholder") ?? "";
    if (textual) {
      const v = attr(el, "value") ?? "";
      if (v !== "") want(st.cs, type === "password" ? "\u{2022}".repeat([...v].length) : v);
      else if (ph !== "") { const p = pseudoOf(el, "placeholder"); if (p) want(p.cs, ph); }
    } else if (tag === "input" && type in LABEL) {
      const label = attr(el, "value") ?? LABEL[type]!;
      if (label !== "") want(st.cs, label);
    } else if (tag === "textarea") {
      // The native editor loads web faces, but CDP does not report its system glyphs on the textarea node.
      const value = textContent(el);
      if (value) want(st.cs, value, false, false);
      else if (ph) {
        const p = pseudoOf(el, "placeholder");
        if (p) want(p.cs, ph);
      }
    }
  }
  // SVG descendants have no page node IDs. The text remains in svg markup and uses the same font matcher as HTML.
  for (const el of ids.keys()) {
    if (tagOf(el) !== "svg" || inNone(el)) continue;
    for (const [cs, text] of svgTextRuns(el, svgCtx.cs)) want(cs, text);
  }
  for (const g of paragraphs.values()) want(g.cs, g.text, g.space);
  // a block container whose line boxes hold an inline-level box needs its own primary font for the strut, text or not
  for (const [el, st] of states) if (ids.has(el) && !inNone(el) && !drawsText(el) && linesOwnFont(el, st.cs)) want(st.cs, "");
  // a face the primary-font walk passed reports loaded when its file arrives: one font resource per address, fetched by
  // another face that started loading
  const loadedFiles = new Set([...picked].map(fileOfFace).filter(Boolean));
  for (const f of passed) if (!picked.has(f)) { const file = fileOfFace(f); if (file && loadedFiles.has(file)) picked.add(f); }
  // FORMAT lists TrueType/OpenType: a WOFF or WOFF2 face is the resolver's converted copy, kept once per file by content
  // under <fonts-dir>/files/<sha1, 12 digits>-<name>.ttf|.otf (fontTools stamps head.modified as it converts, so a
  // conversion made here would not be the same file); the source file when the fonts directory has no copy
  const sfntOf = (file: string, at: string): string => {
    if (!/\.woff2?$/i.test(file)) return file;
    if (opts.fontsDir) {
      const hash = createHash("sha1").update(readFileSync(file)).digest("hex").slice(0, 12);
      const stem = opts.fontsDir + "/files/" + hash + "-" + basename(file).replace(/\.(woff2?|ttf|otf|ttc)$/i, "").replace(/[^\w.-]+/g, "_").slice(0, 40);
      for (const ext of [".ttf", ".otf"]) if (existsSync(stem + ext)) return stem + ext;
    }
    msgs.add(at, "page font " + basename(file) + " is WOFF: no TrueType/OpenType copy in the fonts directory (listed as it is)");
    return file;
  };
  const fontOrder = new Map<any, number>();
  for (const f of author.fonts) {
    if (!picked.has(f)) continue;
    const file = f.urls.find((u) => !/^[a-z]+:/i.test(u) && existsSync(u));
    if (!file) { msgs.add(f.at, "@font-face " + f.family + ": no local file (" + f.urls.join(", ") + ")"); continue; }
    const face: any = { family: f.family, file: sfntOf(file, f.at), weight: weightOf(f.weight), style: f.style || "normal" };
    if (!/^(normal|100%)$/.test(f.stretch)) face.stretch = f.stretch;
    fontOrder.set(face, author.fonts.indexOf(f));
    fonts.push(face);
  }
  const listed = new Set<string>();
  for (const f of sysPicked.values() as Iterable<SysFace>) {
    // A face of a collection (.ttc) needs a file of its own, the first one too: what loads a font takes one face. It is
    // the one in the fonts directory (sys/<PostScript name>.ttf), the resolver's or written there now.
    const own = opts.fontsDir ? ownFile(f, opts.fontsDir) : null;
    if (f.index > 0 && !own) {
      // A face with no outlines a font loader draws (PingFang SC Medium has Apple's hvgl alone) is stood in for by the
      // regular of its family, or the face nearest it.
      let others = opts.fontsDir ? (SYS_BY_FAMILY.get(f.family.toLowerCase()) ?? []).filter((o) => o.ps !== f.ps && /\.ttc$/i.test(o.file)) : [];
      let near: SysFace | null = null;
      while (others.length && !(near = nearestFace(others, f.style, 400)!, ownFile(near, opts.fontsDir!))) { others = others.filter((o) => o !== near); near = null; }
      if (!near) { msgs.add(htmlPath, "system face " + f.ps + " is face " + f.index + " of " + f.file + ": its own file is not extracted here (left out of fonts)"); continue; }
      msgs.add(htmlPath, "system face " + f.ps + " has no outlines to extract: " + near.ps + " is listed for it");
      if (!sysPicked.has(near.ps) && !listed.has(near.ps)) { listed.add(near.ps); fonts.push({ family: f.name ?? f.family, file: ownFile(near, opts.fontsDir!), weight: near.weight, style: near.style }); }
      continue;
    }
    // listed under the name Chrome reports for the face (sysfonts.json name: "Avenir Next Medium" for AvenirNext-Medium)
    fonts.push({ family: f.name ?? f.family, file: own ?? f.file, weight: f.weight, style: f.style });
  }
  // emoji: drawn in Apple's colour face, listed as the resolver lists it (EMOJI_FACE)
  if (emojiDrawn) fonts.push({ family: EMOJI_FAMILY, file: "/System/Library/Fonts/Apple Color Emoji.ttc", weight: "1 1000", style: "normal" });
  // ------------------------------------------------------------------------------------------- (step 5) motion
  // FORMAT v2 motion, as the resolver's keyframes() and @starting-style read them.
  // keyframes: for each element (document order) and its ::before/::after with content, each animation-name with an
  // @keyframes rule: the frames resolved against that element (longhands, physical; var() substituted, em/rem and absolute
  // units in px). A name whose frames differ on a later element is written again as name@<id> and that element's
  // animation-name renamed.
  const framesOf = (rule: AtRule, el: Element, cs: Style, customs: Map<string, string>, parentSize: number): any[] => {
    const ownSize = parseFloat(cs.get("font-size")) || 16;
    const wm = cs.get("writing-mode"), rtl = cs.get("direction") === "rtl";
    const frames: any[] = [];
    for (const kf of (rule.nodes ?? []) as any[]) {
      if (kf.type !== "rule") continue;
      const offsets = String(kf.selector).split(",").map((s) => s.trim().toLowerCase()).map((s) => (s === "from" ? 0 : s === "to" ? 1 : parseFloat(s) / 100)).filter((o) => Number.isFinite(o) && o >= 0 && o <= 1);
      const style: Record<string, string> = {};
      let easing: string | null = null;
      for (const d of (kf.nodes ?? []) as any[]) {
        if (d.type !== "decl" || d.important) continue;
        const name = String(d.prop).toLowerCase();
        let value = String(d.value);
        if (/var\(/i.test(value)) {
          const r = subst(value, (n) => customs.get(n) ?? null);
          if (r === null || /^\s*$/.test(r)) continue;
          value = r === value ? r : r.replace(/\s{2,}/g, " ").trim();
        }
        if (!value.trim()) continue;
        if (name === "animation-timing-function") { const e = expand(name, value); if (e.length) easing = e[0]![1]; continue; }
        // a keyframe takes no animation-* but its timing function (CSS Animations 1)
        if (name.startsWith("animation")) continue;
        for (const [lh0, v0] of expand(name, value)) {
          const lh = physical(lh0, wm, rtl);
          style[lh] = cs.absolutize(v0, lh === "font-size" ? parentSize : ownSize, {
            emFluid: lh === "font-size" ? cs.fluidParentFontSizeExpr() : cs.fluidFontSizeExpr(),
            preserveFluid: true,
          });
        }
      }
      for (const o of offsets) frames.push(easing ? { offset: Math.round(o * 1e6) / 1e6, style, easing } : { offset: Math.round(o * 1e6) / 1e6, style });
    }
    frames.sort((a, b) => a.offset - b.offset);
    return frames;
  };
  // starting: an element's style with the @starting-style rules that match it added last (their declarations after every
  // other, as the resolver adds them), where it differs from the element's style
  const startingOf = (el: Element, style: Record<string, string>): Record<string, string> | null => {
    const rules = author.starting ?? [];
    if (!rules.length) return null;
    const sc: Cand[] = [];
    let k = 0;
    const cctx = containerCtxFor(parentElement(el));
    for (const r of rules) {
      if (r.containers?.length && (!cctx || !containerQueriesMatch(r.containers, cctx.stack, cctx.rootFontSize, cctx.vw, cctx.vh))) continue;
      if (!r.sels.some((s) => !s.pseudo && s.test(el))) continue;
      for (const d of r.decls) sc.push({ name: d.name, value: d.value, important: d.important, origin: "author", order: 9e8 + k++, at: r.at } as Cand);
    }
    if (!sc.length) return null;
    const st = stateOf(el), parent = parentElement(el), dp = parent ? displayParent(el) : null;
    const flexParent = !!dp && /^(inline-)?(flex|grid)$/.test(stateOf(dp).cs.get("display"));
    const sw = winners([...st.cands, ...sc], st.customs, { parent: parent ? stateOf(parent).cs : null, root: rootState ? rootState.cs : null, isRoot: el === docEl, pseudo: null, tag: tagOf(el), menuSelect: menuSelect(el), flexParent, note: () => {} }).style;
    const d: Record<string, string> = {};
    for (const [lh, v] of Object.entries(sw)) if (style[lh] !== v) d[lh] = v;
    return Object.keys(d).length ? d : null;
  };
  const motionOf = (tree: any) => {
    const keyframes: Record<string, any[]> = {};
    const sig: Record<string, string> = {};
    const index = indexTree(tree);
    for (const [el, id] of ids) {
      const n = index.get(id);
      if (n && !n.svg) { const s = startingOf(el, n.style ?? {}); if (s) n.starting = { style: s }; }
      const st = stateOf(el);
      const parent = parentElement(el);
      for (const which of [null, "before", "after"] as const) {
        let cs = st.cs;
        if (which) { const p = pseudoOf(el, which); if (!p || !pseudoText(p.cs, el, which)) continue; cs = p.cs; }
        const an = cs.get("animation-name");
        if (!an || an === "none") continue;
        const parentSize = parseFloat((which ? st.cs : parent ? stateOf(parent).cs : st.cs).get("font-size")) || 16;
        for (const name0 of topLevelItems(an)) {
          const name = name0.trim().replace(/^["']|["']$/g, "");
          const rule = author.keyframes[name];
          if (!rule?.node) continue;
          const frames = framesOf(rule.node, el, cs, st.customs, parentSize);
          const s = JSON.stringify(frames);
          if (!(name in keyframes)) { keyframes[name] = frames; sig[name] = s; continue; }
          if (sig[name] === s) continue;
          const pid = id + (which ? "::" + which : "");
          const alt = name + "@" + pid;
          keyframes[alt] = frames;
          const node = index.get(pid);
          const v = node?.style?.["animation-name"];
          if (typeof v === "string") node.style["animation-name"] = topLevelItems(v).map((x) => (x.trim() === name ? alt : x.trim())).join(", ");
          else msgs.add(where(el), "keyframes " + alt + ": " + pid + " takes " + name + " from an ancestor's or a state's animation-name; not renamed");
        }
      }
    }
    return { keyframes };
  };

  // tokens: resolved custom properties declared on html, body, or the page's
  // top-level wrapper root (e.g. `.app-root` / `.page-root` inside `#h2f-board`).
  const tokens: Record<string, string> = {};
  const tokenRoots: Element[] = [docEl];
  const bodyEl = elementChildren(docEl).find((e) => tagOf(e) === "body");
  if (bodyEl) tokenRoots.push(bodyEl);
  if (root !== docEl && root !== bodyEl) {
    tokenRoots.push(root);
  } else if (bodyEl) {
    const contentKids = elementChildren(bodyEl).filter(
      (e) => !/^(?:style|script|link|meta|template)$/i.test(tagOf(e)),
    );
    if (contentKids.length === 1) tokenRoots.push(contentKids[0]!);
  }
  for (const el of tokenRoots) {
    const st = states.get(el);
    if (!st) continue;
    for (const c of st.cands) {
      if (c.name.startsWith("--") && c.origin !== "ua") {
        const v = st.customs.get(c.name);
        if (v !== undefined) {
          const resolved = /var\(/i.test(v) ? resolveVars(v, st.customs) : v;
          const clean = (resolved || v).trim();
          if (clean && !/var\(/i.test(clean)) tokens[c.name] = clean;
        }
      }
    }
  }
  const motion = motionOf(tree);
  const isFrame = tree.style.width === opts.viewport.width + "px" && tree.style.height === opts.viewport.height + "px";
  const page = {
    format: "h2f.page/3",
    ...(pc.components && { components: pc.components }),
    source: htmlPath,
    sourceBytes: { html: nonWsBuf(buf), css: author.cssBytes, svg: svgBytes },
    viewport: { width: opts.viewport.width, height: opts.viewport.height },
    frame: isFrame ? tree.id : null,
    fonts,
    tokens,
    stateIndex: {},
    keyframes: motion.keyframes,
    root: tree,
  };

  // ------------------------------------------------------------------------------------------- (step 4) states
  // A condition (FORMAT states): owners whose states are forced (hover, focus ...) or toggled (checked, disabled ...). A
  // probe matches again only the rules that name those states; an element whose matches change, and what is under it,
  // is cascaded again, and the nodes around them are built again. It answers the node outputs of those subtrees (the
  // rest is the base's).
  const nearestStamped = (e: Element | null): Element | null => { for (let a = e; a; a = parentElement(a)) if (ids.has(a)) return a; return null; };
  const KIND_RE: Record<string, RegExp> = {
    hover: /:hover\b/i, active: /:active\b/i, focus: /:focus(?![-\w])/i, "focus-visible": /:focus-visible/i, "focus-within": /:focus-within/i,
    checked: /:checked/i, disabled: /disabled|enabled|read-only|read-write/i, "placeholder-shown": /placeholder-shown/i,
    open: /open|closed|details/i, modal: /modal|dialog|open|backdrop/i, "popover-open": /popover|backdrop/i,
    target: /:target(?![-\w])/i, "target-within": /:target-within\b/i, "user-invalid": /user-invalid/i,
  };
  const pseudoSig = (o: any) => JSON.stringify(Object.entries(o.pseudo ?? {}).map(([w, p]: [string, any]) => [w, p.style, p.text ?? null]));  const kindsOfRule = new Map<Rule, Set<string>>();
  const ruleKinds = (r: Rule) => {
    let k = kindsOfRule.get(r);
    if (!k) {
      k = new Set();
      const t = r.sels.map((s) => s.text).join(",");
      for (const [n, re] of Object.entries(KIND_RE)) if (re.test(t)) k.add(n);
      kindsOfRule.set(r, k);
    }
    return k;
  };
  const baseMatch = new Map<Compiled, Set<Element>>();
  const svgTransition = (svg: Element): Record<string, string> | null => {
    let best: Record<string, string> | null = null, most = 0;
    const secs = (v: string) => (/ms$/.test(v) ? parseFloat(v) / 1000 : parseFloat(v) || 0);
    const split = (v: string) => topLevelItems(v);
    const walk = (e: Element) => {
      for (const el of elementChildren(e)) {
        const cs = stateOf(el).cs;
        const dur = split(cs.get("transition-duration")), del = split(cs.get("transition-delay")), prop = split(cs.get("transition-property")), fn = split(cs.get("transition-timing-function"));
        for (let k = 0; k < prop.length; k++) {
          const t = secs(dur[k % dur.length]!) + secs(del[k % del.length]!);
          if (t > most && secs(dur[k % dur.length]!) > 0) {
            most = t;
            best = { "transition-property": prop[k]!, "transition-duration": dur[k % dur.length]!, "transition-timing-function": fn[k % fn.length]!, "transition-delay": del[k % del.length]! };
          }
        }
        walk(el);
      }
    };
    walk(svg);
    return best;
  };
  type ProbeCond = { force: Force; attrs: [Element, string, string | null][]; kinds: Set<string>; owners: string[]; ownerStates: [string, string][] };
  const withGlobals = <T,>(fn: () => T): T => {
    setViewport(opts.viewport);
    setScheme(scheme);
    setRegistered(new Map(Object.entries(author.properties ?? {})));
    setFaceMetrics(faceMetrics);
    try { return fn(); } finally { setFaceMetrics(null); setRegistered(new Map()); }
  };
  /** A condition's truth, as the resolver's: the elements it reaches (its owners, those a state rule starts or stops
   *  reaching, the extra ids a part of a combined key has an entry for; every element for an open state) are built
   *  again with everything under them. built: those of them whose output is not the rest's, or that a rule or a part
   *  key names. all: every element (an open state: the page's scripts could change any). */
  const candElsCache = new Map<Compiled, Element[]>();
  const candElsOf = (s: Compiled): Element[] => {
    let list = candElsCache.get(s);
    if (list) return list;
    const a = analyseTokens(s.tokens, s.text);
    if (a && !a.ua && !a.unsupported && a.relaxedTokens && !tokensHaveAttribute(a.relaxedTokens, "disabled")) {
      const rel = compileTokens(a.relaxedTokens, s.ns);
      if (rel) {
        list = allEls.filter((e) => rel.test(e));
        candElsCache.set(s, list);
        return list;
      }
    }
    list = allEls;
    candElsCache.set(s, list);
    return list;
  };
  let rulesByKind: Map<string, Rule[]> | null = null;
  const selsForKinds = (kinds: Set<string>): Compiled[] => {
    if (!rulesByKind) {
      rulesByKind = new Map();
      for (const r of [...ua.rules, ...author.rules]) {
        for (const k of ruleKinds(r)) {
          let l = rulesByKind.get(k);
          if (!l) { l = []; rulesByKind.set(k, l); }
          l.push(r);
        }
      }
    }
    const seenR = new Set<Rule>(), out: Compiled[] = [];
    for (const k of kinds) {
      for (const r of rulesByKind.get(k) ?? []) {
        if (seenR.add(r)) for (const s of r.sels) out.push(s);
      }
    }
    return out;
  };
  let uaRulesByKind: Map<string, Rule[]> | null = null;
  const uaSelsForKinds = (kinds: Set<string>): Compiled[] => {
    if (!uaRulesByKind) {
      uaRulesByKind = new Map();
      for (const r of ua.rules) {
        for (const k of ruleKinds(r)) {
          let l = uaRulesByKind.get(k);
          if (!l) { l = []; uaRulesByKind.set(k, l); }
          l.push(r);
        }
      }
    }
    const seenR = new Set<Rule>(), out: Compiled[] = [];
    for (const k of kinds) {
      for (const r of uaRulesByKind.get(k) ?? []) {
        if (seenR.add(r)) for (const s of r.sels) out.push(s);
      }
    }
    return out;
  };
  const probe = (c: ProbeCond, extra: Iterable<string> = [], all = false): ProbeOut => {
    setViewport(opts.viewport);
    setScheme(scheme);
    setRegistered(new Map(Object.entries(author.properties ?? {})));
    setFaceMetrics(faceMetrics);
    const hasFieldsetDisabled = c.attrs.some(([e, name]) => name === "disabled" && tagOf(e) === "fieldset");
    if (!stateParts) plan(new Set(Object.keys(declaredOpeners())));
    const watched = new Set<Compiled>();
    let focus = false;
    for (const [id, st] of c.ownerStates) {
      for (const s of stateParts!.get(id + "|" + st) ?? []) watched.add(s);
      if (st === "focus" || st === "focus-visible") focus = true;
      if (st === "target") {
        const el = elOf.get(id);
        for (let a: Element | null = el ?? null; a; a = parentElement(a)) {
          const aid = ids.get(a);
          if (aid) for (const s of stateParts!.get(aid + "|target-within") ?? []) watched.add(s);
        }
      }
    }
    for (const el of c.force.checked.keys()) {
      const eid = ids.get(el);
      if (eid) for (const s of stateParts!.get(eid + "|checked") ?? []) watched.add(s);
    }
    for (const [el, attrName] of c.attrs) {
      const eid = ids.get(el);
      if (eid) for (const s of stateParts!.get(eid + "|" + attrName) ?? []) watched.add(s);
    }
    if (focus) for (const s of fwParts) watched.add(s);
    const sels = all || hasFieldsetDisabled ? selsForKinds(c.kinds) : uaSelsForKinds(c.kinds);
    const toTest = new Set<Compiled>([...sels, ...watched]);
    const purePseudoForce = c.attrs.length === 0 && c.force.checked.size === 0 && c.force.placeholderShown.size === 0;
    const forcedEls = purePseudoForce ? [...c.force.states.keys()] : null;
    const selfOnlyPre = new Map<Compiled, boolean[]>();
    for (const s of toTest) {
      if (purePseudoForce) {
        const a = analyseTokens(s.tokens, s.text);
        if (a && !a.ua && !a.unsupported && a.occ?.length && a.occ.every((o) => o.self && !o.inHas && !o.hasSibling)) {
          selfOnlyPre.set(s, forcedEls!.map((e) => s.test(e)));
          continue;
        }
      }
      if (!baseMatch.has(s)) { const m = new Set<Element>(); for (const e of candElsOf(s)) if (s.test(e)) m.add(e); baseMatch.set(s, m); }
    }
    const undo: (() => void)[] = [];
    for (const [e, name, v] of c.attrs) {
      const was = e.attribs[name];
      undo.push(() => { if (was === undefined) delete e.attribs[name]; else e.attribs[name] = was; });
      if (v === null) delete e.attribs[name];
      else e.attribs[name] = v;
    }
    activeForce = c.force;
    setForce(c.force);
    const keepG = { states, boxMemo, rootState, noneMemo, pseudoMemo, msgs, wsKeys };
    try {
      // changed: what is cascaded again (any rule's reach changes); delta: what an author rule starts or stops reaching
      // (the resolver's parts), kept whatever its computed values
      const changed = new Set<Element>(), delta = new Set<Element>();
      for (const [e] of c.attrs) changed.add(e);
      const hasAttrChange = c.attrs.length > 0;
      for (const s of toTest) {
        const pre = selfOnlyPre.get(s);
        if (pre) {
          for (let i = 0; i < forcedEls!.length; i++) {
            const e = forcedEls![i]!;
            if (s.test(e) !== pre[i]) { changed.add(e); if (watched.has(s)) delta.add(e); }
          }
          continue;
        }
        const pool = hasAttrChange && /\[[^\]]*(disabled|open)/i.test(s.text) ? allEls : candElsOf(s);
        const b = baseMatch.get(s)!;
        for (const e of pool) if (s.test(e) !== b.has(e)) { changed.add(e); if (watched.has(s)) delta.add(e); }
      }
      const keep = new Set<string>();
      for (const id of extra) keep.add(id.replace(/::.*$/, ""));
      for (const e of delta) { const s = nearestStamped(e); if (s) keep.add(ids.get(s)!); }
      for (const [e] of c.attrs) { const s = nearestStamped(e); if (s) { const sid = ids.get(s)!; if (!c.owners.includes(sid)) keep.add(sid); } }
      const affected = new Set<string>([...c.owners, ...keep]);
      const out = new Map<string, any>();
      const built = new Set<string>();
      if (all) for (const id of ids.values()) affected.add(id);
      if (!affected.size) return { out, built, affected };
      const under = new Set<Element>();
      const down = (e: Element) => { if (under.has(e)) return; under.add(e); for (const k of elementChildren(e)) down(k); };
      for (const e of changed) down(e);
      const hasChangedDesc = new Set<Element>();
      for (const e of changed) {
        for (let a = parentElement(e); a; a = parentElement(a)) {
          if (hasChangedDesc.has(a)) break;
          hasChangedDesc.add(a);
        }
      }
      let boxDirty: Set<Element> | null = null;
      if (author.hasContainer) {
        boxDirty = new Set<Element>(under);
        const markDown = (e: Element) => { if (boxDirty!.has(e)) return; boxDirty!.add(e); for (const k of elementChildren(e)) markDown(k); };
        for (const e of changed) {
          const p = parentElement(e);
          if (p) for (const sib of elementChildren(p)) markDown(sib);
        }
      }
      baseStates = keepG.states;
      baseRootState = keepG.rootState;
      baseBoxMemo = keepG.boxMemo;
      probeBoxDirty = boxDirty;
      basePseudoMemo = keepG.pseudoMemo;
      baseNoneMemo = keepG.noneMemo;
      probeAffected = under;
      probeChanged = changed;
      probeHasChangedDesc = hasChangedDesc;
      probeImpact = new Map();
      probeAll = all;
      probing = true;
      states = new Map(); boxMemo = new Map(); noneMemo = new Map(); pseudoMemo = new Map(); msgs = new Messages(); wsKeys = new Set();

      // Pre-evaluate changed elements to know whether display, counters, or custom properties changed.
      let anyCustomsChanged = false;
      let anyDisplayChanged = false;
      let countersDirty = false;
      let displayDirty: Set<Element> | null = null;
      for (const e of changed) {
        const st = stateOf(e);
        const prev = keepG.states.get(e);
        if (!prev) { anyDisplayChanged = true; anyCustomsChanged = true; countersDirty = true; continue; }
        if (mapsDiffer(st.customs, prev.customs)) anyCustomsChanged = true;
        const curDisp = st.cs.get("display"), prevDisp = prev.cs.get("display");
        if (curDisp !== prevDisp) {
          anyDisplayChanged = true;
          if (curDisp.includes("list-item") || prevDisp.includes("list-item")) countersDirty = true;
          if (!displayDirty) displayDirty = new Set<Element>();
          const p = parentElement(e);
          if (p) {
            displayDirty.add(p);
            for (const sib of elementChildren(p)) displayDirty.add(sib);
            for (let a: Element | null = p; a; a = parentElement(a)) {
              const ad = keepG.states.get(a)?.cs.get("display") ?? "";
              if (ad === "inline" || ad === "contents") displayDirty.add(a);
              else break;
            }
          }
        }
        if (!countersDirty) {
          for (const cp of ["counter-reset", "counter-increment", "counter-set"]) {
            if (st.cs.get(cp) !== prev.cs.get(cp)) { countersDirty = true; break; }
          }
        }
      }
      probeCountersDirty = countersDirty;
      probeDisplayDirty = displayDirty;

      const roots = new Set<Element>();
      let needWalk: Set<Element> | null = null;
      if (all) {
        roots.add(root);
      } else {
        needWalk = new Set<Element>();
        const addSubtree = (e: Element) => {
          if (needWalk!.has(e)) return;
          needWalk!.add(e);
          if (tagOf(e) === "svg") return;
          for (const k of elementChildren(e)) if (ids.has(k)) addSubtree(k);
        };
        for (const id of affected) {
          const e = elOf.get(id);
          if (e) { roots.add(e); addSubtree(e); }
        }
        if (anyCustomsChanged) {
          for (const e of changed) {
            const s = nearestStamped(e);
            if (s) { roots.add(s); addSubtree(s); }
          }
        }
        if (anyDisplayChanged) {
          for (const e of changed) {
            const s = nearestStamped(e);
            if (!s) continue;
            const p = nearestStamped(parentElement(s));
            if (p && needWalk.has(p)) roots.add(p);
          }
        }
        for (const e of [...needWalk]) {
          for (let a = parentElement(e); a; a = parentElement(a)) {
            if (needWalk.has(a)) break;
            needWalk.add(a);
          }
        }
      }
      probeNeedWalk = needWalk;
      const top = [...roots].filter((r) => { for (let a = parentElement(r); a; a = parentElement(a)) if (roots.has(a)) return false; return true; });
      const collect = (o: any) => {
        out.set(o.id, o);
        if (o.tag === "svg" && o.svgTr === undefined) { const el = elOf.get(o.id); if (el) o.svgTr = svgTransition(el); }
        for (const p of Object.values(o.pseudo ?? {}) as any[]) out.set(p.id, p);
        for (const k of o.children ?? []) if (k.id) collect(k);
      };
      for (const r of top) collect(node(r));
      // (the resolver's sigs) an element whose computed values, pseudo-elements and svg are the rest's is not built
      const differs = (id: string, o: any) => {
        const el = elOf.get(id), r = restSnap.get(id), baseSt = el ? keepG.states.get(el) : undefined;
        const rc = baseSt?.cs;
        if (!el || !r || !rc) return true;
        const newSt = stateOf(el);
        if (newSt === baseSt && r.svg === (o.svg ?? null) && r.pseudo === pseudoSig(o)) return false;
        const nc = newSt.cs;
        for (const k of new Set([...r.keys, ...Object.keys(o.style ?? {})])) if (rc.get(k) !== nc.get(k)) return true;
        if (JSON.stringify(textOfState(baseSt)) !== JSON.stringify(textOfState(newSt))) return true;
        return r.svg !== (o.svg ?? null) || r.pseudo !== pseudoSig(o);
      };
      for (const id of affected) { const o = out.get(id); if (o && (keep.has(id) || differs(id, o))) built.add(id); }
      // Inherited CSS custom properties (`--*`) set on a changed ancestor
      // cascade to descendants in `under`; include every descendant whose
      // custom property map and computed output changed.
      if (anyCustomsChanged) {
        const customsDiffer = (e: Element) => mapsDiffer(keepG.states.get(e)?.customs, states.get(e)?.customs);
        for (const d of under) {
          const sid = ids.get(d);
          if (!sid || built.has(sid)) continue;
          if (!customsDiffer(d)) continue;
          const o = out.get(sid);
          if (o && differs(sid, o)) { affected.add(sid); built.add(sid); }
        }
      }
      return { out, built, affected };
    } finally {
      states = keepG.states; boxMemo = keepG.boxMemo; rootState = keepG.rootState; noneMemo = keepG.noneMemo; pseudoMemo = keepG.pseudoMemo; msgs = keepG.msgs; wsKeys = keepG.wsKeys;
      baseStates = null; baseRootState = null; baseBoxMemo = null; probeBoxDirty = null; basePseudoMemo = null; baseNoneMemo = null;
      probeAffected = null; probeChanged = null; probeHasChangedDesc = null; probeImpact = null; probeNeedWalk = null;
      probeCountersDirty = false; probeDisplayDirty = null; probeAll = false; probing = false;
      activeForce = null;
      setForce(null);
      for (const u of undo.reverse()) u();
      setFaceMetrics(null);
      setRegistered(new Map());
    }
  };

  // the owners: each element a state rule's host compound matches (states.js plan), and the browser's own state styles
  const focusable = (e: Element) => {
    if (!FOCUSABLE_SELS.some((s) => s.test(e))) return false;
    if (/^(button|input|select|textarea|fieldset|optgroup|option)$/.test(tagOf(e)) && attr(e, "disabled") !== null) return false;
    if (attr(e, "tabindex") === "-1" && !((tagOf(e) === "a" && attr(e, "href") !== null) || /^(button|input|select|textarea)$/.test(tagOf(e)))) return false;
    const cs = stateOf(e).cs;
    return cs.get("display") !== "none" && cs.get("visibility") !== "hidden";
  };
  const CHECKABLE = (e: Element) => tagOf(e) === "input" && /^(checkbox|radio)$/.test(typeOf(e));
  const DISABLEABLE = (e: Element) => /^(button|input|select|textarea|fieldset|optgroup|option)$/.test(tagOf(e));
  const HAS_PLACEHOLDER = (e: Element) => (tagOf(e) === "textarea" || (tagOf(e) === "input" && TEXTUAL_INPUT.has(typeOf(e)))) && (attr(e, "placeholder") ?? "") !== "";
  const CONTROL = (e: Element) => /^(button|input|select|textarea)$/.test(tagOf(e)) && !(tagOf(e) === "input" && typeOf(e) === "hidden");
  const CHECKBOX = (e: Element) => tagOf(e) === "input" && typeOf(e) === "checkbox";
  const INVALID = (e: Element) => {
    if (!CONTROL(e) || tagOf(e) === "button" || attr(e, "disabled") !== null || attr(e, "readonly") !== null || attr(e, "required") === null) return false;
    if (CHECKABLE(e)) return attr(e, "checked") === null;
    if (tagOf(e) === "textarea") return textContent(e) === "";
    if (tagOf(e) === "select") return false;
    return !/^(button|submit|reset|image|range|color|hidden)$/.test(typeOf(e)) && (attr(e, "value") ?? "") === "";
  };
  const POPOVER = (e: Element) => attr(e, "popover") !== null;
  // what the page shows at rest of what opens (no script runs: a dialog is open only by its attribute, never modal; a
  // popover is closed)
  const restOpen = (e: Element) => ({ tag: tagOf(e), open: (tagOf(e) === "details" || tagOf(e) === "dialog") && attr(e, "open") !== null, modal: false, pop: POPOVER(e) ? false : null });
  const byIdAttr = (v: string | null) => (v ? byIdAttrMap.get(v) ?? null : null);
  const formOf = (e: Element): Element | null => { const f = attr(e, "form"); if (f !== null) { const t = byIdAttr(f); return t && tagOf(t) === "form" ? t : null; } for (let a = parentElement(e); a; a = parentElement(a)) if (tagOf(a) === "form") return a; return null; };
  const closest = (e: Element, tag: string) => { for (let a: Element | null = e; a; a = parentElement(a)) if (tagOf(a) === tag) return a; return null; };
  const isSubmit = (e: Element) => (tagOf(e) === "button" && /^(submit|)$/.test((attr(e, "type") ?? "submit").toLowerCase()) ) || (tagOf(e) === "input" && typeOf(e) === "submit");
  const firstSummary = (d: Element) => elementChildren(d).find((k) => tagOf(k) === "summary") ?? null;
  const popoverTarget = (e: Element) => { if (!(tagOf(e) === "button" || (tagOf(e) === "input" && /^(button|submit|reset|image)$/.test(typeOf(e))))) return null; const t = byIdAttr(attr(e, "popovertarget")); return t && POPOVER(t) ? t : null; };
  const popoverAction = (e: Element) => { const a = (attr(e, "popovertargetaction") ?? "toggle").toLowerCase(); return a === "show" || a === "hide" ? a : "toggle"; };
  const commandTarget = (e: Element) => (tagOf(e) === "button" ? byIdAttr(attr(e, "commandfor")) : null);
  const commandWant = (e: Element) => { const c = (attr(e, "command") ?? "").toLowerCase(); return c === "show-modal" ? "show-modal" : c === "close" || c === "request-close" ? "close" : c === "toggle-popover" ? "toggle" : c === "show-popover" ? "show" : c === "hide-popover" ? "hide" : null; };
  const disabledEl = (e: Element) => /^(button|input|select|textarea|fieldset|optgroup|option)$/.test(tagOf(e)) && attr(e, "disabled") !== null;
  /** (v2.5, the lead's scope for the reader: msg_e09cd8ac51ae) openers that static HTML declares: a details' first summary,
   *  popovertarget, commandfor, a submit button of a form method=dialog inside a dialog. */
  const declaredOpeners = (): Record<string, string[]> => {
    const out: Record<string, string[]> = {};
    const push = (key: string, id: string) => { const l = (out[key] ??= []); if (!l.includes(id)) l.push(id); };
    const keyFor = (t: Element | null, want: string): string | null => {
      const id = t ? ids.get(t) : undefined;
      if (!t || !id) return null;
      const a = restOpen(t);
      if (a.tag === "dialog") {
        if (want === "show-modal") return a.open ? null : id + ":modal";
        if (want === "close") return a.open ? id + (a.modal ? ":not(:modal)" : ":not(:open)") : null;
        return null;
      }
      if (a.pop === null) return null;
      if (a.pop) return want === "toggle" || want === "hide" ? id + ":not(:popover-open)" : null;
      return want === "toggle" || want === "show" ? id + ":popover-open" : null;
    };
    for (const e of allEls) {
      const id = ids.get(e);
      if (!id) continue;
      const d = parentElement(e);
      if (tagOf(e) === "summary" && d && tagOf(d) === "details" && firstSummary(d) === e && ids.has(d)) push(ids.get(d)! + (attr(d, "open") !== null ? ":not(:open)" : ":open"), id);
      if (disabledEl(e)) continue;
      const pt = popoverTarget(e);
      if (pt) { const k = keyFor(pt, popoverAction(e)); if (k) push(k, id); }
      const ct = commandTarget(e), cw = commandWant(e);
      if (ct && cw) { const k = keyFor(ct, cw); if (k) push(k, id); }
      const f = isSubmit(e) ? formOf(e) : null;
      if (f && (attr(f, "method") ?? "").toLowerCase() === "dialog") { const k = keyFor(closest(f, "dialog"), "close"); if (k) push(k, id); }
    }
    return out;
  };
  /** The declared closers of one open state key: what returns its element to rest from that state. */
  const declaredClosers = (key: string): string[] => {
    const xid = key.split(":")[0]!, X = elOf.get(xid);
    if (!X) return [];
    const kind = key.slice(xid.length + 1).replace(/^not\(:(.*)\)$/, "$1"), neg = key.includes(":not(");
    const rest = restOpen(X);
    const now = { open: rest.open, modal: rest.modal, pop: rest.pop };
    if (kind === "open" || kind === "modal") now.open = !neg;
    if (kind === "modal") now.modal = !neg;
    if (kind === "popover-open") now.pop = !neg;
    const want = (w: string) => {
      if (tagOf(X) === "dialog") {
        if (w === "close") return now.open && !rest.open;
        if (w === "show-modal") return !now.open && rest.open;
        return false;
      }
      if (rest.pop === null) return false;
      if (w === "toggle") return now.pop !== rest.pop;
      if (w === "hide") return !!now.pop && !rest.pop;
      if (w === "show") return !now.pop && !!rest.pop;
      return false;
    };
    const out: string[] = [];
    for (const e of allEls) {
      const id = ids.get(e);
      if (!id) continue;
      if (tagOf(X) === "details" && tagOf(e) === "summary" && parentElement(e) === X && firstSummary(X) === e) { out.push(id); continue; }
      if (disabledEl(e)) continue;
      if (popoverTarget(e) === X && want(popoverAction(e))) { out.push(id); continue; }
      const cw = commandWant(e);
      if (commandTarget(e) === X && cw && want(cw === "show-modal" ? "show-modal" : cw)) { out.push(id); continue; }
      const f = isSubmit(e) ? formOf(e) : null;
      if (f && (attr(f, "method") ?? "").toLowerCase() === "dialog" && closest(f, "dialog") === X && want("close")) out.push(id);
    }
    return out;
  };
  const componentStates = (index: Map<string, any>): ComponentStates => {
    const out: ComponentStates = { states: [], openers: {}, closers: {} };
    const byId = new Map<number, ComponentState>();
    const keyOf = (e: Element) => ids.get(e) + (attr(e, "checked") !== null ? ":not(:checked)" : ":checked");
    for (const e of allEls) {
      const raw = attr(e, "data-h2f-state");
      if (!raw || !ids.has(e)) continue;
      let data;
      try { data = JSON.parse(raw); } catch { /* invalid metadata below */ }
      if (!Number.isInteger(data?.state) || typeof data.name !== "string" || typeof data.owner !== "string") {
        msgs.add(where(e), ids.get(e) + ": invalid data-h2f-state");
        continue;
      }
      const { state: id, name, owner, initial, value } = data;
      let state = byId.get(id);
      if (!state) {
        state = { name, owner, initial, values: [] };
        byId.set(id, state);
        out.states.push(state);
      }
      state.values.push({ value, key: keyOf(e) });
    }
    for (const e of allEls) {
      const raw = attr(e, "data-h2f-set"), id = ids.get(e);
      if (!raw || !id || !index.has(id) || isEffectivelyDisabled(e)) continue;
      let actions;
      try { actions = JSON.parse(raw); } catch { /* invalid metadata below */ }
      if (!Array.isArray(actions) || !actions.every((a) => typeof a?.control === "string" && ["toggle", "check", "uncheck"].includes(a.op))) {
        msgs.add(where(e), id + ": invalid data-h2f-set");
        continue;
      }
      // Keep the ordered program on the actor. The page's per-key indexes
      // alone cannot distinguish two toggles or order writes to a radio group.
      index.get(id).attrs["data-h2f-set"] = raw;
      const opens = new Set<string>(), closes = new Set<string>();
      for (const { control, op } of actions) {
        const target = byIdAttr(control);
        if (!target || !ids.has(target)) continue;
        // The key of a control checked at rest is on while it is not.
        const [on, off] = attr(target, "checked") !== null ? ["uncheck", "check"] : ["check", "uncheck"];
        if (op !== off) opens.add(keyOf(target));
        if (op !== on) closes.add(keyOf(target));
      }
      for (const key of opens) (out.openers[key] ??= []).push(id);
      for (const key of closes) (out.closers[key] ??= []).push(id);
    }
    return out;
  };
  const isTargetHost = (e: Element) => {
    const elId = attr(e, "id");
    return !!elId && (fragmentTargets.size === 0 || fragmentTargets.has(elId));
  };
  // (the resolver's partsOf) each owner's state rules: "id|state" -> the author selectors whose state there is that
  // owner's; fwParts: those with a :focus-within (a forced :focus can start them reaching)
  let stateParts: Map<string, Set<Compiled>> | null = null;
  let fwParts = new Set<Compiled>();
  const plan = (declared: Set<string>): StatePlan => {
    // Bound both selector exploration and the number of extra cascade probes.
    // Only join checked occurrences in one selector, on actual preceding siblings.
    const chains = new Map<string, string[]>();
    const order = new Map(allEls.map((e, i) => [e, i]));
    const maxOwners = 4, maxProbes = 128;
    let budget = 4096;
    const checkedSiblings = (selector: string, groups: Element[][]) => {
      const prefix: Element[] = [];
      const visit = (i: number): boolean => {
        if (i === groups.length) {
          // Conditions encode changes from the initial state. Probe each
          // subset of two or more toggles (at most eleven for four inputs).
          // A selector can already have some of its clauses satisfied.
          for (let mask = 3; mask < (1 << prefix.length); mask++) {
            if ((mask & (mask - 1)) === 0) continue;
            const chain = prefix.filter((_, i) => mask & (1 << i)).map((e) => ids.get(e)!);
            if (chains.size >= maxProbes && !chains.has(chain.join(" "))) return false;
            chains.set(chain.join(" "), chain);
          }
          return true;
        }
        const previous = prefix.at(-1);
        for (const el of groups[i]!) {
          if (--budget < 0) return false;
          if (previous && (parentElement(previous) !== parentElement(el) || order.get(previous)! >= order.get(el)!)) continue;
          prefix.push(el);
          if (!visit(i + 1)) return false;
          prefix.pop();
        }
        return true;
      };
      if (groups.length > maxOwners || !visit(0)) msgs.add(selector, "Checked sibling conjunction probe limit reached");
    };
    const owners = new Map<Element, Set<string>>();
    const ownerPairs = new Map<Element, Set<string>>();
    stateParts = new Map();
    fwParts = new Set();
    const focusableSet = new Set<Element>();
    const hasFocusableDesc = new Set<Element>();
    const targetHostSet = new Set<Element>();
    const hasTargetDesc = new Set<Element>();
    for (const e of allEls) {
      if (focusable(e)) {
        focusableSet.add(e);
        for (let a = parentElement(e); a; a = parentElement(a)) hasFocusableDesc.add(a);
      }
      if (isTargetHost(e)) {
        targetHostSet.add(e);
        for (let a = parentElement(e); a; a = parentElement(a)) hasTargetDesc.add(a);
      }
    }
    const add = (e: Element, st: string, part: Compiled | null = null) => {
      const id = ids.get(e);
      if (!id) return;
      if (st === "indeterminate") return;
      if (["modal", "open", "popover-open"].includes(st) && tagOf(e) !== "details" && !declared.has(id + ":" + st) && !declared.has(id + ":not(:" + st + ")")) return;
      if (!owners.has(e)) owners.set(e, new Set());
      owners.get(e)!.add(st);
      if (part) { const k = id + "|" + st; if (!stateParts!.has(k)) stateParts!.set(k, new Set()); stateParts!.get(k)!.add(part); }
    };
    const openKind = (e: Element, st: string): string | null => {
      if (st === "open") return tagOf(e) === "details" ? "open" : tagOf(e) === "dialog" ? "modal" : null;
      if (st === "modal") return tagOf(e) === "dialog" ? (attr(e, "open") !== null ? "open" : "modal") : null;
      if (st === "popover-open") return POPOVER(e) ? "popover-open" : null;
      return st;
    };
    for (const r of author.rules) for (const s of r.sels) {
      if (!tokensHaveState(s.tokens)) continue;
      const a = analyseTokens(s.tokens, s.text);
      if (!a || a.ua || a.unsupported) continue;
      if (a.occ!.some((o) => o.state.toLowerCase() === "focus-within")) fwParts.add(s);
      const rel = a.relaxedTokens ? compileTokens(a.relaxedTokens, s.ns) : null;
      const subj = rel ? allEls.filter((e) => rel.test(e)) : [];
      const perElInSel = new Map<Element, Set<string>>();
      const checkedGroups: Element[][] = [];
      for (const o of a.occ!) {
        const st = o.state.toLowerCase() === "enabled" ? "disabled" : o.state.toLowerCase();
        let hosts: Element[];
        if (o.hostGeneric) {
          const set = new Set<Element>();
          const addDesc = (x: Element) => { set.add(x); for (const k of elementChildren(x)) addDesc(k); };
          const addPrevSibs = (x: Element) => {
            const p = parentElement(x);
            if (!p) return;
            for (const sib of elementChildren(p)) {
              if (sib === x) break;
              set.add(sib);
            }
          };
          for (const e of subj) {
            if (o.inHas) {
              // Inside `:has(...)`, the state host is a descendant (or following sibling) of the subject or its ancestors.
              for (let a: Element | null = e; a && a !== docEl; a = parentElement(a)) {
                addDesc(a);
                const p = parentElement(a);
                if (p) {
                  let after = false;
                  for (const sib of elementChildren(p)) {
                    if (after) addDesc(sib);
                    if (sib === a) after = true;
                  }
                }
              }
            } else if (o.hasSibling) {
              // Preceding sibling combinators (`+`, `~`) on the subject or an ancestor.
              for (let a: Element | null = e; a && a !== docEl; a = parentElement(a)) {
                set.add(a);
                addPrevSibs(a);
              }
            } else {
              for (let p: Element | null = e; p && p !== docEl; p = parentElement(p)) set.add(p);
            }
          }
          hosts = [...set];
        } else { const hc = compileTokens(o.hostTokens, s.ns); hosts = hc ? allEls.filter((e) => hc.test(e)) : []; }
        if (st === "checked" && !o.inHas && (o.hasSibling || o.self)) {
          checkedGroups.push(hosts.filter((h) => ids.has(h) && CHECKABLE(h)));
        }
        for (const h of hosts) {
          if (!ids.has(h)) continue;
          if ((st === "focus" || st === "focus-visible") && !focusableSet.has(h)) continue;
          if (st === "focus-within" && !(focusableSet.has(h) || hasFocusableDesc.has(h))) continue;
          if (st === "checked" && !CHECKABLE(h)) continue;
          if (st === "disabled" && !DISABLEABLE(h)) continue;
          if (st === "placeholder-shown" && !HAS_PLACEHOLDER(h)) continue;
          if (st === "indeterminate" && !CHECKBOX(h)) continue;
          if (st === "user-invalid" && !INVALID(h)) continue;
          if (st === "target" && !targetHostSet.has(h)) continue;
          if (st === "target-within" && !(targetHostSet.has(h) || hasTargetDesc.has(h))) continue;
          const k = openKind(h, st);
          if (k) {
            add(h, k, s);
            let elSts = perElInSel.get(h);
            if (!elSts) { elSts = new Set(); perElInSel.set(h, elSts); }
            elSts.add(k);
          }
        }
      }
      if (subj.length && checkedGroups.length >= 2) checkedSiblings(s.text, checkedGroups);
      for (const [h, elSts] of perElInSel) {
        if (elSts.size < 2) continue;
        const ordered = ORDER.filter((st) => elSts.has(st));
        if (ordered.length < 2) continue;
        let ps = ownerPairs.get(h);
        if (!ps) { ps = new Set(); ownerPairs.set(h, ps); }
        for (let i = 0; i < ordered.length; i++) {
          for (let j = i + 1; j < ordered.length; j++) {
            ps.add(ordered[i]! + "|" + ordered[j]!);
          }
        }
      }
    }
    for (const e of allEls) {
      if (!ids.has(e)) continue;
      if (focusableSet.has(e)) add(e, "focus-visible");
      if (tagOf(e) === "a" && attr(e, "href") !== null) add(e, "active");
      if (CONTROL(e)) add(e, "disabled");
      if (tagOf(e) === "details") add(e, "open");
      if (tagOf(e) === "dialog") add(e, attr(e, "open") !== null ? "open" : "modal");
      if (POPOVER(e)) add(e, "popover-open");
    }
    const planned = [...owners].map(([e, set]) => {
      const ps = ownerPairs.get(e);
      const pairs = ps ? [...ps].map((p) => p.split("|") as [string, string]) : undefined;
      return {
        id: ids.get(e)!,
        states: ORDER.filter((s) => set.has(s)),
        ...(pairs?.length ? { pairs } : {}),
        base: {
          checked: CHECKABLE(e) ? CHECKED_SEL.test(e) : null,
          disabled: DISABLEABLE(e) ? DISABLED_SEL.test(e) : null,
          placeholderShown: HAS_PLACEHOLDER(e) ? PLACEHOLDER_SEL.test(e) : null,
          open: tagOf(e) === "details" || tagOf(e) === "dialog" ? attr(e, "open") !== null : null,
          modal: tagOf(e) === "dialog" ? false : null,
          popoverOpen: POPOVER(e) ? false : null,
          indeterminate: CHECKBOX(e) ? false : null,
        },
      };
    });
    return { owners: planned, checkedChains: [...chains.values()] };
  };
  const contains = (a: Element, d: Element) => { for (let p: Element | null = d; p; p = parentElement(p)) if (p === a) return true; return false; };
  /** A condition's force: owners and their state tokens (e7:not(:checked) ...), as the resolver applies them. */
  const condOf = (owners: { id: string; states: string[] }[]): ProbeCond => {
    const force: Force = { states: new Map(), checked: new Map(), placeholderShown: new Map() };
    const attrs: [Element, string, string | null][] = [];
    const kinds = new Set<string>();
    const on = (e: Element, s: string) => { if (!force.states.has(e)) force.states.set(e, new Set()); force.states.get(e)!.add(s); };
    for (const o of owners) {
      const e = elOf.get(o.id);
      if (!e) continue;
      for (const tok of o.states) {
        const neg = tok.startsWith("not(");
        const s = tok.replace(/^not\(:(.*)\)$/, "$1");
        kinds.add(s);
        // (Chrome's CSS.forcePseudoState) a forced state is the owner's alone: a forced focus leaves its ancestors
        // without :focus-within (general-raw contrail search: the field's label changes under its own :focus-within only)
        if (["hover", "active", "focus", "focus-visible", "focus-within", "target", "target-within", "user-invalid"].includes(s)) {
          on(e, s);
          // (Chrome) a forced :focus is :focus-within on the owner and its ancestors too; a forced :focus-visible is not
          // (states-raw focus-visible: .group:focus-within under the field's :focus; general-raw contrail search: the
          // label unchanged under the field's :focus-visible)
          if (s === "focus") { kinds.add("focus-within"); for (let a: Element | null = e; a; a = parentElement(a)) on(a, "focus-within"); }
          if (s === "target") { kinds.add("target-within"); for (let a: Element | null = e; a; a = parentElement(a)) on(a, "target-within"); }
        } else if (s === "checked") {
          force.checked.set(e, !neg);
          // checking a radio unchecks the others of its group
          const name = attr(e, "name");
          if (!neg && typeOf(e) === "radio" && name) {
            const f = formOf(e);
            for (const x of allEls) if (x !== e && tagOf(x) === "input" && typeOf(x) === "radio" && attr(x, "name") === name && formOf(x) === f) force.checked.set(x, false);
          }
        } else if (s === "disabled") attrs.push([e, "disabled", attr(e, "disabled") !== null ? null : ""]); // its own attribute toggled, as el.disabled = !el.disabled
        else if (s === "placeholder-shown") force.placeholderShown.set(e, !neg);
        else if (s === "open") {
          attrs.push([e, "open", neg ? null : ""]);
          // an exclusive group: opening one details closes the others of its name
          const name = attr(e, "name");
          if (!neg && tagOf(e) === "details" && name) for (const x of allEls) if (x !== e && tagOf(x) === "details" && attr(x, "name") === name && attr(x, "open") !== null) attrs.push([x, "open", null]);
        } else if (s === "modal" || s === "popover-open") {
          if (!neg) {
            on(e, s);
            if (s === "modal") on(e, "-internal-dialog-in-top-layer");
            if (s === "popover-open") on(e, "-internal-popover-in-top-layer");
          }
          if (s === "modal") attrs.push([e, "open", neg ? null : ""]);
        }
      }
    }
    return { force, attrs, kinds, owners: owners.map((o) => o.id), ownerStates: owners.flatMap((o) => o.states.map((s) => [o.id, s.replace(/^not\(:(.*)\)$/, "$1")] as [string, string])) };
  };

  setFaceMetrics(null);
  setRegistered(new Map());
  // each node at rest (before readPage adds ranges and states), what a probe's nodes are compared with
  const restSnap = new Map<string, { keys: string[]; svg: string | null; pseudo: string }>();
  for (const [id, o] of indexTree(page.root)) {
    if (id.includes("::")) continue;
    restSnap.set(id, { keys: Object.keys(o.style ?? {}), svg: o.svg ?? null, pseudo: pseudoSig(o) });
    const el = elOf.get(id);
    if (el) {
      let pseudoSnap: BaseSnap["pseudo"] | undefined;
      if (o.pseudo) {
        pseudoSnap = {};
        for (const [w, p] of Object.entries(o.pseudo) as [string, any][]) {
          pseudoSnap[w] = { id: p.id, tag: p.tag, style: p.style, ...styleMetadata(p), ...(p.text !== undefined ? { text: p.text } : {}), ...(p.textAll !== undefined ? { textAll: p.textAll } : {}) };
        }
      }
      const childEls: Element[] = [];
      for (const c of o.children ?? []) {
        if (c.id) { const ce = elOf.get(c.id); if (ce) childEls.push(ce); }
      }
      baseSnapByEl.set(el, {
        id: o.id, tag: o.tag, attrs: o.attrs, style: o.style, ...styleMetadata(o), vars: o.vars, parts: o.parts, control: o.control,
        ...(o.text !== undefined ? { text: o.text } : {}),
        ...(o.svg !== undefined ? { svg: o.svg } : {}),
        ...(pseudoSnap ? { pseudo: pseudoSnap } : {}),
        childEls,
      });
    }
  }
  const everything = (): ProbeOut => withGlobals(() => {
    const out = indexTree(page.root);
    for (const o of out.values()) if (o.tag === "svg") { const el = elOf.get(o.id); if (el) o.svgTr = svgTransition(el); }
    const every = new Set([...out.keys()].filter((id) => !id.includes("::")));
    return { out, built: every, affected: every };
  });
  const cProbe = computeContainerProbe();
  const containerThresholds = collectContainerThresholds();
  let hasWidthFluidFontSize = false;
  for (const [el, st] of states) {
    if ((ids.has(el) || el === docEl) && st.cs.hasWidthFluidFontSize()) {
      hasWidthFluidFontSize = true;
      break;
    }
  }
  return { page, messages: msgs, media: [...sources, ...seen], mediaRules, wsKeys, probe, plan: (d: Set<string>) => withGlobals(() => plan(d)), condOf, declaredOpeners, declaredClosers, componentStates, everything, faces: fonts.map((f) => ({ f, order: fontOrder.get(f) ?? null })), hasContainer: !!author.hasContainer, containerThresholds, containerSig: cProbe.sig, containerResiduals: cProbe.residuals, hasWidthFluidFontSize };
}

/** Discover integer viewport widths where any `@container` query flips truth value across [1, 2400],
 *  back-projecting container threshold residuals (`actual - threshold`) across adjacent seeds so
 *  narrow windows like a `50vw` container with `@container (201px <= width <= 202px)` (`402..404px`)
 *  are never skipped when left and right endpoint signatures match. */
function containerWidthBounds(site: Site, opts: ReadOpts, media: string[], cache: PageCache, thresholds: number[] = [], deferHeightQueries = false): number[] {
  const probeCache = new Map<number, { sig: string; residuals: Map<string, number> }>();
  const probeAt = (w: number) => {
    const hit = probeCache.get(w);
    if (hit !== undefined) return hit;
    const r = readOnce(site, { ...opts, viewport: { width: w, height: opts.viewport.height } }, { allText: false, containerSigOnly: true, deferHeightQueries }, cache);
    const val = { sig: r.containerSig, residuals: r.containerResiduals };
    probeCache.set(w, val);
    return val;
  };
  const sigAt = (w: number): string => probeAt(w).sig;
  const extraSeeds: number[] = [];
  for (const w of opts.widths ?? []) {
    if (w >= 1 && w <= 2400) extraSeeds.push(Math.round(w));
  }
  for (const t of thresholds) {
    for (const d of [-1, 0, 1]) {
      const w = t + d;
      if (w >= 1 && w <= 2400) extraSeeds.push(w);
    }
  }
  const seedSet = new Set<number>([
    1, 320, 390, 480, 560, 640, 768, 900, 1024, 1200, 1280, 1440, 1680, 1920, 2400,
    Math.max(1, Math.round(opts.viewport.width)),
    ...extraSeeds,
    ...widthRanges(media, opts.viewport.width, opts.widths ?? [], [], opts.viewport.height, deferHeightQueries).map((r) => r.min).filter((w) => w >= 1 && w <= 2400),
  ]);

  // Back-project `@container` threshold crossings from signed residuals across adjacent seeds (up to 3 secant passes
  // to converge cleanly even across `min-width`/`max-width`/`flex-wrap` layout kinks).
  for (let pass = 0; pass < 3; pass++) {
    const sorted = [...seedSet].sort((a, b) => a - b);
    const discovered: number[] = [];
    const addNear = (wPred: number, lo: number, hi: number) => {
      for (const c of [Math.floor(wPred) - 1, Math.floor(wPred), Math.ceil(wPred), Math.ceil(wPred) + 1]) {
        if (c > lo && c < hi && c >= 1 && c <= 4000 && !seedSet.has(c)) discovered.push(c);
      }
    };
    for (let i = 0; i + 1 < sorted.length; i++) {
      const a = sorted[i]!, b = sorted[i + 1]!;
      if (b - a <= 1) continue;
      const pa = probeAt(a), pb = probeAt(b);
      for (const [k, ga] of pa.residuals) {
        const gb = pb.residuals.get(k);
        if (gb === undefined) continue;
        const denom = gb - ga;
        if (Math.abs(denom) <= 1e-9) continue;
        if ((ga <= 0 && gb >= 0) || (ga >= 0 && gb <= 0)) {
          const wPred = a + (-ga / denom) * (b - a);
          if (wPred > a && wPred < b) addNear(wPred, a, b);
        } else if (i + 2 === sorted.length && Math.abs(gb) < Math.abs(ga)) {
          // Extrapolate rightmost segment up to 4000px for narrow containers (e.g. `25vw` with a `700px` threshold).
          const wPred = a + (-ga / denom) * (b - a);
          if (wPred > b && wPred <= 4000) addNear(wPred, b, 4001);
        }
      }
    }
    if (!discovered.length) break;
    for (const c of discovered) seedSet.add(c);
  }

  const fracMediaCuts = exactWidthBounds(media, opts.viewport.height, deferHeightQueries).filter((c) => Math.abs(c - Math.round(c)) >= 1e-6);
  const seeds = [...seedSet].sort((a, b) => a - b);
  const bounds = new Set<number>();
  const findTransitions = (start: number, end: number, sStart: string, sEnd: string) => {
    if (sStart === sEnd || end - start < 1) return;
    let lo = start, hi = end;
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1;
      if (sigAt(mid) === sStart) lo = mid;
      else hi = mid;
    }
    const sCut = sigAt(hi);
    // If a fractional @media cut `c` inside `(hi - 1, hi)` already accounts for the transition
    // (i.e. `sigAt(c) === sigAt(hi)`), do not emit a redundant integer bound `hi`.
    const coveredByFracMedia = fracMediaCuts.some((c) => c > hi - 1 + 1e-6 && c < hi - 1e-6 && sigAt(c) === sCut);
    if (!coveredByFracMedia) bounds.add(hi);
    if (sCut !== sEnd && hi < end) {
      findTransitions(hi, end, sCut, sEnd);
    }
  };
  for (let i = 0; i + 1 < seeds.length; i++) {
    const a = seeds[i]!, b = seeds[i + 1]!;
    findTransitions(a, b, sigAt(a), sigAt(b));
  }
  return [...bounds].sort((a, b) => a - b);
}

/** page.json for one HTML page: the base width, then (M2) each media range the page's width queries make, read again at
 *  its width; each element keeps what differs there (the resolver's range pass, FORMAT ranges). Then (step 3, step 4)
 *  the states and the dark scheme, at the base width and in each range (pageStates). */
function buildPageCache(htmlPath: string, boardId?: string, siteRoot?: string, jsxOpts?: { tailwind?: boolean; componentName?: string }): PageCache {
  let html: string;
  let components: PageCache["components"];
  let jsxWarnings: { at: string; what: string }[] | undefined;
  if (isJsxPath(htmlPath)) {
    const lowered = lowerJsxFile(htmlPath, {
      siteRoot: siteRoot ?? dirname(htmlPath),
      tailwind: jsxOpts?.tailwind,
      componentName: jsxOpts?.componentName,
    });
    html = lowered.html;
    const nameCounts = new Map<string, number>();
    for (const c of lowered.components) nameCounts.set(c.name, (nameCounts.get(c.name) ?? 0) + 1);
    components = Object.fromEntries(lowered.components.map(({ name, propNames, callbackProps, source, exported: _e, isDefault: _d, ...types }) => {
      const key = (nameCounts.get(name) ?? 0) > 1 && source ? `${source}#${name}` : name;
      return [key, { props: propNames, callbacks: callbackProps, source, ...types }];
    }));
    if (lowered.warnings.length) {
      jsxWarnings = lowered.warnings.map((what) => ({ at: htmlPath, what }));
    }
  } else {
    html = readFileSync(htmlPath, "utf8");
  }
  const cache = buildPageCacheFromHtml(html, !isJsxPath(htmlPath) && isXhtmlPath(htmlPath), boardId);
  if (components) cache.components = components;
  if (jsxWarnings) cache.jsxWarnings = jsxWarnings;
  return cache;
}

export function readPage(htmlPath: string, opts: ReadOpts): { page: any; messages: Messages } {
  const extraDirs = (opts.extraCss ?? []).map((p) => dirname(resolve(p)));
  const resolvedSiteRoot = opts.siteRoot ?? dirname(htmlPath);
  const site = new Site(resolvedSiteRoot, htmlPath, opts.fontsDir ?? null, opts.picsDir ?? null, opts.standIns ?? null, extraDirs);
  const cache = buildPageCache(htmlPath, opts.boardId, resolvedSiteRoot, { tailwind: opts.tailwind, componentName: opts.componentName });
  return readPageWithCache(site, cache, opts);
}

/** Reads an in-memory HTML document directly through `h2f/reader` without writing a temp file. */
export function readHtml(html: string, opts: ReadOpts): { page: any; messages: Messages } {
  const extraDirs = (opts.extraCss ?? []).map((p) => dirname(resolve(p)));
  const resolvedSiteRoot = opts.siteRoot ?? "/__h2f__";
  const virtualPath = resolve(resolvedSiteRoot, "__inline__.html");
  const site = new Site(resolvedSiteRoot, virtualPath, opts.fontsDir ?? null, opts.picsDir ?? null, opts.standIns ?? null, extraDirs);
  const cache = buildPageCacheFromHtml(html, false, opts.boardId);
  return readPageWithCache(site, cache, opts);
}

function rangeBoundsFields(r: WidthRange) {
  return {
    min: r.min,
    max: r.max,
    ...(r.minExact !== undefined ? { minExact: r.minExact } : {}),
    ...(r.maxExact !== undefined ? { maxExact: r.maxExact } : {}),
    ...(r.minExclusive ? { minExclusive: true } : {}),
    ...(r.maxExclusive ? { maxExclusive: true } : {}),
  };
}

function sameRangeBounds(a: any, b: WidthRange): boolean {
  return (
    a.min === b.min &&
    a.max === b.max &&
    a.minExact === b.minExact &&
    a.maxExact === b.maxExact &&
    !!a.minExclusive === !!b.minExclusive &&
    !!a.maxExclusive === !!b.maxExclusive
  );
}

function formatRangeContext(r: WidthRange): string {
  const lo = r.minExact ?? r.min;
  const hi = r.maxExact !== undefined ? r.maxExact : r.max;
  return `width=${r.at}px (${lo}..${hi === null ? "∞" : hi})`;
}

function mergePageFonts(base: Once, extraReads: Once[]): void {
  if (!extraReads.length) return;
  const key = (f: any) => [f.family, f.weight, f.style, f.stretch ?? "", typeof f.file === "string" ? f.file : JSON.stringify(f.file)].join("|");
  const all = new Map<string, { f: any; order: number | null; seq: number }>();
  let seq = 0;
  for (const o of [base, ...extraReads]) {
    for (const e of o.faces) {
      if (!all.has(key(e.f))) all.set(key(e.f), { ...e, seq: seq++ });
    }
  }
  const faces = [...all.values()];
  base.page.fonts = [
    ...faces.filter((e) => e.order !== null).sort((a, b) => a.order! - b.order! || a.seq - b.seq),
    ...faces.filter((e) => e.order === null).sort((a, b) => a.seq - b.seq),
  ].map((e) => e.f);
}

function readPageWithCache(site: Site, cache: PageCache, opts: ReadOpts): { page: any; messages: Messages } {
  site.setBaseHref(cache.baseHref);
  const deferHeight = opts.states !== false;
  const base0 = readOnce(site, opts, { deferHeightQueries: deferHeight }, cache);
  const optWidths = opts.widths ?? [390, 768, 1440];
  const extraContainerBounds = opts.ranges !== false && base0.hasContainer ? containerWidthBounds(site, opts, base0.media, cache, base0.containerThresholds, deferHeight) : [];
  let list = opts.ranges === false ? [] : widthRanges(base0.media, opts.viewport.width, optWidths, extraContainerBounds, opts.viewport.height, deferHeight);
  const readByAt = new Map<number, Once>();
  const getReadAt = (w: number): Once => {
    const hit = readByAt.get(w);
    if (hit) return hit;
    const got = readOnce(site, { ...opts, viewport: { width: w, height: opts.viewport.height } }, { allText: true, deferHeightQueries: deferHeight }, cache);
    readByAt.set(w, got);
    return got;
  };
  let others = list.filter((r) => !r.base);
  let reads = others.map((r) => ({ r, got: getReadAt(r.at) }));
  // When a range contains a viewport-width-dependent `font-size` (`vw`/`clamp(...)`) and multiple requested widths
  // fall inside that band, split at those widths so computed `text` (font-size, letter-spacing, line-height) matches
  // direct reads at every sampled width rather than freezing at the first breakpoint edge.
  if (opts.ranges !== false && list.length > 0) {
    const sampleWidths = [...new Set([opts.viewport.width, ...optWidths])].sort((a, b) => a - b);
    const fluidSplitBounds: number[] = [];
    for (const r of list) {
      const sampleRead = r.base ? base0 : readByAt.get(r.at);
      if (!sampleRead?.hasWidthFluidFontSize) continue;
      const insideWs = sampleWidths.filter((w) => inWidthRange(w, r));
      if (insideWs.length >= 2) {
        for (let i = 1; i < insideWs.length; i++) fluidSplitBounds.push(insideWs[i]!);
      }
    }
    if (fluidSplitBounds.length > 0) {
      list = widthRanges(base0.media, opts.viewport.width, optWidths, [...extraContainerBounds, ...fluidSplitBounds], opts.viewport.height, deferHeight);
      others = list.filter((r) => !r.base);
      reads = others.map((r) => ({ r, got: getReadAt(r.at) }));
    }
  }
  // a whitespace run another range keeps (between children that are blocks here and inline there) is in the base tree
  const extra = new Set<string>();
  for (const { got } of reads) for (const k of got.wsKeys) if (!base0.wsKeys.has(k)) extra.add(k);
  const base = extra.size ? readOnce(site, opts, { keepWs: new Set([...base0.wsKeys, ...extra]), deferHeightQueries: deferHeight }, cache) : base0;
  setViewport(opts.viewport);
  const index = indexTree(base.page.root);
  if (reads.length) {
    for (const { r, got } of reads) {
      const at = indexTree(got.page.root);
      for (const [id, node] of index) {
        const other = at.get(id);
        if (!other) {
          // a pseudo-element this range does not generate (display: none, content none) while its owner is there: as
          // the states pass writes one a condition removes, content none (the resolver's range pass)
          const m = /^(.*)::(before|after|marker|backdrop)$/.exec(id);
          if (m && at.has(m[1]!)) {
            const hideProp = m[2] === "backdrop" ? "display" : "content";
            if (node.style?.[hideProp] !== "none") node.ranges.push({ ...rangeBoundsFields(r), style: { [hideProp]: "none" } });
          }
          continue;
        }
        const entry: any = { ...rangeBoundsFields(r), style: diffStyle(node.style ?? {}, other.style ?? {}) };
        const t = node.text ? diffText(node.text, other.textAll) : (other.text ?? null);
        if (t) entry.text = t;
        const fields = fieldDelta(node, other);
        Object.assign(entry, fields);
        if (entry.attrs?.src && other.natural) entry.natural = other.natural;
        if (Object.keys(entry.style).length || entry.text || changes(fields)) node.ranges.push(entry);
      }
      // a ::before/::after only this range brings: listed with base content none, the range entry sets the rest
      for (const [pid, other] of at) {
        if (index.has(pid) || !/::(before|after)$/.test(pid)) continue;
        const [oid, which] = pid.split("::") as [string, string];
        const owner = index.get(oid);
        if (!owner) continue;
        const p: any = { id: pid, tag: "::" + which, name: null, attrs: {}, style: { content: "none" }, children: [], states: {}, ranges: [] };
        owner.pseudo = { ...(owner.pseudo ?? {}), [which]: p };
        index.set(pid, p);
        const entry: any = { ...rangeBoundsFields(r), style: diffStyle(p.style, other.style ?? {}) };
        if (other.text) entry.text = other.text;
        p.ranges.push(entry);
      }
    }
  }
  const darkResult = opts.states !== false || opts.scheme !== "light"
    ? pageStates(site, opts, base, index, reads, cache)
    : { dark: null as Once | null, darkAt: new Map<number, Once>(), mediaReads: [] as { label: string; got: Once }[] };
  // fonts: union faces loaded across all light, dark & media-predicate width reads, @font-face faces in declaration order then system faces
  const allExtraReads: Once[] = [
    ...reads.map((x) => x.got),
    ...(darkResult.dark ? [darkResult.dark] : []),
    ...darkResult.darkAt.values(),
    ...darkResult.mediaReads.map((x) => x.got),
  ];
  mergePageFonts(base, allExtraReads);
  setScheme("light");
  setViewport(opts.viewport);
  // Union JSX lowering warnings and non-base per-width/dark diagnostics (deduplicated with predicate/width context).
  for (const w of cache.jsxWarnings ?? []) base.messages.add(w.at, w.what);
  const baseMsgKeys = new Set(base.messages.list.map((m) => m.at + "|" + m.what));
  const extraMsgs = new Map<string, { at: string; what: string; contexts: string[] }>();
  const collectMsgs = (msgs: Messages, ctxLabel: string) => {
    for (const m of msgs.list) {
      const k = m.at + "|" + m.what;
      if (baseMsgKeys.has(k)) continue;
      let entry = extraMsgs.get(k);
      if (!entry) {
        entry = { at: m.at, what: m.what, contexts: [] };
        extraMsgs.set(k, entry);
      }
      if (!entry.contexts.includes(ctxLabel)) entry.contexts.push(ctxLabel);
    }
  };
  for (const { r, got } of reads) collectMsgs(got.messages, formatRangeContext(r));
  if (darkResult.dark) collectMsgs(darkResult.dark.messages, "scheme:dark");
  for (const { r } of reads) {
    const dr = darkResult.darkAt.get(r.at);
    if (dr) collectMsgs(dr.messages, `scheme:dark ${formatRangeContext(r)}`);
  }
  for (const { label, got } of darkResult.mediaReads) collectMsgs(got.messages, label);
  for (const entry of extraMsgs.values()) {
    base.messages.add(entry.at, `${entry.what} [${entry.contexts.join(", ")}]`);
  }
  if (Object.keys(site.pics.map).length) {
    const refs = JSON.stringify([base.page.root, base.page.keyframes, base.page.tokens, base.page.darkTokens]).matchAll(/picture:([\w-]+)/g);
    const pictures: typeof site.pics.map = {};
    for (const [, id] of refs) {
      if (id && Object.hasOwn(site.pics.map, id)) pictures[id] = site.pics.map[id]!;
    }
    if (Object.keys(pictures).length) base.page.pictures = pictures;
  }
  return { page: base.page, messages: base.messages };
}

// ------------------------------------------------------------------------------------------- (step 4) states
type OwnerSpec = { id: string; states: string[] };
type Cond = { key: string; owners: OwnerSpec[]; dark: boolean };
// Width, state and intersection patches use the same field semantics.
// Attribute and token removals are null. Parts are patched by name and a
// changed control stores its complete snapshot (including null values).
type Fields = {
  logicalStyle?: Record<string, string>; uaProperties?: string[];
  attrs?: Record<string, string>; vars?: Record<string, string>;
  parts?: Record<string, any>; control?: Record<string, any>; svg?: string;
};
const styleMetadata = (source: Fields) => ({
  ...(source.logicalStyle ? { logicalStyle: source.logicalStyle } : {}),
  ...(source.uaProperties ? { uaProperties: source.uaProperties } : {}),
});
type Eff = { style?: Record<string, string>; text?: Record<string, string>; svg?: { svg: string; transition: Record<string, string> | null }; fields?: Fields };
// A change in provenance alone should not introduce a breakpoint or a state.
const changes = (entry: object) => Object.keys(entry).some((k) => k !== "logicalStyle" && k !== "uaProperties");
function fieldDelta(base: Fields, next: Fields) {
  const out: Record<string, any> = {};
  for (const key of ["attrs", "vars", "parts", "logicalStyle"] as const) {
    const a = base[key] ?? {}, b = next[key] ?? {};
    const d: Record<string, unknown> = {};
    for (const k of Object.keys(b)) {
      if (a[k] !== b[k] && (key !== "parts" || JSON.stringify(a[k]) !== JSON.stringify(b[k]))) d[k] = b[k];
    }
    for (const k of Object.keys(a)) if (!(k in b)) d[k] = null;
    if (Object.keys(d).length) out[key] = d;
  }
  if (base.uaProperties !== next.uaProperties && JSON.stringify(base.uaProperties) !== JSON.stringify(next.uaProperties)) {
    out.uaProperties = next.uaProperties ?? [];
  }
  if (JSON.stringify(base.control) !== JSON.stringify(next.control)) out.control = next.control ?? {};
  if (next.svg !== undefined && next.svg !== base.svg) out.svg = next.svg;
  return out;
}

function overlayFields(dst: Fields, patch: any) {
  for (const key of ["attrs", "vars", "parts", "logicalStyle"] as const) {
    if (!patch[key]) continue;
    const values = { ...dst[key] };
    for (const [k, v] of Object.entries(patch[key])) {
      if (v === null) delete values[k];
      else values[k] = v;
    }
    dst[key] = values;
  }
  if (patch.uaProperties !== undefined) dst.uaProperties = patch.uaProperties;
  if (patch.svg !== undefined) dst.svg = patch.svg;
  if (patch.control !== undefined) dst.control = patch.control;
}
const ownerKey = (o: OwnerSpec) => `${o.id}:${o.states.join(":")}`;
const condKey = (owners: OwnerSpec[], dark: boolean) => [dark ? "scheme:dark" : null, ...owners.map(ownerKey)].filter(Boolean).join(" ");
const OPEN_KINDS = /^(not\(:)?(open|modal|popover-open)\)?$/;
const opens = (c: Cond) => c.owners.some((o) => o.states.some((s) => OPEN_KINDS.test(s)));
const sameMap = (a: Record<string, string> | undefined, b: Record<string, string> | undefined) => {
  const ka = Object.keys(a ?? {}), kb = Object.keys(b ?? {});
  return ka.length === kb.length && ka.every((k) => a![k] === b![k]);
};
const overlay = (cur: Record<string, string>, d: Record<string, string> | undefined) => { for (const [k, v] of Object.entries(d ?? {})) { if (v === "unset") delete cur[k]; else cur[k] = v; } };
const idOrder = (a: string, b: string) => {
  const na = (s: string) => s.split("::")[0]!.slice(1).split(" ")[0];
  return Number(na(a)) - Number(na(b)) || a.localeCompare(b);
};

/** (step 3, step 4) The states (FORMAT v2, v2.5) as the resolver's resolveStates writes them, each from the page read with
 *  the condition forced (Once.probe): 1. each owner's states alone; 2. press (hover:active) and keyboard focus
 *  (focus:focus-visible) where layering differs; 3. nested owners (a pointer hovers or presses the owner and its
 *  ancestors) where layering differs; 4. the dark scheme (on a page with a prefers-color-scheme: dark rule or a
 *  color-scheme listing dark), and each condition under it where layering differs; 5. in each other width range, every
 *  condition again, as differences from the composition there. Openers and closers: only those static HTML declares
 *  (lead msg_e09cd8ac51ae). */
function pageStates(site: Site, opts: ReadOpts, base: Once, index: Map<string, any>, reads: { r: WidthRange; got: Once }[], cache: PageCache): { dark: Once | null; darkAt: Map<number, Once>; mediaReads: { label: string; got: Once }[] } {
  const doStates = opts.states !== false, doDark = opts.scheme !== "light";
  const deferHeight = doStates;
  const mediaReads: { label: string; got: Once }[] = [];
  const conds = new Map<string, Cond>();
  const keyIds = new Map<string, Set<string>>();
  const idx = new Map<Once, Map<string, any>>();
  const idxOf = (o: Once) => { let m = idx.get(o); if (!m) { m = indexTree(o.page.root); idx.set(o, m); } return m; };
  const parentOf = new Map<string, string>();
  const walkP = (n: any) => { for (const k of n.children ?? []) if (k.id) { parentOf.set(k.id, n.id); walkP(k); } };
  walkP(base.page.root);
  /** stamped ancestors, outermost first */
  const ancestors = (id: string) => { const out: string[] = []; for (let p = parentOf.get(id); p; p = parentOf.get(p)) out.unshift(p); return out; };
  const put = (cond: Cond, id: string, e: any) => {
    const n = index.get(id);
    (n.states ??= {})[cond.key] = e;
    conds.set(cond.key, cond);
    if (!keyIds.has(cond.key)) keyIds.set(cond.key, new Set());
    keyIds.get(cond.key)!.add(id);
  };
  const conditionalPseudo = (ownerId: string, which: string) => {
    const node = index.get(ownerId);
    const baseStyle = which === "backdrop" ? { display: "none" } : { content: "none" };
    const p: any = { id: `${ownerId}::${which}`, tag: `::${which}`, name: null, attrs: {}, style: baseStyle, children: [], states: {}, ranges: [] };
    node.pseudo = { ...(node.pseudo ?? {}), [which]: p };
    index.set(p.id, p);
    return p;
  };
  // svgs and their stamped ancestors; the ids under an element that carry text (inherited text changes land on them)
  const svgUp = new Map<string, string[]>();
  for (const n of index.values()) if (n?.tag === "svg" && !String(n.id).includes("::")) svgUp.set(n.id, ancestors(n.id));
  const textBelow = (id: string, into: Set<string>) => {
    const n = index.get(id);
    if (!n) return;
    if (n.text) into.add(id);
    for (const p of Object.values(n.pseudo ?? {}) as any[]) if (p.text) into.add(p.id);
    for (const k of n.children ?? []) if (k.id) textBelow(k.id, into);
  };
  /** what a condition gives each element (the resolver's effectiveOf over its truth): the built elements' style (text
   *  where the base has text) and pseudo-elements; the text of everything with text under the elements it reaches; the
   *  markup of the svgs under them; (an open state) the attributes that changed */
  const effectiveOf = (p: ProbeOut, opening: boolean) => {
    const eff = new Map<string, Eff>();
    for (const id of p.built) {
      const o = p.out.get(id), bn = index.get(id);
      if (!o || !bn) continue;
      eff.set(id, { fields: o, style: o.style, text: bn.text ? (o.textAll ?? o.text) : undefined });
      for (const which of ["before", "after", "placeholder", "backdrop", "marker"]) {
        const cp = o.pseudo?.[which] ?? null;
        const pid = `${id}::${which}`;
        let bp = index.get(pid);
        if (cp && !bp && which !== "placeholder") bp = conditionalPseudo(id, which);
        if (!bp) continue;
        if (!cp) eff.set(pid, { style: which === "backdrop" ? { ...bp.style, display: "none" } : { ...bp.style, content: "none" }, text: bp.text });
        else eff.set(pid, { style: cp.style, text: bp.text ? (cp.textAll ?? cp.text) : cp.text });
      }
    }
    const below = new Set<string>();
    for (const id of p.affected) textBelow(id, below);
    for (const tid of below) {
      const o = p.out.get(tid), bn = index.get(tid);
      if (!o || !bn?.text) continue;
      const txt = o.textAll ?? o.text;
      if (!txt) continue;
      const e = eff.get(tid);
      if (e) e.text = txt;
      else eff.set(tid, { text: txt });
    }
    for (const [sid, up] of svgUp) {
      if (!(p.affected.has(sid) || up.some((a) => p.affected.has(a)))) continue;
      const o = p.out.get(sid);
      if (!o || typeof o.svg !== "string") continue;
      const s = { svg: o.svg, transition: o.svgTr ?? null };
      const e = eff.get(sid);
      if (e) e.svg = s;
      else eff.set(sid, { svg: s, fields: o });
    }
    if (opening) for (const [id, o] of p.out) {
      if (id.includes("::")) continue;
      const bn = index.get(id);
      if (!bn) continue;
      const e = eff.get(id);
      if (!e) {
        if (changes(fieldDelta(bn, o))) eff.set(id, { fields: o });
      } else if (!e.fields && changes(fieldDelta(bn, o))) {
        e.fields = o;
      }
    }
    return eff;
  };
  const entryOf = (id: string, e: Eff) => {
    const node = index.get(id);
    const out: any = e.fields ? fieldDelta(node, e.fields) : {};
    if (e.style) { const d = diffStyle(node.style ?? {}, e.style); if (Object.keys(d).length) out.style = d; }
    if (e.text) { const d = node.text ? diffStateText(node.text, e.text) : e.text; if (d && Object.keys(d).length) out.text = d; }
    // (v2.2) an svg drawn otherwise: its whole markup, and the longest transition its inside carries as the svg's
    // transition-* (unless the entry gives the svg one of its own)
    if (e.svg && typeof node.svg === "string" && e.svg.svg !== node.svg) {
      out.svg = e.svg.svg;
      for (const [k, v] of Object.entries(e.svg.transition ?? {})) if (node.style?.[k] !== v && out.style?.[k] === undefined) (out.style ??= {})[k] = v;
    }
    return changes(out) ? out : null;
  };
  // the emitter's layering for one element under a condition (FORMAT v2 composition), leaving out the condition's own key
  const layered = (id: string, cond: Cond) => {
    const node = index.get(id);
    const st = node.states ?? {};
    const fields: Fields = { logicalStyle: node.logicalStyle, uaProperties: node.uaProperties, attrs: node.attrs, control: node.control, parts: node.parts, vars: node.vars, svg: node.svg };
    const style: Record<string, string> = { ...(node.style ?? {}) };
    const text: Record<string, string> | undefined = node.text ? { ...node.text } : undefined;
    const add = (k: string) => { const e = k === cond.key ? null : st[k]; if (!e) return; overlayFields(fields, e); overlay(style, e.style); if (text) overlay(text, e.text); };
    const stWithoutSelf = cond.key in st ? Object.fromEntries(Object.entries(st).filter(([k]) => k !== cond.key)) : st;
    for (const k of layerKeys(stWithoutSelf, cond.key)) add(k);
    return { style, text, fields };
  };
  let dark: Once | null = null;
  const combine = (cond: Cond, partKeys: string[]) => {
    const once = cond.dark ? dark! : base;
    const extra = new Set<string>();
    for (const k of partKeys) if (!(cond.dark && k === "scheme:dark")) for (const id of keyIds.get(k) ?? []) extra.add(id);
    const eff = effectiveOf(once.probe(once.condOf(cond.owners), extra, opens(cond)), opens(cond));
    let n = 0;
    for (const [id, e] of eff) {
      const l = layered(id, cond);
      const styleSame = !e.style || sameMap(l.style, e.style);
      const textSame = !e.text || !l.text || sameMap(l.text, e.text);
      if (styleSame && textSame && (!e.fields || !changes(fieldDelta(l.fields, e.fields)))) continue;
      const entry = entryOf(id, { ...e, style: e.style ?? l.style, text: e.text ?? l.text });
      // Returning to the base value can override a single-owner delta.
      // FORMAT gives a present, empty entry precedence over that layering.
      if (entry || (cond.owners.length > 1 && cond.owners.every((o) =>
        o.states.every((s) => s === "checked" || s === "not(:checked)")))) {
        put(cond, id, entry ?? {});
        n++;
      }
    }
    return n;
  };

  const declared = doStates ? base.declaredOpeners() : {};
  const declaredSet = new Set(Object.keys(declared));
  const plan = doStates ? base.plan(declaredSet) : { owners: [], checkedChains: [] };
  const tokenOf = (o: PlannedOwner, s: string) => {
    if (s === "checked" && o.base.checked) return "not(:checked)";
    if (s === "disabled" && o.base.disabled) return "not(:disabled)";
    if (s === "placeholder-shown" && o.base.placeholderShown) return "not(:placeholder-shown)";
    if (s === "open" && o.base.open) return "not(:open)";
    if (s === "modal" && o.base.modal) return "not(:modal)";
    if (s === "popover-open" && o.base.popoverOpen) return "not(:popover-open)";
    if (s === "indeterminate" && o.base.indeterminate) return "not(:indeterminate)";
    return s;
  };
  const ownerSpecsFromPlan = ({ owners: planList, checkedChains }: StatePlan) => {
    const singles: OwnerSpec[][] = [];
    const pairs: OwnerSpec[][] = [];
    const nested: OwnerSpec[][] = [];
    const ownsMap = new Map(planList.map((o) => [o.id, new Set(o.states)]));
    for (const o of planList) {
      for (const s of o.states) singles.push([{ id: o.id, states: [tokenOf(o, s)] }]);
    }
    for (const o of planList) {
      const pairList: [string, string][] = [["hover", "active"], ["focus", "focus-visible"], ...(o.pairs ?? [])];
      const seenPair = new Set<string>();
      for (const pair of pairList) {
        if (!pair.every((s) => ownsMap.get(o.id)!.has(s))) continue;
        const toks = pair.map((s) => tokenOf(o, s));
        const os = [{ id: o.id, states: toks }];
        const k = condKey(os, false);
        if (seenPair.has(k)) continue;
        seenPair.add(k);
        pairs.push(os);
      }
      for (const press of [false, true]) {
        const wantSt = press ? ["hover", "active"] : ["hover"];
        if (!ownsMap.get(o.id)!.has(press ? "active" : "hover")) continue;
        const chain = [...ancestors(o.id), o.id]
          .map((id) => ({ id, states: wantSt.filter((s) => ownsMap.get(id)?.has(s)) }))
          .filter((x) => x.states.length);
        if (chain.length >= 2) nested.push(chain);
      }
    }
    const byId = new Map(planList.map((o) => [o.id, o]));
    for (const ids of checkedChains) {
      nested.push(ids.map((id) => ({ id, states: [tokenOf(byId.get(id)!, "checked")] })));
    }
    return { singles, pairs, nested };
  };
  // Use one probe plan for the base, dark scheme and every width band.
  const specs = ownerSpecsFromPlan(plan);
  for (const os of specs.singles) {
    const cond: Cond = { key: condKey(os, false), owners: os, dark: false };
    const eff = effectiveOf(base.probe(base.condOf(os), [], opens(cond)), opens(cond));
    for (const [id, e] of eff) { const entry = entryOf(id, e); if (entry) put(cond, id, entry); }
  }
  for (const chain of [...specs.pairs, ...specs.nested]) {
    const cond: Cond = { key: condKey(chain, false), owners: chain, dark: false };
    if (conds.has(cond.key)) continue;
    combine(cond, chain.flatMap((x) => [ownerKey(x), ...x.states.map((s) => `${x.id}:${s}`)]));
  }
  // 4. the dark scheme: on a page with any scheme-conditional @media rule (including `prefers-color-scheme: dark`
  // or `not (prefers-color-scheme: light)`), or an element whose color-scheme lists dark (at any width read),
  // read again preferring dark; then discover and combine BOTH light and dark-only state owners under dark.
  const darkPartKeys = (os: OwnerSpec[]) => {
    const out = ["scheme:dark", condKey(os, false)];
    for (const o of os) {
      const ok = ownerKey(o);
      out.push(ok, `scheme:dark ${ok}`);
      for (const s of o.states) out.push(`${o.id}:${s}`, `scheme:dark ${o.id}:${s}`);
    }
    return out;
  };
  const darkAt = new Map<number, Once>();
  if (doDark) {
    const ruled = [base, ...reads.map((x) => x.got)].some(
      (o) => o.mediaRules.some(hasColorSchemeQuery) || o.media.some(hasColorSchemeQuery),
    );
    const listsDark = (o: Once) => { for (const n of idxOf(o).values()) if (/\bdark\b/i.test(n.style?.["color-scheme"] ?? "")) return true; return false; };
    if (ruled || [base, ...reads.map((x) => x.got)].some(listsDark)) {
      // an svg's text (its currentColor) is compared in a state entry, not in a plain range entry (svgText)
      dark = readOnce(site, { ...opts, scheme: "dark" }, { allText: true, svgText: true, keepWs: base.wsKeys, deferHeightQueries: deferHeight }, cache);
      const darkTokens: Record<string, string> = {};
      for (const [k, v] of Object.entries(dark.page.tokens ?? {})) {
        if ((base.page.tokens ?? {})[k] !== v) darkTokens[k] = v as string;
      }
      if (Object.keys(darkTokens).length) base.page.darkTokens = darkTokens;
      const darkCond: Cond = { key: "scheme:dark", owners: [], dark: true };
      const eff = effectiveOf(dark.everything(), false);
      for (const [id, e] of eff) { const entry = entryOf(id, e); if (entry) put(darkCond, id, entry); }
      if (doStates) {
        const darkDeclared = dark.declaredOpeners();
        for (const [k, v] of Object.entries(darkDeclared)) if (!(k in declared)) declared[k] = v;
        const darkDeclaredSet = new Set([...declaredSet, ...Object.keys(darkDeclared)]);
        const darkPlan = dark.plan(darkDeclaredSet);
        const darkSpecs = ownerSpecsFromPlan(darkPlan);
        const lightConds = [...conds.values()].filter((c) => !c.dark);
        const lightSingles = lightConds.filter((c) => c.owners.length === 1 && c.owners[0]!.states.length === 1).map((c) => c.owners);
        const lightPairs = lightConds.filter((c) => c.owners.length === 1 && c.owners[0]!.states.length > 1).map((c) => c.owners);
        const lightNested = lightConds.filter((c) => c.owners.length > 1).map((c) => c.owners);
        const tried = new Set<string>();
        for (const phase of [
          [...lightSingles, ...darkSpecs.singles],
          [...lightPairs, ...darkSpecs.pairs],
          [...lightNested, ...darkSpecs.nested],
        ]) {
          for (const os of phase) {
            const key = condKey(os, true);
            if (tried.has(key)) continue;
            tried.add(key);
            combine({ key, owners: os, dark: true }, darkPartKeys(os));
          }
        }
      }
      for (const { r } of reads) darkAt.set(r.at, readOnce(site, { ...opts, scheme: "dark", viewport: { width: r.at, height: opts.viewport.height } }, { allText: true, svgText: true, deferHeightQueries: deferHeight }, cache));
    }
  }
  // 4b. live runtime height / orientation / aspect-ratio `@media` predicates (`media:...`):
  //     evaluate each distinct predicate (with all predicates it implies active) at base width (light & dark)
  //     and attach diffs as pure stateless `media:...` entries on affected nodes; also emit compound keys
  //     when two non-implying overlapping predicates differ from sequential cascade layering.
  const allMediaSources = [
    base,
    ...reads.map((x) => x.got),
    ...(dark ? [dark] : []),
    ...darkAt.values(),
  ];
  const hasHeightMedia = deferHeight && allMediaSources.some(
    (o) => o.mediaRules.some(hasViewportHeightOrOrientationQuery) || o.media.some(hasViewportHeightOrOrientationQuery),
  );
  const allSeenQueries: string[] = [];
  if (hasHeightMedia) {
    const qSet = new Set<string>();
    for (const o of allMediaSources) {
      for (const q of [...o.mediaRules, ...o.media]) {
        if (hasViewportHeightOrOrientationQuery(q) && !qSet.has(q)) {
          qSet.add(q);
          allSeenQueries.push(q);
        }
      }
    }
  }
  type MediaPredItem = { key: string; pred: MediaPred };
  const sortMediaPreds = (items: MediaPredItem[]): MediaPredItem[] => {
    if (items.length <= 1) return items;
    const allP = items.map((x) => x.pred);
    const n = items.length;
    const inDeg = new Array<number>(n).fill(0);
    const adj: number[][] = Array.from({ length: n }, () => []);
    for (let i = 0; i < n; i++) {
      for (let j = 0; j < n; j++) {
        if (i === j) continue;
        // If `items[i]` implies `items[j]` (strictly more specific), `items[j]` must precede `items[i]`.
        if (mediaPredImplies(items[i]!.pred, items[j]!.pred, allP) && !mediaPredImplies(items[j]!.pred, items[i]!.pred, allP)) {
          adj[j]!.push(i);
          inDeg[i]!++;
        }
      }
    }
    const out: MediaPredItem[] = [];
    const used = new Array<boolean>(n).fill(false);
    while (out.length < n) {
      let pick = -1;
      for (let i = 0; i < n; i++) {
        if (!used[i] && inDeg[i] === 0) { pick = i; break; }
      }
      if (pick < 0) {
        for (let i = 0; i < n; i++) if (!used[i]) { pick = i; break; }
      }
      used[pick] = true;
      out.push(items[pick]!);
      for (const next of adj[pick]!) inDeg[next]!--;
    }
    return out;
  };
  const impliedKeySet = (target: MediaPred, pool: MediaPredItem[]): Set<string> => {
    const allP = pool.map((x) => x.pred);
    const out = new Set<string>(["media:" + serializeMediaPred(target)]);
    for (const q of pool) {
      if (mediaPredImplies(target, q.pred, allP)) out.add(q.key);
    }
    return out;
  };
  const layerMediaOn = (id: string, keysToApply: string[], baseIsDark: boolean) => {
    const node = index.get(id);
    const st = node.states ?? {};
    const fields: Fields = { logicalStyle: node.logicalStyle, uaProperties: node.uaProperties, attrs: node.attrs, control: node.control, parts: node.parts, vars: node.vars, svg: node.svg };
    const style: Record<string, string> = { ...(node.style ?? {}) };
    const text: Record<string, string> | undefined = node.text ? { ...node.text } : undefined;
    const add = (e: any) => { if (!e) return; overlayFields(fields, e); overlay(style, e.style); if (text) overlay(text, e.text); };
    if (baseIsDark) add(st["scheme:dark"]);
    for (const k of keysToApply) add(st[k]);
    return { style, text, fields };
  };
  const baseLightMedia: MediaPredItem[] = hasHeightMedia
    ? sortMediaPreds(extractMediaPredicates(allSeenQueries, { width: opts.viewport.width, height: opts.viewport.height, scheme: "light" }, 16))
    : [];
  const emittedBaseMedia: MediaPredItem[] = [];
  const mediaAffectedByKey = new Map<string, Set<string>>();
  if (hasHeightMedia) {
    for (const mp of baseLightMedia) {
      const activeSet = impliedKeySet(mp.pred, baseLightMedia);
      const gotM = readOnce(site, opts, { allText: true, svgText: true, keepWs: base.wsKeys, deferHeightQueries: true, mediaPredicates: activeSet }, cache);
      mediaReads.push({ label: mp.key, got: gotM });
      const eff = effectiveOf(gotM.everything(), false);
      const cond: Cond = { key: mp.key, owners: [], dark: false };
      const changedIds = new Set<string>();
      for (const [id, e] of eff) {
        const entry = entryOf(id, e);
        if (entry) { put(cond, id, entry); changedIds.add(id); }
      }
      if (changedIds.size) {
        emittedBaseMedia.push(mp);
        mediaAffectedByKey.set(mp.key, changedIds);
      }
    }
    // Check non-implying overlapping pairs that touch at least one common element: emit a compound key
    // only where Chrome's cascade under `A & B` differs from layering `A` then `B`.
    const baseMediaCount = emittedBaseMedia.length;
    const allBaseP = emittedBaseMedia.map((x) => x.pred);
    for (let i = 0; i < baseMediaCount; i++) {
      for (let j = i + 1; j < baseMediaCount; j++) {
        const a = emittedBaseMedia[i]!, b = emittedBaseMedia[j]!;
        if (mediaPredImplies(a.pred, b.pred, allBaseP) || mediaPredImplies(b.pred, a.pred, allBaseP)) continue;
        const setA = mediaAffectedByKey.get(a.key), setB = mediaAffectedByKey.get(b.key);
        if (!setA || !setB) continue;
        let shares = false;
        for (const id of setA) if (setB.has(id)) { shares = true; break; }
        if (!shares) continue;
        const comb = combineMediaPreds(a.pred, b.pred);
        if (typeof comb === "boolean") continue;
        // Space-separated compound key (`media:A media:B`) so `Node._parts` and `layerKeys`
        // automatically inherit unchanged elements from both `media:A` and `media:B`.
        const combKey = `${a.key} ${b.key}`;
        if (conds.has(combKey)) continue;
        const activeSet = impliedKeySet(comb, baseLightMedia);
        const gotC = readOnce(site, opts, { allText: true, svgText: true, keepWs: base.wsKeys, deferHeightQueries: true, mediaPredicates: activeSet }, cache);
        mediaReads.push({ label: combKey, got: gotC });
        const eff = effectiveOf(gotC.everything(), false);
        const impliedOrder = emittedBaseMedia.filter((m) => mediaPredImplies(comb, m.pred, [...allBaseP, comb])).map((m) => m.key);
        const cond: Cond = { key: combKey, owners: [], dark: false };
        const combChanged = new Set<string>();
        for (const [id, e] of eff) {
          const l = layerMediaOn(id, impliedOrder, false);
          const styleSame = !e.style || sameMap(l.style, e.style);
          const textSame = !e.text || !l.text || sameMap(l.text, e.text);
          if (styleSame && textSame && (!e.fields || !changes(fieldDelta(l.fields, e.fields)))) continue;
          const entry = entryOf(id, { ...e, style: e.style ?? l.style, text: e.text ?? l.text });
          if (entry) { put(cond, id, entry); combChanged.add(id); }
        }
        if (combChanged.size > 0) {
          emittedBaseMedia.push({ key: combKey, pred: comb });
          mediaAffectedByKey.set(combKey, combChanged);
        }
      }
    }
    if (dark) {
      const darkMediaRaw = extractMediaPredicates(allSeenQueries, { width: opts.viewport.width, height: opts.viewport.height, scheme: "dark" }, 16);
      const darkMediaMap = new Map<string, MediaPredItem>();
      for (const m of [...emittedBaseMedia, ...darkMediaRaw]) if (!darkMediaMap.has(m.key)) darkMediaMap.set(m.key, m);
      const darkMediaList = sortMediaPreds([...darkMediaMap.values()]);
      const allDarkP = darkMediaList.map((x) => x.pred);
      for (const mp of darkMediaList) {
        const activeSet = impliedKeySet(mp.pred, darkMediaList);
        const gotDM = readOnce(site, { ...opts, scheme: "dark" }, { allText: true, svgText: true, keepWs: base.wsKeys, deferHeightQueries: true, mediaPredicates: activeSet }, cache);
        const fullKey = `scheme:dark ${mp.key}`;
        mediaReads.push({ label: fullKey, got: gotDM });
        const eff = effectiveOf(gotDM.everything(), false);
        const impliedOrder = emittedBaseMedia.filter((m) => mediaPredImplies(mp.pred, m.pred, [...allDarkP, mp.pred])).map((m) => m.key);
        const cond: Cond = { key: fullKey, owners: [], dark: true };
        for (const [id, e] of eff) {
          const l = layerMediaOn(id, impliedOrder, true);
          const styleSame = !e.style || sameMap(l.style, e.style);
          const textSame = !e.text || !l.text || sameMap(l.text, e.text);
          if (styleSame && textSame && (!e.fields || !changes(fieldDelta(l.fields, e.fields)))) continue;
          const entry = entryOf(id, { ...e, style: e.style ?? l.style, text: e.text ?? l.text });
          if (entry) put(cond, id, entry);
        }
      }
    }
  }
  // 5. range × state: in each other width range, every condition written at the base (and each owner × state only that
  // range has, in both light and dark schemes) again at the range's width; an element keeps, as the range entry's states,
  // what differs from the composition there
  const darkOnly: Cond = { key: "scheme:dark", owners: [], dark: true };
  const baseConds = [...conds.values()];
  for (const { r, got } of reads) {
    const darkR = darkAt.get(r.at) ?? null;
    const byKey = new Map<string, Cond>();
    for (const c of baseConds) byKey.set(c.key, c);
    const want = (os: OwnerSpec[], isDark = false) => {
      const key = condKey(os, isDark);
      if (!byKey.has(key)) byKey.set(key, { key, owners: os, dark: isDark });
    };
    if (doStates) {
      const planR = got.plan(new Set(Object.keys(got.declaredOpeners())));
      const specsR = ownerSpecsFromPlan(planR);
      for (const os of [...specsR.singles, ...specsR.pairs, ...specsR.nested]) want(os, false);
      if (darkR) {
        const darkPlanR = darkR.plan(new Set(Object.keys(darkR.declaredOpeners())));
        const darkSpecsR = ownerSpecsFromPlan(darkPlanR);
        for (const os of [...darkSpecsR.singles, ...darkSpecsR.pairs, ...darkSpecsR.nested]) want(os, true);
      }
    }
    if (darkR) byKey.set("scheme:dark", byKey.get("scheme:dark") ?? darkOnly);
    const kind = (c: Cond) => {
      if (!c.owners.length) return c.key.startsWith("scheme:dark media:") ? 3.6 : c.key.startsWith("media:") ? 3.5 : 3;
      if (!c.dark) return c.owners.length > 1 ? 2 : c.owners[0]!.states.length > 1 ? 1 : 0;
      return c.owners.length > 1 ? 6 : c.owners[0]!.states.length > 1 ? 5 : 4;
    };
    const list = [...byKey.values()].sort((a, b) => kind(a) - kind(b));
    const partKeysOf = (cond: Cond) => {
      const out = [cond.key];
      if (cond.dark && !cond.owners.length) out.push("scheme:dark");
      if (cond.owners.length) {
        if (cond.dark) out.push(condKey(cond.owners, false));
        if (cond.owners.length > 1) {
          out.push(condKey(cond.owners, false));
          if (cond.dark) out.push(condKey(cond.owners, true));
        }
        for (const o of cond.owners) {
          const ok = ownerKey(o);
          out.push(ok, ...o.states.map((s) => `${o.id}:${s}`));
          if (cond.dark) out.push(`scheme:dark ${ok}`, ...o.states.map((s) => `scheme:dark ${o.id}:${s}`));
        }
      }
      return out;
    };
    const runCond = (cond: Cond) => {
      if (!cond.owners.length && (cond.key.startsWith("media:") || cond.key.startsWith("scheme:dark media:"))) return;
      const once = cond.dark ? darkR : got;
      if (!once) return;
      let eff: Map<string, Eff>;
      if (cond.dark && !cond.owners.length) eff = effectiveOf(once.everything(), false);
      else {
        const extra = new Set<string>();
        for (const k of partKeysOf(cond)) for (const id of keyIds.get(k) ?? []) extra.add(id);
        eff = effectiveOf(once.probe(once.condOf(cond.owners), extra, opens(cond)), opens(cond));
      }
      for (const [id, e] of eff) {
        const node = index.get(id);
        if (!node) continue;
        const comp = composeAt(node, r.at, cond.key);
        const ds = e.style ? diffStyle(comp.style, e.style) : {};
        // (v2.2) the svg's inside transition is not compared with the svg's own computed transition-* (msg_853d838bc89b)
        for (const [k, v] of Object.entries(e.svg?.transition ?? {})) {
          if (ds[k] !== "unset") continue;
          if (comp.style[k] === v) delete ds[k];
          else ds[k] = v;
        }
        const dt = e.text ? (comp.text ? diffStateText0(comp.text, e.text) : e.text) : null;
        const entry = e.fields ? fieldDelta(comp.fields, e.fields) : {};
        if (!Object.keys(ds).length && !dt && !changes(entry)) continue;
        let re = (node.ranges ?? []).find((x: any) => sameRangeBounds(x, r));
        if (!re) {
          re = { ...rangeBoundsFields(r), style: {} };
          node.ranges = [...(node.ranges ?? []), re].sort((a: any, b: any) => (a.minExact ?? a.min) - (b.minExact ?? b.min));
        }
        if (Object.keys(ds).length) entry.style = ds;
        if (dt) entry.text = dt;
        re.states = { ...(re.states ?? {}), [cond.key]: entry };
        if (!conds.has(cond.key)) conds.set(cond.key, cond);
        if (!keyIds.has(cond.key)) keyIds.set(cond.key, new Set());
        keyIds.get(cond.key)!.add(id);
      }
    };
    for (const cond of list) runCond(cond);
    // 5b. range × media predicates: evaluate height/orientation/aspect-ratio predicates in this width band.
    if (hasHeightMedia) {
      const bandMediaRaw = extractMediaPredicates(allSeenQueries, { width: r.at, height: opts.viewport.height, scheme: "light" }, 16);
      const bandMap = new Map<string, MediaPredItem>();
      for (const m of [...emittedBaseMedia, ...bandMediaRaw]) if (!bandMap.has(m.key)) bandMap.set(m.key, m);
      const bandMedia = sortMediaPreds([...bandMap.values()]);
      const writeRangeMedia = (fullKey: string, isDark: boolean, gotRM: Once) => {
        const eff = effectiveOf(gotRM.everything(), false);
        const cond: Cond = { key: fullKey, owners: [], dark: isDark };
        for (const [id, e] of eff) {
          const node = index.get(id);
          if (!node) continue;
          const comp = composeAt(node, r.at, fullKey);
          const ds = e.style ? diffStyle(comp.style, e.style) : {};
          const dt = e.text ? (comp.text ? diffStateText0(comp.text, e.text) : e.text) : null;
          const entry = e.fields ? fieldDelta(comp.fields, e.fields) : {};
          if (!Object.keys(ds).length && !dt && !changes(entry)) continue;
          let re = (node.ranges ?? []).find((x: any) => sameRangeBounds(x, r));
          if (!re) {
            re = { ...rangeBoundsFields(r), style: {} };
            node.ranges = [...(node.ranges ?? []), re].sort((a: any, b: any) => (a.minExact ?? a.min) - (b.minExact ?? b.min));
          }
          if (Object.keys(ds).length) entry.style = ds;
          if (dt) entry.text = dt;
          re.states = { ...(re.states ?? {}), [fullKey]: entry };
          if (!conds.has(fullKey)) conds.set(fullKey, cond);
          if (!keyIds.has(fullKey)) keyIds.set(fullKey, new Set());
          keyIds.get(fullKey)!.add(id);
        }
      };
      for (const mp of bandMedia) {
        const activeSet = impliedKeySet(mp.pred, bandMediaRaw);
        const gotRM = readOnce(site, { ...opts, viewport: { width: r.at, height: opts.viewport.height } }, { allText: true, svgText: true, deferHeightQueries: true, mediaPredicates: activeSet }, cache);
        mediaReads.push({ label: `${mp.key} ${formatRangeContext(r)}`, got: gotRM });
        writeRangeMedia(mp.key, false, gotRM);
      }
      if (darkR) {
        const bandDarkRaw = extractMediaPredicates(allSeenQueries, { width: r.at, height: opts.viewport.height, scheme: "dark" }, 16);
        const darkBandMap = new Map<string, MediaPredItem>();
        for (const m of [...bandMedia, ...bandDarkRaw]) if (!darkBandMap.has(m.key)) darkBandMap.set(m.key, m);
        const bandDarkMedia = sortMediaPreds([...darkBandMap.values()]);
        for (const mp of bandDarkMedia) {
          const activeSet = impliedKeySet(mp.pred, bandDarkRaw);
          const gotDRM = readOnce(site, { ...opts, scheme: "dark", viewport: { width: r.at, height: opts.viewport.height } }, { allText: true, svgText: true, deferHeightQueries: true, mediaPredicates: activeSet }, cache);
          const fullKey = `scheme:dark ${mp.key}`;
          mediaReads.push({ label: `${fullKey} ${formatRangeContext(r)}`, got: gotDRM });
          writeRangeMedia(fullKey, true, gotDRM);
        }
      }
    }
    if (darkR && doStates) {
      const listKeys = new Set(list.map((x) => x.key));
      for (const c of [...conds.values()]) {
        if (c.dark || !c.owners.length) continue;
        const key = condKey(c.owners, true);
        if (!listKeys.has(key)) runCond({ key, owners: c.owners, dark: true });
      }
    }
  }
  setScheme("light");
  setViewport(opts.viewport);
  const page = base.page;
  page.stateIndex = Object.fromEntries([...keyIds].map(([k, ids]) => [k, [...ids].sort(idOrder)]));
  // (v2.5) openers and closers static HTML declares, for the open states the page has; first in page.json
  if (Object.keys(page.stateIndex).some((k) => /:(?:not\(:)?(?:open|modal|popover-open)\)?$/.test(k))) {
    const si = page.stateIndex;
    const sel = (m: Record<string, string[]>) => Object.fromEntries(Object.entries(m).filter(([k]) => k in si || (`scheme:dark ${k}` in si)));
    const closers: Record<string, string[]> = {};
    for (const k of Object.keys(declared)) { const c = base.declaredClosers(k); if (c.length) closers[k] = c; }
    const rest = { ...page };
    for (const k of Object.keys(page)) delete page[k];
    Object.assign(page, { openers: sel(declared), closers: sel(closers) }, rest);
  }
  const component = base.componentStates(index);
  if (component.states.length) {
    // Nothing sets a state that nothing on the page shows.
    const shown = component.states.filter((s) => s.values.some((v) => v.key in page.stateIndex));
    const keys = new Set(shown.flatMap((s) => s.values.map((v) => v.key)));
    const of = (m: Record<string, string[]>) => Object.fromEntries(Object.entries(m).filter(([k]) => keys.has(k)));
    page.openers = { ...page.openers, ...of(component.openers) };
    page.closers = { ...page.closers, ...of(component.closers) };
    page.componentStates = shown;
  }
  return { dark, darkAt, mediaReads };
}

/** A state's text, as the resolver takes it: an element's where its base node has text; a pseudo-element's also where
 *  its content there is not empty. */
function stateText(id: string, node: any, other: any): Record<string, string> | undefined {
  if (node.text) return other.textAll ?? other.text;
  return id.includes("::") ? other.text : undefined;
}
void stateText;
/** An element's style and text at width w under a condition key, as the emitter layers them (compose.ts composeAt): the
 *  base, each range entry holding w, then the entries the key layers, each followed by the same key's entry in those
 *  ranges; last a range's entry for the key itself when the layering did not use it. */
export function composeAt(el: any, w: number, key: string) {
  const fields: Fields = { logicalStyle: el.logicalStyle, uaProperties: el.uaProperties, attrs: el.attrs, control: el.control, parts: el.parts, vars: el.vars, svg: el.svg };
  const style: Record<string, string> = { ...(el.style ?? {}) };
  let text: Record<string, string> | undefined = el.text ? { ...el.text } : undefined;
  const rs = (el.ranges ?? []).filter((r: any) => inWidthRange(w, r));
  const add = (e: any) => { if (!e) return; overlayFields(fields, e); overlay(style, e.style); if (e.text) { text = text ?? {}; overlay(text, e.text); } };
  for (const r of rs) add(r);
  const keys = key ? layerKeys(el.states, key) : [];
  for (const k of keys) { add(el.states[k]); for (const r of rs) add(r.states?.[k]); }
  if (key && !keys.includes(key)) for (const r of rs) add(r.states?.[key]);
  return { style, text, fields };
}
/** A state's text: what differs (a property the state lacks is not unset). */
function diffStateText(base: Record<string, string> | undefined, at: Record<string, string> | undefined): Record<string, string> | null {
  if (!at) return null;
  if (!base) return at;
  const d: Record<string, string> = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  return Object.keys(d).length ? d : null;
}
/** The resolver's diffText (states.ts): null without both sides. */
function diffStateText0(base: Record<string, string> | undefined, at: Record<string, string> | undefined): Record<string, string> | null {
  if (!at || !base) return null;
  return diffStateText(base, at);
}

function indexTree(root: any): Map<string, any> {
  const m = new Map<string, any>();
  const walk = (n: any) => {
    m.set(n.id, n);
    for (const p of Object.values(n.pseudo ?? {})) m.set((p as any).id, p);
    for (const k of n.children ?? []) if (k.id) walk(k);
  };
  walk(root);
  return m;
}
/** A range's style: what differs from the base; a longhand that stops winning there is unset. */
function diffStyle(base: Record<string, string>, at: Record<string, string>): Record<string, string> {
  const d: Record<string, string> = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  for (const k of Object.keys(base)) if (!(k in at)) d[k] = "unset";
  return d;
}
function diffText(base: Record<string, string> | undefined, at: Record<string, string> | undefined): Record<string, string> | null {
  if (!at) return null;
  if (!base) return at;
  const d: Record<string, string> = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  for (const k of Object.keys(base)) if (!(k in at)) d[k] = k === "-webkit-text-fill-color" ? at.color! : "unset";
  return Object.keys(d).length ? d : null;
}

// ------------------------------------------------------------------------------------------- system faces
type SysFace = { ps: string; family: string; name?: string; weight: string; style: string; file: string; index: number; zero?: number | null; xHeight?: number | null };
const SYS_BY_FAMILY = new Map<string, SysFace[]>();
const SYS_BY_PS = new Map<string, SysFace>();
const SYS_BY_NAME = new Map<string, SysFace[]>();
for (const f of (SYSFONTS as { faces: SysFace[] }).faces) {
  const k = f.family.toLowerCase();
  if (!SYS_BY_FAMILY.has(k)) SYS_BY_FAMILY.set(k, []);
  SYS_BY_FAMILY.get(k)!.push(f);
  if (!SYS_BY_PS.has(f.ps)) SYS_BY_PS.set(f.ps, f);
  if (f.name) { const n = f.name.toLowerCase(); if (!SYS_BY_NAME.has(n)) SYS_BY_NAME.set(n, []); SYS_BY_NAME.get(n)!.push(f); }
}
/** Face `index` of the TrueType collection at `path` as a font file of its own: the collection's table directory for it,
 *  its tables after it, each at a multiple of four, and `head`'s checksum of the whole (OpenType "Font Collections",
 *  "Calculating Checksums"). Only that face's tables are read. Null where `path` is no collection, has no such face, or the
 *  face has no outlines or bitmaps a font loader knows (glyf, CFF, CFF2, sbix, CBDT). */
export function extractTtcFace(path: string, index: number): Buffer | null {
  const fd = openSync(path, "r");
  try {
    const read = (at: number, length: number): Buffer => {
      const b = Buffer.alloc(length);
      for (let n = 0; n < length; ) {
        const got = readSync(fd, b, n, length - n, at + n);
        if (got <= 0) throw new RangeError(path + " ends early");
        n += got;
      }
      return b;
    };
    const head = read(0, 12);
    if (head.toString("latin1", 0, 4) !== "ttcf" || index < 0 || index >= head.readUInt32BE(8)) return null;
    const at = read(12 + 4 * index, 4).readUInt32BE(0);
    const count = read(at, 12).readUInt16BE(4), directory = read(at, 12 + 16 * count);
    const tables = Array.from({ length: count }, (_, i) => {
      const r = 12 + 16 * i;
      return { r, tag: directory.toString("latin1", r, r + 4), from: directory.readUInt32BE(r + 8), length: directory.readUInt32BE(r + 12) };
    });
    if (!tables.some((t) => ["glyf", "CFF ", "CFF2", "sbix", "CBDT"].includes(t.tag))) return null;
    const padded = (n: number) => (n + 3) & ~3;
    const out = Buffer.alloc(tables.reduce((n, t) => n + padded(t.length), directory.length));
    let to = directory.length, whole = -1;
    for (const t of tables) {
      read(t.from, t.length).copy(out, to);
      directory.writeUInt32BE(to, t.r + 8);
      if (t.tag === "head" && t.length >= 12) out.writeUInt32BE(0, (whole = to + 8));
      to += padded(t.length);
    }
    directory.copy(out, 0);
    if (whole >= 0) {
      let sum = 0;
      for (let i = 0; i < out.length; i += 4) sum = (sum + out.readUInt32BE(i)) >>> 0;
      out.writeUInt32BE((0xb1b0afba - sum) >>> 0, whole);
    }
    return out;
  } finally { closeSync(fd); }
}
/** The file of its own that `f`, a face of a collection, has in the fonts directory, written there the first time; null for
 *  a face that is a file already, and where it cannot be read or written. */
function ownFile(f: SysFace, fontsDir: string): string | null {
  const own = fontsDir + "/sys/" + f.ps + ".ttf";
  if (f.index > 0 || /\.ttc$/i.test(f.file)) {
    if (existsSync(own)) return own;
    if (NO_OWN_FILE.has(own) || !existsSync(f.file)) return null;
    try {
      const face = extractTtcFace(f.file, f.index);
      if (face) {
        mkdirSync(fontsDir + "/sys", { recursive: true });
        // Another reader may be writing the same face: the name is given to a whole file.
        const part = own + "." + process.pid + ".part";
        writeFileSync(part, face);
        renameSync(part, own);
        return own;
      }
    } catch { /* a collection or a fonts directory this process may not read or write */ }
    NO_OWN_FILE.add(own);
  }
  return null;
}
const NO_OWN_FILE = new Set<string>();
/** a system family by the name CSS gives: CoreText matches the family, else a face's legacy family name (name ID 1:
 * font-family: "Avenir Next Medium" draws in AvenirNext-Medium; probed) */
function sysFamily(fam: string): SysFace[] | undefined {
  if (fam === "osaka-mono") return [SYS_BY_PS.get("Osaka-Mono")!];
  return SYS_BY_FAMILY.get(fam) ?? SYS_BY_NAME.get(fam);
}
const EMOJI_FAMILY = "Apple Color Emoji";
/** emoji presentation sequences (Chrome's emoji segmentation): RGI emoji (keycaps, flags, tag, modifier and ZWJ
 * sequences, text-default characters with VS16), an Emoji_Presentation character (with a modifier), a character with
 * VS16 */
const EMOJI_SEQ = /\p{RGI_Emoji}|\p{Emoji_Presentation}\p{Emoji_Modifier}?|\p{Emoji}\u{FE0F}\u{20E3}?/gv;
const EMOJI_HINT = /\p{Extended_Pictographic}|\u{FE0F}|\p{Regional_Indicator}/u;
/** Headless Chrome on macOS maps system-ui and BlinkMacSystemFont to the system UI face. */
const UI_FACE: Record<string, string> = { "system-ui": ".SFNS-Regular", blinkmacsystemfont: ".SFNS-Regular" };
/** a character's script for the fallback's runs; null for Common and Inherited (they join a neighbouring run) */
const SCRIPT_TESTS = ["Latin", "Cyrillic", "Greek", "Han", "Hiragana", "Katakana", "Hangul", "Arabic", "Hebrew", "Thai", "Devanagari", "Bengali", "Tamil", "Telugu", "Gujarati", "Gurmukhi", "Kannada", "Malayalam", "Oriya", "Sinhala", "Armenian", "Georgian", "Ethiopic", "Khmer", "Lao", "Myanmar", "Tibetan", "Mongolian", "Bopomofo", "Yi", "Braille", "Cherokee", "Syriac", "Thaana", "Nko", "Tifinagh", "Vai", "Coptic", "Runic", "Ogham"].map((s) => [s, new RegExp("^\\p{Script=" + s + "}$", "u")] as const);
const COMMON = /^[\p{Script=Common}\p{Script=Inherited}]$/u;
const scriptMemo = new Map<number, string | null>();
function scriptOf(cp: number): string | null {
  let s = scriptMemo.get(cp);
  if (s !== undefined) return s;
  const ch = String.fromCodePoint(cp);
  s = COMMON.test(ch) ? null : SCRIPT_TESTS.find(([, re]) => re.test(ch))?.[0] ?? "Other";
  scriptMemo.set(cp, s);
  return s;
}
/** Chrome's default faces on macOS for the generic families (null: one not mapped here). */
const GENERIC_FACE: Record<string, string | null> = { serif: "times", "sans-serif": "helvetica", monospace: "courier", cursive: "apple chancery", fantasy: "papyrus",
  "system-ui": null, blinkmacsystemfont: null, math: null, emoji: null, fangsong: null };
// Chrome 156 on macOS selects its generic family by the inherited language's script.
const LOCALE_FACES: Record<string, { standard: string; serif: string; mono: string }> = {
  Jpan: { standard: "hiragino kaku gothic pron", serif: "hiragino mincho pron", mono: "osaka-mono" },
  Hans: { standard: "pingfang sc", serif: "songti sc", mono: "courier" },
  Hant: { standard: "pingfang tc", serif: "songti tc", mono: "courier" },
  Kore: { standard: "apple sd gothic neo", serif: "applemyungjo", mono: "courier" },
};
const LATIN_FACES = { standard: "times", serif: "times", mono: "courier" };
const localeCache = new Map<string, typeof LATIN_FACES>();
function localeGenerics(cs: Style) {
  const lang = cs.get("-webkit-locale").replace(/^["']|["']$/g, "");
  let faces = localeCache.get(lang);
  if (!faces) {
    faces = LATIN_FACES;
    try { faces = LOCALE_FACES[new Intl.Locale(lang).maximize().script ?? ""] ?? LATIN_FACES; }
    catch { /* An invalid or absent language uses the default script. */ }
    localeCache.set(lang, faces);
  }
  return faces;
}
function fontFamilies(cs: Style) {
  const locale = localeGenerics(cs);
  // The initial computed string is "Times", including on Japanese pages. Only the initial family is localized.
  let family = cs.get("font-family");
  if (locale !== LATIN_FACES && family === "Times") {
    let winner: string | undefined;
    for (let style: Style | null = cs; style; style = style.parent) {
      winner = style.winners.get("font-family")?.value;
      if (winner && !/^(inherit|unset)$/i.test(winner)) break;
    }
    if (!winner || /^(inherit|unset|initial)$/i.test(winner)) family = locale.standard;
  }
  return topLevelItems(family).map((raw) => {
    const lower = raw.toLowerCase();
    const quoted = (lower.startsWith('"') && lower.endsWith('"')) || (lower.startsWith("'") && lower.endsWith("'"));
    const name = quoted ? lower.slice(1, -1) : lower;
    if (lower === "serif") return { name: locale.serif, unknown: false, generic: true };
    if (lower === "sans-serif" && locale !== LATIN_FACES) return { name: locale.standard, unknown: false, generic: true };
    if (lower === "monospace") return { name: locale.mono, unknown: false, generic: true };
    // cascade.ts rewrites unquoted BlinkMacSystemFont to '"system-ui"' to match
    // Chrome's getComputedStyle() string. In Chrome on macOS, quoted "system-ui"
    // and BlinkMacSystemFont match an author @font-face first (generic: false),
    // then fall back to .SF NS (UI_FACE) when no author face is declared.
    if (quoted && (name === "system-ui" || name === "blinkmacsystemfont")) {
      return { name, unknown: true, generic: false };
    }
    const mapped = Object.hasOwn(GENERIC_FACE, lower) ? GENERIC_FACE[lower] : undefined;
    return {
      name: mapped ?? name,
      unknown: mapped === null,
      generic: !quoted && mapped !== undefined && lower !== "blinkmacsystemfont",
    };
  });
}
function wantWeightDist(wt: number, lo: number, hi: number): number {
  if (wt >= lo && wt <= hi) return 0;
  const near = wt < lo ? lo : hi;
  const below = near < wt;
  if (wt >= 400 && wt <= 500) return near > wt && near <= 500 ? near - wt : below ? 1000 + (wt - near) : 2000 + (near - wt);
  if (wt < 400) return below ? wt - near : 1000 + (near - wt);
  return below ? 1000 + (wt - near) : near - wt;
}
function nearestFace(faces: SysFace[], style: string, wt: number): SysFace | null {
  const italic = style !== "normal";
  const same = faces.filter((f) => (f.style === "italic") === italic);
  const pool = same.length ? same : faces;
  const r = (f: SysFace) => { const p = f.weight.split(/\s+/).map(Number); return [p[0]!, p[1] ?? p[0]!] as const; };
  return [...pool].sort((a, b) => wantWeightDist(wt, ...r(a)) - wantWeightDist(wt, ...r(b)) || a.index - b.index)[0] ?? null;
}

function nonWsBuf(b: Buffer): number {
  let n = 0;
  for (const x of b) if (x !== 0x20 && x !== 0x09 && x !== 0x0a && x !== 0x0d && x !== 0x0c) n++;
  return n;
}
/** the outermost <svg>...</svg> spans of an HTML text */
function svgSpans(html: string): string[] {
  const out: string[] = [];
  const re = /<svg\b[^>]*?(\/?)>|<\/svg\s*>/gi;
  let depth = 0, start = -1;
  for (let m = re.exec(html); m; m = re.exec(html)) {
    const close = m[0][1] === "/";
    if (!close && m[1] === "/") { if (depth === 0) out.push(m[0]); continue; }
    if (!close) { if (depth++ === 0) start = m.index; }
    else if (depth > 0 && --depth === 0) out.push(html.slice(start, m.index + m[0].length));
  }
  return out;
}

/** Async wrapper around [readPage] that pre-warms Tailwind v4 automatically for `.jsx`/`.tsx` inputs. */
export async function readPageAsync(htmlPath: string, opts: ReadOpts): Promise<{ page: any; messages: Messages }> {
  if (isJsxPath(htmlPath) && opts.tailwind !== false) {
    await prepareTailwind();
  }
  return readPage(htmlPath, opts);
}
