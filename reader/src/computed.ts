// Computed values, as getComputedStyle gives them where no layout is needed: inheritance, initial values, font sizes,
// colours as rgb(), lengths in px, display blockified. The cascade's winners are the input.
import INITIAL from "./initial.json" with { type: "json" };
import { colorOf, fmtNum, isColorTok, NAMED, parts, rgbString, serTok, splitComma, tokenize, type Tok } from "./values.ts";

export const INHERITED = new Set([
  "border-collapse", "-webkit-border-horizontal-spacing", "-webkit-border-vertical-spacing", "caption-side", "caret-color", "clip-rule", "color", "color-interpolation",
  "color-interpolation-filters", "color-rendering", "color-scheme", "cursor", "direction", "dominant-baseline", "empty-cells", "fill", "fill-opacity", "fill-rule",
  "font-family", "font-feature-settings", "font-kerning", "font-optical-sizing", "font-palette", "font-size", "font-size-adjust", "font-stretch", "font-style",
  "font-synthesis-weight", "font-synthesis-style", "font-synthesis-small-caps", "font-variant-alternates", "font-variant-caps", "font-variant-east-asian", "font-variant-emoji",
  "font-variant-ligatures", "font-variant-numeric", "font-variant-position", "font-variation-settings", "font-weight", "font-language-override", "forced-color-adjust",
  "hyphenate-character", "hyphenate-limit-chars", "hyphens", "image-orientation", "image-rendering", "letter-spacing", "line-break", "line-height", "list-style-image",
  "list-style-position", "list-style-type", "marker-start", "marker-mid", "marker-end", "math-depth", "math-shift", "math-style", "orphans", "overflow-wrap", "paint-order",
  "pointer-events", "print-color-adjust", "quotes", "ruby-align", "ruby-position", "shape-rendering", "speak", "stroke", "stroke-dasharray", "stroke-dashoffset",
  "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "stroke-opacity", "stroke-width", "tab-size", "text-align", "text-align-last", "text-anchor", "text-autospace",
  "text-combine-upright", "text-decoration-skip-ink", "text-emphasis-color", "text-emphasis-position", "text-emphasis-style", "text-indent", "text-justify", "text-orientation",
  "text-rendering", "text-shadow", "text-size-adjust", "text-spacing-trim", "text-transform", "text-underline-offset", "text-underline-position", "text-wrap-mode",
  "text-wrap-style", "visibility", "white-space-collapse", "widows", "word-break", "word-spacing", "writing-mode", "accent-color", "-webkit-locale", "-webkit-text-fill-color",
  "-webkit-text-stroke-color", "-webkit-text-stroke-width", "-webkit-font-smoothing", "-webkit-highlight", "-webkit-line-break", "-webkit-rtl-ordering",
  "-webkit-tap-highlight-color", "-webkit-text-combine", "-webkit-text-security", "-webkit-user-modify", "user-select", "-webkit-box-direction", "interpolate-size",
  "dynamic-range-limit", "text-box-edge", "line-clamp",
]);
const INIT = INITIAL as Record<string, string>;
/** (CSS Backgrounds 3) a border side's width: initial medium (3px), computed 0 when that side's style is none or hidden
 *  (probed, Chrome 156; the table was recorded with the style none). Outline and column-rule widths are not zeroed. */
const BORDER_W = /^border-(top|right|bottom|left)-width$/;
export const initialOf = (p: string): string => (BORDER_W.test(p) ? "3px" : INIT[p] ?? "");

/** System colours and the UA's link colours, as Chrome computes them in a light scheme. */
export const SYSTEM_RGB: Record<string, string> = {
  canvas: "rgb(255, 255, 255)", canvastext: "rgb(0, 0, 0)", linktext: "rgb(0, 0, 238)", visitedtext: "rgb(85, 26, 139)", activetext: "rgb(255, 0, 0)",
  buttonface: "rgb(239, 239, 239)", buttontext: "rgb(0, 0, 0)", buttonborder: "rgb(0, 0, 0)", field: "rgb(255, 255, 255)", fieldtext: "rgb(0, 0, 0)",
  highlight: "rgb(181, 213, 255)", highlighttext: "rgb(0, 0, 0)", selecteditem: "rgb(0, 117, 255)", selecteditemtext: "rgb(255, 255, 255)", mark: "rgb(255, 255, 0)",
  marktext: "rgb(0, 0, 0)", graytext: "rgb(109, 109, 109)", accentcolor: "rgb(0, 117, 255)", accentcolortext: "rgb(255, 255, 255)",
  "-webkit-link": "rgb(0, 0, 238)", "-webkit-activelink": "rgb(255, 0, 0)", "-webkit-focus-ring-color": "rgb(0, 95, 204)",
  activeborder: "rgb(255, 255, 255)", activecaption: "rgb(204, 204, 204)", appworkspace: "rgb(255, 255, 255)", background: "rgb(99, 99, 206)",
  buttonhighlight: "rgb(221, 221, 221)", buttonshadow: "rgb(136, 136, 136)", captiontext: "rgb(0, 0, 0)", inactiveborder: "rgb(255, 255, 255)",
  inactivecaption: "rgb(255, 255, 255)", inactivecaptiontext: "rgb(127, 127, 127)", infobackground: "rgb(251, 252, 197)", infotext: "rgb(0, 0, 0)",
  menu: "rgb(247, 247, 247)", menutext: "rgb(0, 0, 0)", scrollbar: "rgb(255, 255, 255)", threeddarkshadow: "rgb(102, 102, 102)", threedface: "rgb(192, 192, 192)",
  threedhighlight: "rgb(221, 221, 221)", threedlightshadow: "rgb(192, 192, 192)", threedshadow: "rgb(136, 136, 136)", window: "rgb(255, 255, 255)",
  windowframe: "rgb(204, 204, 204)", windowtext: "rgb(0, 0, 0)",
};
/** The UA colours Chrome resolves to a value (not kept as a keyword) that a dark used colour scheme changes (Chrome's
 *  values: a button's ButtonBorder is black in light, white in dark; form fields go Field rgb(59, 59, 59)). */
const SYSTEM_DARK: Record<string, string> = {
  "-webkit-link": "rgb(158, 158, 255)", "-webkit-activelink": "rgb(255, 158, 158)", linktext: "rgb(158, 158, 255)", activetext: "rgb(255, 158, 158)",
  // the UA's focus ring (:focus-visible outline auto), as Chrome draws it under each scheme
  "-webkit-focus-ring-color": "rgb(153, 200, 255)",
  canvas: "rgb(18, 18, 18)", canvastext: "rgb(255, 255, 255)", field: "rgb(59, 59, 59)", fieldtext: "rgb(255, 255, 255)",
  buttonface: "rgb(107, 107, 107)", buttontext: "rgb(255, 255, 255)", buttonborder: "rgb(255, 255, 255)",
};
/** The page's preferred colour scheme (prefers-color-scheme) for the read in progress (set per read). */
let PREFERRED: "light" | "dark" = "light";
export function setScheme(s: "light" | "dark") { PREFERRED = s; }
export const COLOR_PROPS = new Set(["color", "background-color", "border-top-color", "border-right-color", "border-bottom-color", "border-left-color", "outline-color",
  "text-decoration-color", "caret-color", "column-rule-color", "accent-color", "-webkit-text-fill-color", "-webkit-text-stroke-color", "text-emphasis-color", "flood-color",
  "lighting-color", "stop-color", "-webkit-tap-highlight-color", "fill", "stroke"]);
/** Properties whose initial value is currentcolor: kept as the keyword (inherited as such), resolved to color when read. */
export const CURRENTCOLOR_INITIAL = new Set(["-webkit-text-fill-color", "-webkit-text-stroke-color", "text-emphasis-color", "border-top-color", "border-right-color",
  "border-bottom-color", "border-left-color", "outline-color", "text-decoration-color", "column-rule-color"]);
export type FontSizeInfo = { px: number; kw: string | null; abs: boolean };
// Chrome's keyword sizes for the default 16px, and for monospace's 13px
const FONT_KW_MONO: Record<string, number> = { "xx-small": 9, "x-small": 10, small: 12, medium: 13, large: 16, "x-large": 20, "xx-large": 26, "xxx-large": 39 };
const keywordSize = (kw: string, mono: boolean) => (mono ? FONT_KW_MONO : FONT_KW)[kw]!;
/** font-feature-settings computed: one entry per tag (the last), sorted by tag, a value of 1 left out (on is 1, off 0). */
export function featureSettings(v: string): string {
  if (v.trim().toLowerCase() === "normal") return "normal";
  const tags = new Map<string, number>();
  for (const item of v.split(",")) {
    const m = /^\s*(["'])(.{4})\1\s*(\S*)\s*$/.exec(item);
    if (!m) return v;
    const raw = m[3]!.toLowerCase();
    tags.set(m[2]!, raw === "" || raw === "on" ? 1 : raw === "off" ? 0 : parseInt(raw, 10));
  }
  return [...tags].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([t, n]) => '"' + t + '"' + (n === 1 ? "" : " " + n)).join(", ");
}
/** font-variation-settings computed: one entry per axis (the last), sorted by tag, every value written. */
export function variationSettings(v: string): string {
  if (v.trim().toLowerCase() === "normal") return "normal";
  const tags = new Map<string, string>();
  for (const item of v.split(",")) {
    const m = /^\s*(["'])(.{4})\1\s+(\S+)\s*$/.exec(item);
    if (!m) return v;
    const n = parseFloat(m[3]!);
    tags.set(m[2]!, Number.isFinite(n) ? String(Math.round(n * 1e6) / 1e6) : m[3]!);
  }
  return [...tags].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([t, n]) => '"' + t + '" ' + n).join(", ");
}
const BG_LISTS = new Set(["background-repeat", "background-attachment", "background-origin", "background-clip", "background-size",
  "background-position-x", "background-position-y", "background-blend-mode"]);
const MASK_LISTS = new Set(["mask-repeat", "mask-size", "mask-mode", "mask-origin", "mask-clip", "mask-composite", "-webkit-mask-position-x", "-webkit-mask-position-y"]);
/** a comma-separated list's items (commas inside brackets and quotes are not separators) */
export function topLevelItems(v: string): string[] {
  const out: string[] = [];
  let d = 0, q = "", start = 0;
  for (let i = 0; i < v.length; i++) {
    const c = v[i]!;
    if (q) { if (c === "\\") i++; else if (c === q) q = ""; continue; }
    if (c === '"' || c === "'") q = c;
    else if (c === "(") d++;
    else if (c === ")") d--;
    else if (c === "," && d === 0) { out.push(v.slice(start, i).trim()); start = i + 1; }
  }
  out.push(v.slice(start).trim());
  return out.filter((x) => x !== "");
}
const FONT_KW: Record<string, number> = { "xx-small": 9, "x-small": 10, small: 13, medium: 16, large: 18, "x-large": 24, "xx-large": 32, "xxx-large": 48 };
const STRETCH_KW: Record<string, string> = { normal: "100%", "ultra-condensed": "50%", "extra-condensed": "62.5%", condensed: "75%", "semi-condensed": "87.5%",
  "semi-expanded": "112.5%", expanded: "125%", "extra-expanded": "150%", "ultra-expanded": "200%" };
/** (CSS Fonts 4) font-variant-numeric, -ligatures and -east-asian take their keywords in any order; Chrome's computed
 *  value lists them in the grammar's order (probed, Chrome 156: "tabular-nums lining-nums" computes to "lining-nums
 *  tabular-nums"; Blink's FontVariant*Parser). */
const KW_ORDER: Record<string, string[][]> = {
  "font-variant-numeric": [["lining-nums", "oldstyle-nums"], ["proportional-nums", "tabular-nums"], ["diagonal-fractions", "stacked-fractions"], ["ordinal"], ["slashed-zero"]],
  "font-variant-ligatures": [["common-ligatures", "no-common-ligatures"], ["discretionary-ligatures", "no-discretionary-ligatures"], ["historical-ligatures", "no-historical-ligatures"], ["contextual", "no-contextual"]],
  "font-variant-east-asian": [["jis78", "jis83", "jis90", "jis04", "simplified", "traditional"], ["full-width", "proportional-width"], ["ruby"]],
};
export function keywordOrder(prop: string, v: string): string {
  const groups = KW_ORDER[prop];
  const toks = v.trim().toLowerCase().split(/\s+/);
  if (!groups || toks.length < 2) return v;
  const rank = (t: string) => groups.findIndex((g) => g.includes(t));
  if (toks.some((t) => rank(t) < 0)) return v;
  return [...toks].sort((a, b) => rank(a) - rank(b)).join(" ");
}

const ABS_UNIT: Record<string, number> = { px: 1, in: 96, cm: 96 / 2.54, mm: 96 / 25.4, q: 96 / 101.6, pt: 4 / 3, pc: 16 };

/** fmt as the resolver writes px it computed: four decimals at most. */
export const fmt = (x: number): string => { const r = Math.round(x * 10000) / 10000; return String(Object.is(r, -0) ? 0 : r); };

export type Winner = { value: string; computed: boolean; authored?: boolean };
export type Note = (what: string) => void;

/** One element's (or pseudo-element's) computed style. */
/** The primary face's metrics per em for a style (ch: the advance of "0"; ex: the x-height), set per page by the
 * reader; null where no face file is read (the unit is then left as written, with a note). */
/** One font-relative unit as the resolver measures it: a probe 100 units wide, laid out (Chrome keeps the unit as a
 *  float and the width in 1/64 px, cut toward zero), read back with 6 significant digits, over 100. 1ch of a 0.6 em
 *  face at 14px: 8.39999962 x 100 = 839.99996, laid out 839.984375, read "839.984", so 8.39984. */
export function probeUnit(px: number, laidOut = true): number {
  // in a display: none tree nothing is laid out: getComputedStyle gives the computed width, not cut to 1/64 px
  // float32 throughout, as Blink multiplies a length: 9.615f * 100 is 961.5 exactly (Figtree 1ch at 15px)
  const f = Math.fround(Math.fround(px) * 100);
  const w = laidOut ? Math.trunc(f * 64) / 64 : f;
  return Number(w.toPrecision(6)) / 100;
}
export type FaceMetrics = { zero: number | null; xHeight: number | null; line?: { ascent: number; descent: number; gap: number } | null };
let metricsOf: ((cs: Style) => FaceMetrics | null) | null = null;
/** The page's viewport, for vw and vh in computed values (style keeps them as written, as the resolver does). */
let VIEWPORT = { width: 390, height: 844 };
export function setViewport(v: { width: number; height: number }) { VIEWPORT = { width: v.width, height: v.height }; }
export function viewport(): { width: number; height: number } { return VIEWPORT; }
export function setFaceMetrics(fn: ((cs: Style) => FaceMetrics | null) | null) { metricsOf = fn; }

export class Style {
  private memo = new Map<string, string>();
  constructor(
    readonly parent: Style | null,
    readonly winners: Map<string, Winner>,
    readonly opts: { root: Style | null; isRoot: boolean; pseudo: string | null; tag: string; menuSelect?: boolean; note: Note; flexParent?: boolean; markerOutside?: boolean; containerSize?: () => { w: number; h: number } | null },
  ) {}

  fontSize(): number {
    const n = parseFloat(this.get("font-size"));
    return Number.isFinite(n) ? n : 16;
  }

  /** font-family is the one generic family monospace (Chrome's FontDescription::IsMonospace). */
  isMonospace(): boolean {
    return /^monospace$/i.test(this.get("font-family").trim());
  }

  private fsMemo: FontSizeInfo | null = null;
  private fluidFsMemo: string | null | undefined = undefined;
  /** The font size as Chrome carries it: the size, the keyword it came from, and whether it is absolute (a length that is
   * not font-relative, here or in an ancestor). Moving into or out of font-family: monospace rescales a size that is not
   * absolute: a keyword is looked up again in monospace's table (medium 13px), anything else scales by 13/16
   * (FontBuilder::CheckForGenericFamilyChange). */
  fontSizeInfo(): FontSizeInfo {
    if (this.fsMemo) return this.fsMemo;
    this.fsMemo = { px: 16, kw: "medium", abs: false }; // a cycle reads the initial value
    const parent = this.parent ? this.parent.fontSizeInfo() : { px: 16, kw: "medium", abs: false };
    const mono = this.isMonospace();
    const w = this.winners.get("font-size");
    let k = w ? w.value.trim().toLowerCase() : "inherit";
    if (k === "initial" || (!this.parent && /^(inherit|unset|revert|revert-layer)$/.test(k))) k = "medium";
    let info: FontSizeInfo;
    if (/^(inherit|unset|revert|revert-layer)$/.test(k)) info = { ...parent };
    else if (k in FONT_KW || k === "-webkit-xxx-large") { const kw = k === "-webkit-xxx-large" ? "xxx-large" : k; info = { px: keywordSize(kw, mono), kw, abs: false }; }
    else if (k === "larger" || k === "smaller") info = { px: k === "larger" ? parent.px * 1.2 : parent.px / 1.2, kw: null, abs: parent.abs };
    else {
      const fontRelative = /^-?[\d.]+(e[+-]?\d+)?(em|ex|ch|cap|ic|lh|%)$/i.test(k);
      info = { px: this.fontSizeFrom(w!.value), kw: null, abs: parent.abs || !fontRelative };
    }
    const parentMono = this.parent ? this.parent.isMonospace() : false;
    if (!info.abs && mono !== parentMono) info.px = info.kw ? keywordSize(info.kw, mono) : parentMono ? info.px * 16 / 13 : info.px * 13 / 16;
    this.fsMemo = info;
    return info;
  }
  /** If this element's font-size depends on viewport units (`vw`/`vh`/`clamp(...)`), return its normalized live CSS
   *  length expression so dependent `em`/`rem`/`lh` lengths stay responsive rather than freezing at one viewport width. */
  fluidFontSizeExpr(): string | null {
    if (this.fluidFsMemo !== undefined) return this.fluidFsMemo;
    this.fluidFsMemo = null; // cycle guard
    const w = this.winners.get("font-size");
    const k = w ? w.value.trim().toLowerCase() : "inherit";
    if (k === "initial" || (!this.parent && /^(inherit|unset|revert|revert-layer)$/.test(k))) return null;
    if (/^(inherit|unset|revert|revert-layer)$/.test(k)) {
      this.fluidFsMemo = this.parent ? this.parent.fluidFontSizeExpr() : null;
      return this.fluidFsMemo;
    }
    if (k in FONT_KW || k === "-webkit-xxx-large") return null;
    if (k === "larger" || k === "smaller") {
      const p = this.parent?.fluidFontSizeExpr() ?? null;
      if (!p) return null;
      this.fluidFsMemo = formatFluidScaled(k === "larger" ? 1.2 : 1 / 1.2, p, false);
      return this.fluidFsMemo;
    }
    const raw = w!.value.trim();
    const pctM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)%$/i.exec(raw);
    if (pctM) {
      const p = this.parent?.fluidFontSizeExpr() ?? null;
      if (!p) return null;
      const n = parseFloat(pctM[1]!) / 100;
      if (!Number.isFinite(n) || n <= 0) return null;
      this.fluidFsMemo = formatFluidScaled(n, p, false);
      return this.fluidFsMemo;
    }
    const parentFluid = this.parent?.fluidFontSizeExpr() ?? null;
    const resolved = this.absolutize(raw, this.parentFontSize(), { emFluid: parentFluid, preserveFluid: true });
    if (!VIEWPORT_UNIT_RE.test(resolved)) return null;
    const toks = parts(tokenize(resolved));
    if (toks.length !== 1) return null;
    const check = this.evalLen(toks[0]!, this.parentFontSize(), this.parentFontSize());
    if (check === null || !Number.isFinite(check)) return null;
    this.fluidFsMemo = resolved;
    return resolved;
  }
  fluidParentFontSizeExpr(): string | null {
    return this.parent ? this.parent.fluidFontSizeExpr() : null;
  }
  fluidRootFontSizeExpr(): string | null {
    return this.opts.root ? this.opts.root.fluidFontSizeExpr() : this.fluidFontSizeExpr();
  }
  hasWidthFluidFontSize(): boolean {
    const e = this.fluidFontSizeExpr();
    return e !== null && WIDTH_VIEWPORT_UNIT_RE.test(e);
  }
  rootFontSize(): number {
    return this.opts.root ? this.opts.root.fontSize() : this.fontSize();
  }
  parentFontSize(): number {
    return this.parent ? this.parent.fontSize() : 16;
  }

  /** The computed value. */
  get(prop: string): string {
    const m = this.memo.get(prop);
    if (m !== undefined) return m;
    this.memo.set(prop, initialOf(prop)); // a cycle reads the initial value
    let v = this.compute(prop);
    // the initial colour is CanvasText: white where the used colour scheme is dark (the root, or color: initial)
    if (prop === "color" && v === "rgb(0, 0, 0)") {
      const w = this.winners.get("color");
      const initial = w ? /^\s*initial\s*$/i.test(w.value) || (!this.parent && /^\s*(unset|inherit|revert|revert-layer)\s*$/i.test(w.value)) : !this.parent;
      if (initial && this.usedDark()) v = "rgb(255, 255, 255)";
    }
    this.memo.set(prop, v);
    return v;
  }
  /** The used colour scheme is dark: color-scheme lists dark, and the page prefers dark or the list has no light. */
  usedDark(): boolean {
    const v = this.get("color-scheme").toLowerCase().split(/\s+/);
    if (!v.includes("dark")) return false;
    return PREFERRED === "dark" || !v.includes("light");
  }

  /** The value getComputedStyle returns (resolved where that needs no layout: line-height in px). */
  /** in a display: none tree: its own display (an element's; a pseudo-element counts its element's) or an ancestor's */
  private noneMemo: boolean | undefined;
  inNoneTree(): boolean {
    if (this.noneMemo === undefined) this.noneMemo = (!this.opts.pseudo && this.get("display") === "none") || !!(this.parent && this.parent.inNoneTree());
    return this.noneMemo;
  }
  resolved(prop: string): string {
    if ((prop === "min-width" || prop === "min-height") && this.get(prop) === "auto") {
      const item = this.opts.flexParent && !this.inNoneTree() && !["absolute", "fixed"].includes(this.get("position"));
      return item ? "auto" : "0px";
    }
    if ((CURRENTCOLOR_INITIAL.has(prop) || prop === "fill" || prop === "stroke") && this.get(prop) === "currentcolor") return this.get("color");
    if (prop === "line-height") {
      const v = this.get(prop);
      if (/^-?[\d.]+(e[+-]?\d+)?$/i.test(v)) return fmt(parseFloat(v) * this.fontSize()) + "px";
      return v;
    }
    if (prop === "letter-spacing") { const v = this.get(prop); return /^-?0(\.0+)?px$/.test(v) ? "normal" : v; }
    // a background (mask) list has as many items as background-image (mask-image) has layers, its own repeated or cut
    const of = BG_LISTS.has(prop) ? "background-image" : MASK_LISTS.has(prop) ? "mask-image" : null;
    if (of) {
      const n = topLevelItems(this.get(of)).length, items = topLevelItems(this.get(prop));
      if (n && items.length && n !== items.length) return Array.from({ length: n }, (_, i) => items[i % items.length]).join(", ");
    }
    if (prop === "font-synthesis") {
      const w = this.get("font-synthesis-weight"), s = this.get("font-synthesis-style"), c = this.get("font-synthesis-small-caps");
      const on = [w === "auto" ? "weight" : "", s === "auto" ? "style" : "", c === "auto" ? "small-caps" : ""].filter(Boolean);
      return on.length ? on.join(" ") : "none";
    }
    if (prop === "white-space") {
      const c = this.get("white-space-collapse"), m = this.get("text-wrap-mode");
      const map: Record<string, string> = { "collapse|wrap": "normal", "collapse|nowrap": "nowrap", "preserve|nowrap": "pre", "preserve|wrap": "pre-wrap", "preserve-breaks|wrap": "pre-line", "break-spaces|wrap": "break-spaces" };
      return map[c + "|" + m] ?? c + " " + m;
    }
    return this.get(prop);
  }

  private inheritOrInitial(prop: string): string {
    if (INHERITED.has(prop) && this.parent) return this.parent.get(prop);
    return initialOf(prop);
  }

  private compute(prop: string): string {
    if (prop === "line-height" && this.opts.menuSelect && /^(auto|menulist|menulist-button)$/.test(this.get("appearance"))) return "normal";
    const v = this.compute0(prop);
    if (BORDER_W.test(prop) && v !== "0px") { const s = this.get(prop.slice(0, -5) + "style"); if (s === "none" || s === "hidden") return "0px"; }
    return v;
  }

  private compute0(prop: string): string {
    if (prop === "font-size") return fmt(this.fontSizeInfo().px) + "px";
    const w = this.winners.get(prop);
    let v: string;
    if (CURRENTCOLOR_INITIAL.has(prop)) {
      const kw = w ? w.value.trim().toLowerCase() : null;
      const inh = INHERITED.has(prop);
      if (kw === null) return inh && this.parent ? this.parent.get(prop) : "currentcolor";
      if (kw === "initial" || (kw === "unset" && !inh)) return "currentcolor";
      if ((kw === "inherit" || kw === "unset") && !this.parent) return "currentcolor";
    }
    if (!w) v = this.inheritOrInitial(prop);
    else {
      const kw = w.value.trim().toLowerCase();
      if (kw === "initial") v = initialOf(prop);
      else if (kw === "inherit") v = this.parent ? this.parent.get(prop) : initialOf(prop);
      else if (kw === "unset" || kw === "revert" || kw === "revert-layer") v = this.inheritOrInitial(prop);
      else v = this.fromSpecified(prop, w.value);
    }
    // an outside ::marker: "Do not break inside the marker, and honor the trailing spaces" (Blink's
    // StyleAdjuster::AdjustStyleForMarker sets white-space: pre, over the author's value)
    if (this.opts.markerOutside) { if (prop === "white-space-collapse") v = "preserve"; else if (prop === "text-wrap-mode") v = "nowrap"; }
    if (prop === "display") v = this.blockify(v);
    if (prop === "float" && /^(absolute|fixed)$/.test(this.get("position"))) v = "none";
    return v;
  }

  private blockify(d: string): string {
    if (this.opts.pseudo === "marker") return d;
    const pos = this.get("position");
    const fl = this.winners.has("float") ? this.get("float") : "none";
    const need = this.opts.isRoot || pos === "absolute" || pos === "fixed" || fl !== "none" || !!this.opts.flexParent;
    if (!need) return d;
    if (d === "contents") return this.opts.isRoot ? "block" : d;
    const map: Record<string, string> = { inline: "block", "inline-block": "block", "inline-flex": "flex", "inline-grid": "grid", "inline-table": "table",
      "inline list-item": "list-item", "inline flow-root list-item": "list-item", "run-in": "block", ruby: "block", "ruby-text": "block", "table-row-group": "block",
      "table-header-group": "block", "table-footer-group": "block", "table-row": "block", "table-cell": "block", "table-column-group": "block", "table-column": "block",
      "table-caption": "block", "-webkit-inline-box": "-webkit-box", "inline math": "block math", math: "block math" };
    return map[d] ?? d;
  }

  /** A length (and calc of lengths) in px; % is kept unless pctBase is given. */
  lengthPx(v: string, emBase: number, pctBase?: number): string {
    const toks = tokenize(v);
    const one = parts(toks);
    if (one.length === 1) {
      const n = this.evalLen(one[0]!, emBase, pctBase);
      if (n !== null && Number.isFinite(n)) return fmt(n) + "px";
    }
    return this.absolutize(v, emBase);
  }
  private evalLen(t: Tok, emBase: number, pctBase?: number): number | null {
    if (t.t === "num") {
      const u = t.unit.toLowerCase();
      if (u === "" && t.n === 0) return 0;
      if (u in ABS_UNIT) return t.n * ABS_UNIT[u]!;
      if (u === "em") return t.n * emBase;
      if (u === "rem") return t.n * this.rootFontSize();
      if (u === "%" && pctBase !== undefined) return (t.n / 100) * pctBase;
      // viewport units against the page's viewport (static: small, large and dynamic are the same)
      const vu = /^(s|l|d)?(vw|vh|vi|vb|vmin|vmax)$/.exec(u);
      if (vu) { const w = VIEWPORT.width / 100, h = VIEWPORT.height / 100; const k = vu[2]; return t.n * (k === "vw" || k === "vi" ? w : k === "vh" || k === "vb" ? h : k === "vmin" ? Math.min(w, h) : Math.max(w, h)); }
      const cqu = /^(cqw|cqh|cqi|cqb|cqmin|cqmax)$/.exec(u);
      if (cqu) { const c = this.opts.containerSize?.() ?? { w: VIEWPORT.width, h: VIEWPORT.height }; const k = cqu[1]; return (t.n / 100) * (k === "cqw" || k === "cqi" ? c.w : k === "cqh" || k === "cqb" ? c.h : k === "cqmin" ? Math.min(c.w, c.h) : Math.max(c.w, c.h)); }
      return null;
    }
    if (t.t === "fn" && /^(calc|min|max|clamp)$/i.test(t.name)) return this.evalCalc(t, emBase, pctBase);
    // CSS Environment Variables Level 1 §2: resolve env(<ident> [, <fallback>]) to its fallback (or 0px).
    if (t.t === "fn" && t.name.toLowerCase() === "env") {
      const args = splitComma(t.args);
      if (args.length < 2) return 0;
      return this.evalExpr(parts(args[1]!), emBase, pctBase);
    }
    return null;
  }
  /** calc(): + - * / over lengths and numbers; null when a term is not known here. */
  private evalCalc(t: Tok & { t: "fn" }, emBase: number, pctBase?: number): number | null {
    const name = t.name.toLowerCase();
    if (name !== "calc") {
      const rawArgs = splitComma(t.args);
      if (name === "clamp" && rawArgs.length === 3) {
        const isNone = (ts: Tok[]) => ts.length === 1 && ts[0]!.t === "ident" && (ts[0] as any).v.toLowerCase() === "none";
        const a0 = parts(rawArgs[0]!), a1 = parts(rawArgs[1]!), a2 = parts(rawArgs[2]!);
        const mid = this.evalExpr(a1, emBase, pctBase);
        if (mid === null) return null;
        const lo = isNone(a0) ? -Infinity : this.evalExpr(a0, emBase, pctBase);
        const hi = isNone(a2) ? Infinity : this.evalExpr(a2, emBase, pctBase);
        if (lo === null || hi === null) return null;
        return Math.max(lo, Math.min(mid, hi));
      }
      const args = rawArgs.map((a) => this.evalExpr(parts(a), emBase, pctBase));
      if (args.some((a) => a === null)) return null;
      const n = args as number[];
      if (name === "min") return Math.min(...n);
      if (name === "max") return Math.max(...n);
      return null;
    }
    return this.evalExpr(parts(t.args), emBase, pctBase);
  }
  private evalExpr(ts: Tok[], emBase: number, pctBase?: number): number | null {
    // terms joined by + and -, each a product of factors joined by * and /
    let total = 0, sign = 1, i = 0;
    const factor = (): number | null => {
      let unary = 1;
      while (i < ts.length && ts[i]!.t === "delim" && ((ts[i] as any).v === "+" || (ts[i] as any).v === "-")) {
        if ((ts[i] as any).v === "-") unary = -unary;
        i++;
      }
      const x = ts[i++];
      if (!x) return null;
      if (x.t === "num" && x.unit === "") return unary * x.n;
      const mc = evalMathConst(x);
      if (mc !== null) return unary * mc;
      if (x.t === "fn" && x.name === "") {
        const inner = this.evalExpr(parts(x.args), emBase, pctBase);
        return inner === null ? null : unary * inner;
      }
      const len = this.evalLen(x, emBase, pctBase);
      return len === null ? null : unary * len;
    };
    while (i < ts.length) {
      let p = factor();
      if (p === null) return null;
      while (i < ts.length && ts[i]!.t === "delim" && /^[*]$/.test((ts[i] as any).v) || (i < ts.length && ts[i]!.t === "slash")) {
        const op = ts[i]!.t === "slash" ? "/" : "*";
        i++;
        const q = factor();
        if (q === null) return null;
        p = op === "*" ? p * q : p / q;
      }
      total += sign * p;
      if (i >= ts.length) break;
      const op = ts[i]!;
      if (op.t === "delim" && (op.v === "+" || op.v === "-")) { sign = op.v === "-" ? -1 : 1; i++; }
      else if (op.t === "num" && op.n < 0) { sign = 1; }
      else return null;
    }
    return total;
  }

  /** Dimension-aware calc/min/max/clamp evaluator (CSS Values 4): tracks whether
   *  the expression produces a dimensionless <number> (dim 0, e.g. Tailwind v4's
   *  `calc(1.75 / 1.125)` line-height ratios) or a <length> in px (dim 1). */
  private evalDimToken(t: Tok, emBase: number, pctBase?: number): { v: number; dim: 0 | 1 } | null {
    if (t.t === "num") {
      const u = t.unit.toLowerCase();
      if (u === "") return { v: t.n, dim: 0 };
      if (u in ABS_UNIT) return { v: t.n * ABS_UNIT[u]!, dim: 1 };
      if (u === "em") return { v: t.n * emBase, dim: 1 };
      if (u === "rem") return { v: t.n * this.rootFontSize(), dim: 1 };
      if (u === "%" && pctBase !== undefined) return { v: (t.n / 100) * pctBase, dim: 1 };
      const vu = /^(s|l|d)?(vw|vh|vi|vb|vmin|vmax)$/.exec(u);
      if (vu) { const w = VIEWPORT.width / 100, h = VIEWPORT.height / 100; const k = vu[2]; return { v: t.n * (k === "vw" || k === "vi" ? w : k === "vh" || k === "vb" ? h : k === "vmin" ? Math.min(w, h) : Math.max(w, h)), dim: 1 }; }
      const cqu = /^(cqw|cqh|cqi|cqb|cqmin|cqmax)$/.exec(u);
      if (cqu) { const c = this.opts.containerSize?.() ?? { w: VIEWPORT.width, h: VIEWPORT.height }; const k = cqu[1]; return { v: (t.n / 100) * (k === "cqw" || k === "cqi" ? c.w : k === "cqh" || k === "cqb" ? c.h : k === "cqmin" ? Math.min(c.w, c.h) : Math.max(c.w, c.h)), dim: 1 }; }
      return null;
    }
    const mc = evalMathConst(t);
    if (mc !== null) return { v: mc, dim: 0 };
    if (t.t === "fn" && /^(calc|min|max|clamp|abs)$/i.test(t.name)) return this.evalDimCalc(t, emBase, pctBase);
    if (t.t === "fn" && t.name.toLowerCase() === "env") {
      const args = splitComma(t.args);
      if (args.length < 2) return { v: 0, dim: 1 };
      return this.evalDimExpr(parts(args[1]!), emBase, pctBase);
    }
    return null;
  }
  private evalDimCalc(t: Tok & { t: "fn" }, emBase: number, pctBase?: number): { v: number; dim: 0 | 1 } | null {
    const name = t.name.toLowerCase();
    if (name !== "calc") {
      const rawArgs = splitComma(t.args);
      if (name === "clamp" && rawArgs.length === 3) {
        const isNone = (ts: Tok[]) => ts.length === 1 && ts[0]!.t === "ident" && (ts[0] as any).v.toLowerCase() === "none";
        const a0 = parts(rawArgs[0]!), a1 = parts(rawArgs[1]!), a2 = parts(rawArgs[2]!);
        const mid = this.evalDimExpr(a1, emBase, pctBase);
        if (!mid) return null;
        const lo = isNone(a0) ? null : this.evalDimExpr(a0, emBase, pctBase);
        const hi = isNone(a2) ? null : this.evalDimExpr(a2, emBase, pctBase);
        if ((!isNone(a0) && !lo) || (!isNone(a2) && !hi)) return null;
        const present = [lo, mid, hi].filter((x): x is { v: number; dim: 0 | 1 } => x !== null);
        const dim: 0 | 1 = present.some((a) => a.dim === 1) ? 1 : 0;
        if (present.some((a) => a.dim !== dim && !(a.dim === 0 && Math.abs(a.v) <= 1e-12))) return null;
        return { v: Math.max(lo ? lo.v : -Infinity, Math.min(mid.v, hi ? hi.v : Infinity)), dim };
      }
      const args = rawArgs.map((a) => this.evalDimExpr(parts(a), emBase, pctBase));
      if (args.length === 0 || args.some((a) => a === null)) return null;
      const items = args as { v: number; dim: 0 | 1 }[];
      const dim = items[0]!.dim;
      if (items.some((a) => a.dim !== dim)) return null;
      const ns = items.map((a) => a.v);
      if (name === "abs" && ns.length === 1) return { v: Math.abs(ns[0]!), dim };
      if (name === "min") return { v: Math.min(...ns), dim };
      if (name === "max") return { v: Math.max(...ns), dim };
      return null;
    }
    return this.evalDimExpr(parts(t.args), emBase, pctBase);
  }
  private evalDimExpr(ts: Tok[], emBase: number, pctBase?: number): { v: number; dim: 0 | 1 } | null {
    let total = 0, totalDim: 0 | 1 | null = null, sign = 1, i = 0;
    const factor = (): { v: number; dim: 0 | 1 } | null => {
      let unary = 1;
      while (i < ts.length && ts[i]!.t === "delim" && ((ts[i] as any).v === "+" || (ts[i] as any).v === "-")) {
        if ((ts[i] as any).v === "-") unary = -unary;
        i++;
      }
      const x = ts[i++];
      if (!x) return null;
      if (x.t === "fn" && x.name === "") {
        const inner = this.evalDimExpr(parts(x.args), emBase, pctBase);
        return inner === null ? null : { v: unary * inner.v, dim: inner.dim };
      }
      const tok = this.evalDimToken(x, emBase, pctBase);
      return tok === null ? null : { v: unary * tok.v, dim: tok.dim };
    };
    while (i < ts.length) {
      let p = factor();
      if (p === null) return null;
      while ((i < ts.length && ts[i]!.t === "delim" && (ts[i] as any).v === "*") || (i < ts.length && ts[i]!.t === "slash")) {
        const op = ts[i]!.t === "slash" ? "/" : "*";
        i++;
        const q = factor();
        if (q === null) return null;
        const nextDim = op === "*" ? p.dim + q.dim : p.dim - q.dim;
        if (nextDim !== 0 && nextDim !== 1) return null;
        if (op === "/" && q.v === 0) return null;
        p = { v: op === "*" ? p.v * q.v : p.v / q.v, dim: nextDim };
      }
      if (totalDim === null) totalDim = p.dim;
      else if (totalDim !== p.dim) return null;
      total += sign * p.v;
      if (i >= ts.length) break;
      const op = ts[i]!;
      if (op.t === "delim" && (op.v === "+" || op.v === "-")) { sign = op.v === "-" ? -1 : 1; i++; }
      else if (op.t === "num" && op.n < 0) { sign = 1; }
      else return null;
    }
    if (totalDim === null) return null;
    return { v: total, dim: totalDim };
  }

  /** em, rem and absolute units in px, the rest as written (the resolver's absolutize).
   *  When `fluid.preserveFluid` is enabled and `font-size` is viewport-dependent (e.g. `clamp(12px, 4vw, 52px)`),
   *  `em`/`rem` (and unitless-based `lh`/`rlh`) expand symbolically to live viewport CSS expressions instead of freezing at one width. */
  absolutize(value: string, emBase: number, fluid?: { emFluid?: string | null; preserveFluid?: boolean }): string {
    if (!/\d(?:r?em|in|cm|mm|q|pt|pc|r?ex|r?ch|r?cap|r?ic|r?lh|cq(?:w|h|i|b|min|max))\b/i.test(value)) return value;
    const preserve = !!fluid?.preserveFluid;
    const emFluid = preserve ? (fluid!.emFluid !== undefined ? fluid!.emFluid : this.fluidFontSizeExpr()) : null;
    const remFluid = preserve && !this.opts.isRoot ? this.fluidRootFontSizeExpr() : null;
    return outsideQuotedAndUrls(value, (s) => replaceUnitsWithMathContext(s, (all, num, unit, inMath) => {
      const u = unit.toLowerCase(), n = parseFloat(num);
      if (u === "rem") {
        if (remFluid) return formatFluidScaled(n, remFluid, inMath);
        return fmt(n * this.rootFontSize()) + "px";
      }
      if (u === "em") {
        if (emFluid) return formatFluidScaled(n, emFluid, inMath);
        return fmt(n * emBase) + "px";
      }
      if (u in ABS_UNIT) return fmt(n * ABS_UNIT[u]!) + "px";
      if (u.startsWith("cq")) {
        const c = this.opts.containerSize?.() ?? { w: VIEWPORT.width, h: VIEWPORT.height };
        const base = u === "cqw" || u === "cqi" ? c.w : u === "cqh" || u === "cqb" ? c.h : u === "cqmin" ? Math.min(c.w, c.h) : Math.max(c.w, c.h);
        return fmt((n / 100) * base) + "px";
      }
      const laidOut = !this.inNoneTree();
      if (u === "lh") {
        if (emFluid) {
          const lhRaw = this.get("line-height");
          if (/^-?[\d.]+(e[+-]?\d+)?$/i.test(lhRaw)) return formatFluidScaled(n * parseFloat(lhRaw), emFluid, inMath);
        }
        const lh = this.resolved("line-height");
        if (/px$/.test(lh)) return fmt(n * probeUnit(parseFloat(lh), laidOut)) + "px";
      }
      if (u === "rlh" && this.opts.root) {
        if (remFluid) {
          const lhRaw = this.opts.root.get("line-height");
          if (/^-?[\d.]+(e[+-]?\d+)?$/i.test(lhRaw)) return formatFluidScaled(n * parseFloat(lhRaw), remFluid, inMath);
        }
        const lh = this.opts.root.resolved("line-height");
        if (/px$/.test(lh)) return fmt(n * probeUnit(parseFloat(lh), laidOut)) + "px";
      }
      if (u === "ch" || u === "ex") {
        const m = metricsOf ? metricsOf(this) : null;
        const per = u === "ch" ? m?.zero : m?.xHeight;
        if (per != null) return fmt(n * probeUnit(per * emBase, laidOut)) + "px";
      }
      this.opts.note("font-relative unit " + u + " left as written (" + all + ")");
      return all;
    }));
  }

  color(v: string, forColorProp = false): string {
    const toks = parts(tokenize(v));
    if (toks.length !== 1) return v;
    const t = toks[0]!;
    if (t.t === "ident") {
      const k = t.v.toLowerCase();
      if (k === "currentcolor") return forColorProp ? (this.parent ? this.parent.get("color") : initialOf("color")) : this.get("color");
      if (k === "transparent") return "rgba(0, 0, 0, 0)";
      if (SYSTEM_RGB[k]) return (SYSTEM_DARK[k] && this.usedDark() ? SYSTEM_DARK[k] : SYSTEM_RGB[k])!;
    }
    if (t.t === "fn" && /^(-internal-)?light-dark$/i.test(t.name)) {
      const args = splitComma(t.args);
      const a = (this.usedDark() ? args[1] : args[0]) ?? args[0];
      return a ? this.color(serListPlain(a), forColorProp) : v;
    }
    const c = colorOf(t);
    if (c) return rgbString(c[0], c[1], c[2], c[3]);
    return v;
  }

  private fromSpecified(prop: string, v: string): string {
    const fs = () => this.fontSize();
    switch (prop) {
      case "text-align": {
        if (v !== "-internal-center") return v;
        const inherited = this.parent?.get(prop) ?? "start";
        return inherited === "start" ? "center" : inherited;
      }
      case "font-weight": {
        const k = v.toLowerCase();
        if (k === "normal") return "400";
        if (k === "bold") return "700";
        const p = this.parent ? parseFloat(this.parent.get("font-weight")) : 400;
        if (k === "bolder") return String(p < 350 ? 400 : p < 550 ? 700 : p < 900 ? 900 : p);
        if (k === "lighter") return String(p < 100 ? p : p < 550 ? 100 : p < 750 ? 400 : 700);
        return fmtNum(parseFloat(v));
      }
      case "font-stretch": return STRETCH_KW[v.toLowerCase()] ?? v;
      case "line-height": {
        const k = v.toLowerCase();
        if (k === "normal") return "normal";
        if (/^-?[\d.]+(e[+-]?\d+)?$/i.test(k)) return fmtNum(parseFloat(k));
        if (/%$/.test(k)) return fmt((parseFloat(k) / 100) * fs()) + "px";
        const toks = parts(tokenize(v));
        if (toks.length === 1 && toks[0]!.t === "fn" && /^(calc|min|max|clamp)$/i.test(toks[0]!.name)) {
          const res = this.evalDimCalc(toks[0]!, fs(), fs());
          if (res !== null && Number.isFinite(res.v)) {
            const clamped = Math.max(0, res.v);
            return res.dim === 0 ? String(clamped) : fmt(clamped) + "px";
          }
        }
        return this.lengthPx(v, fs(), fs());
      }
      case "letter-spacing": return v.toLowerCase() === "normal" ? "normal" : this.lengthPx(v, fs());
      case "word-spacing": return v.toLowerCase() === "normal" ? "0px" : this.lengthPx(v, fs());
      case "text-indent": case "-webkit-text-stroke-width": case "outline-offset": {
        const k = v.toLowerCase();
        if (k === "thin") return "1px";
        if (k === "medium") return "3px";
        if (k === "thick") return "5px";
        return this.lengthPx(v, fs());
      }
      case "tab-size": return /^[\d.]+$/.test(v) ? v : this.lengthPx(v, fs());
      case "text-shadow": case "box-shadow": return this.shadows(v);
      case "font-family": case "font-style": case "content": case "quotes": return v;
      case "font-feature-settings": return featureSettings(v);
      case "font-variation-settings": return variationSettings(v);
      case "font-variant-numeric": case "font-variant-ligatures": case "font-variant-east-asian": return keywordOrder(prop, v);
      // -webkit-flex and -webkit-inline-flex are aliases Chrome computes as flex and inline-flex (the matched rule, the
      // node's style, keeps the prefixed word); -webkit-box stays a value of its own
      case "display": { const k = v.trim().toLowerCase(); return k === "-webkit-flex" ? "flex" : k === "-webkit-inline-flex" ? "inline-flex" : v; }
      case "opacity": case "fill-opacity": case "stroke-opacity": case "stop-opacity": {
        if (v.includes("(")) {
          const toks = parts(tokenize(v));
          if (toks.length === 1 && toks[0]!.t === "fn" && /^(calc|min|max|clamp|abs)$/i.test(toks[0]!.name)) {
            const res = this.evalDimCalc(toks[0]!, fs());
            if (res !== null && res.dim === 0 && Number.isFinite(res.v)) {
              return fmtNum(Math.max(0, Math.min(1, res.v)));
            }
          }
        }
        return v;
      }
      case "z-index": case "order": {
        if (v.includes("(")) {
          const toks = parts(tokenize(v));
          if (toks.length === 1 && toks[0]!.t === "fn" && /^(calc|min|max|clamp|abs)$/i.test(toks[0]!.name)) {
            const res = this.evalDimCalc(toks[0]!, fs());
            if (res !== null && res.dim === 0 && Number.isFinite(res.v)) {
              const n = Math.round(res.v);
              return String(Object.is(n, -0) ? 0 : n);
            }
          }
        }
        return v;
      }
    }
    // stroke-dasharray: a comma list, lengths in px (a bare number is px), as getComputedStyle writes it
    if (prop === "stroke-dasharray" && v !== "none") return v.trim().split(/[\s,]+/).filter(Boolean).map((t) => (/^-?[\d.]+(e[+-]?\d+)?$/i.test(t) ? fmtNum(parseFloat(t)) + "px" : t)).join(", ");
    if (CURRENTCOLOR_INITIAL.has(prop) && /^currentcolor$/i.test(v.trim())) return "currentcolor";
    if (COLOR_PROPS.has(prop)) {
      if (prop === "-webkit-text-fill-color" || prop === "-webkit-text-stroke-color" || prop === "caret-color" || prop === "text-emphasis-color" || prop === "outline-color"
        || /^border-.*-color$/.test(prop) || prop === "text-decoration-color" || prop === "column-rule-color" || prop === "background-color") {
        if (prop === "caret-color" && v === "auto") return this.get("color");
        return this.color(v);
      }
    // currentcolor is kept as the keyword (and inherited as it): each element reads it against its own color
    if ((prop === "fill" || prop === "stroke") && /^currentcolor$/i.test(v.trim())) return "currentcolor";
    if (prop === "fill" || prop === "stroke") return /^url\(/i.test(v) || v === "none" || /^context-/.test(v) ? v : this.color(v);
      return this.color(v, prop === "color");
    }
    return this.absolutize(v, fs());
  }

  fontSizeFrom(v: string): number {
    const k = v.toLowerCase().trim();
    const p = this.parentFontSize();
    if (k in FONT_KW) return FONT_KW[k]!;
    if (k === "larger") return p * 1.2;
    if (k === "smaller") return p / 1.2;
    if (k === "-webkit-xxx-large") return 48;
    const toks = parts(tokenize(v));
    if (toks.length === 1) {
      const n = this.evalLen(toks[0]!, p, p);
      if (n !== null && Number.isFinite(n)) return Math.max(0, n);
    }
    this.opts.note("font-size not computed here: " + v + " (the parent's size used)");
    return p;
  }

  private shadows(v: string): string {
    if (v.trim().toLowerCase() === "none") return "none";
    return splitComma(tokenize(v)).map((l) => {
      const ps = parts(l);
      let color = this.get("color"), inset = false;
      const lens: string[] = [];
      for (const t of ps) {
        if (t.t === "ident" && t.v.toLowerCase() === "inset") inset = true;
        else if (isColorTok(t)) color = this.color(serTok(t));
        else lens.push(this.lengthPx(serTok(t, { zeroPx: true }), this.fontSize()));
      }
      while (lens.length < (/box/.test(v) ? 4 : 3)) lens.push("0px");
      return [color, ...lens, inset ? "inset" : ""].filter(Boolean).join(" ");
    }).join(", ");
  }
}

const VIEWPORT_UNIT_RE = /(?<![\w.-])(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(?:s|l|d)?(?:vw|vh|vi|vb|vmin|vmax)\b/i;
const WIDTH_VIEWPORT_UNIT_RE = /(?<![\w.-])(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(?:s|l|d)?(?:vw|vi|vmin|vmax)\b/i;
const CSS_MATH_FN_RE = /^(?:calc|min|max|clamp|abs|round|mod|rem|sign|sin|cos|tan|asin|acos|atan|atan2|pow|sqrt|hypot|log|exp)$/i;
const UNIT_TOK_RE = /(?<![\w.-])(-?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(rem|em|in|cm|mm|q|pt|pc|rex|ex|rch|ch|rcap|cap|ric|ic|rlh|lh|cqw|cqh|cqi|cqb|cqmin|cqmax)\b/iy;

function isBalancedSingleMathFn(expr: string): boolean {
  const m = /^(calc|min|max|clamp|abs)\(/i.exec(expr);
  if (!m) return false;
  let d = 0;
  for (let i = m[0].length - 1; i < expr.length; i++) {
    const ch = expr[i];
    if (ch === "(") d++;
    else if (ch === ")") {
      d--;
      if (d === 0) return i === expr.length - 1;
    }
  }
  return false;
}

function unwrapFluidAtom(expr: string): string {
  const s = expr.trim();
  if (/^calc\(/i.test(s) && isBalancedSingleMathFn(s)) {
    return "(" + s.slice(5, -1).trim() + ")";
  }
  if (isBalancedSingleMathFn(s)) return s;
  if (/^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(?:s|l|d)?(?:vw|vh|vi|vb|vmin|vmax)$/i.test(s)) return s;
  return "(" + s + ")";
}

function formatFluidScaled(n: number, expr: string, insideMathFn: boolean): string {
  if (!Number.isFinite(n) || Math.abs(n) <= 1e-12) return "0px";
  const s = expr.trim();
  const atom = unwrapFluidAtom(s);
  if (insideMathFn) {
    if (Math.abs(n - 1) <= 1e-12) return atom;
    return `(${fmt(n)} * ${atom})`;
  }
  if (Math.abs(n - 1) <= 1e-12 && isBalancedSingleMathFn(s)) return s;
  return `calc(${fmt(n)} * ${atom})`;
}

/** Walk a quote/url-free CSS slice tracking whether each unit token sits inside a CSS math function (`calc`/`min`/`max`/`clamp`). */
function replaceUnitsWithMathContext(
  s: string,
  replaceFn: (all: string, num: string, unit: string, inMath: boolean) => string,
): string {
  const mathStack: boolean[] = [];
  let out = "";
  let i = 0;
  while (i < s.length) {
    const ch = s[i]!;
    if (ch === "(") {
      let j = i - 1;
      while (j >= 0 && /[a-z0-9_-]/i.test(s[j]!)) j--;
      const fnName = s.slice(j + 1, i);
      const parentInMath = mathStack.length > 0 && mathStack[mathStack.length - 1]!;
      mathStack.push(fnName ? CSS_MATH_FN_RE.test(fnName) : parentInMath);
      out += ch;
      i++;
      continue;
    }
    if (ch === ")") {
      if (mathStack.length > 0) mathStack.pop();
      out += ch;
      i++;
      continue;
    }
    if ((ch >= "0" && ch <= "9") || ch === "." || ch === "-") {
      UNIT_TOK_RE.lastIndex = i;
      const m = UNIT_TOK_RE.exec(s);
      if (m) {
        const inMath = mathStack.length > 0 && mathStack[mathStack.length - 1]!;
        out += replaceFn(m[0]!, m[1]!, m[2]!, inMath);
        i += m[0]!.length;
        continue;
      }
    }
    out += ch;
    i++;
  }
  return out;
}

function evalMathConst(t: Tok): number | null {
  if (t.t !== "ident") return null;
  switch (t.v.toLowerCase()) {
    case "infinity": return Infinity;
    case "-infinity": return -Infinity;
    case "pi": return Math.PI;
    case "e": return Math.E;
    default: return null;
  }
}

function serListPlain(toks: Tok[]): string {
  return toks.map((t) => serTok(t)).join("");
}
function outsideQuotedAndUrls(s: string, fn: (x: string) => string): string {
  let out = "", at = 0;
  const re = /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|url\([^)]*\)/gi;
  for (let m = re.exec(s); m; m = re.exec(s)) { out += fn(s.slice(at, m.index)) + m[0]; at = m.index + m[0].length; }
  return out + fn(s.slice(at));
}
export { NAMED };
