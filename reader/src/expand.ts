// A declaration as Chrome's longhands, each in Chrome's serialisation of the specified value: what the Chrome
// resolver's expand() reads from CSSOM (a scratch element's style). [] when Chrome would reject the declaration.
import { markLineNames, substituted, validAutoTracks, validTemplateTracks } from "./grid.ts";
import INITIAL_VALUES from "./initial.json" with { type: "json" };
import KEYWORDS from "./keywords.json" with { type: "json" };
const NONNEG: Record<string, Set<string>> = Object.fromEntries(Object.entries((KEYWORDS as unknown as { nonNegative: { props: Record<string, string[]> } }).nonNegative.props).map(([k, v]) => [k, new Set(v)]));
import ALIASES from "./aliases.json" with { type: "json" };
const ALIAS: Record<string, string> = (ALIASES as { aliases: Record<string, string> }).aliases;
import { type Tok, colorOf, fmtInt, fmtNum, isColorTok, parts, ser, serColor, serFamilies, serList, serTok, splitComma, tokenize, trimWs } from "./values.ts";

const WIDE = /^(inherit|initial|unset|revert|revert-layer)$/i;
const SIDES = ["top", "right", "bottom", "left"];
const box = (p: string) => SIDES.map((s) => p.replace("*", s));

/** Longhands of each shorthand, in Chrome's order. */
export const SHORTHANDS: Record<string, string[]> = {
  margin: box("margin-*"),
  padding: box("padding-*"),
  inset: ["top", "right", "bottom", "left"],
  "border-width": box("border-*-width"),
  "border-style": box("border-*-style"),
  "border-color": box("border-*-color"),
  "border-radius": ["border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius"],
  "border-image": ["border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat"],
  border: [...box("border-*-width"), ...box("border-*-style"), ...box("border-*-color"), "border-image-source", "border-image-slice", "border-image-width", "border-image-outset", "border-image-repeat"],
  "border-top": ["border-top-width", "border-top-style", "border-top-color"],
  "border-right": ["border-right-width", "border-right-style", "border-right-color"],
  "border-bottom": ["border-bottom-width", "border-bottom-style", "border-bottom-color"],
  "border-left": ["border-left-width", "border-left-style", "border-left-color"],
  "border-block-start": ["border-block-start-width", "border-block-start-style", "border-block-start-color"],
  "border-block-end": ["border-block-end-width", "border-block-end-style", "border-block-end-color"],
  "border-inline-start": ["border-inline-start-width", "border-inline-start-style", "border-inline-start-color"],
  "border-inline-end": ["border-inline-end-width", "border-inline-end-style", "border-inline-end-color"],
  "border-block": ["border-block-start-width", "border-block-end-width", "border-block-start-style", "border-block-end-style", "border-block-start-color", "border-block-end-color"],
  "border-inline": ["border-inline-start-width", "border-inline-end-width", "border-inline-start-style", "border-inline-end-style", "border-inline-start-color", "border-inline-end-color"],
  "border-block-width": ["border-block-start-width", "border-block-end-width"],
  "border-inline-width": ["border-inline-start-width", "border-inline-end-width"],
  "border-block-style": ["border-block-start-style", "border-block-end-style"],
  "border-inline-style": ["border-inline-start-style", "border-inline-end-style"],
  "border-block-color": ["border-block-start-color", "border-block-end-color"],
  "border-inline-color": ["border-inline-start-color", "border-inline-end-color"],
  "margin-block": ["margin-block-start", "margin-block-end"],
  "margin-inline": ["margin-inline-start", "margin-inline-end"],
  "padding-block": ["padding-block-start", "padding-block-end"],
  "padding-inline": ["padding-inline-start", "padding-inline-end"],
  "inset-block": ["inset-block-start", "inset-block-end"],
  "inset-inline": ["inset-inline-start", "inset-inline-end"],
  "scroll-margin": box("scroll-margin-*"),
  "scroll-padding": box("scroll-padding-*"),
  "scroll-margin-block": ["scroll-margin-block-start", "scroll-margin-block-end"],
  "scroll-margin-inline": ["scroll-margin-inline-start", "scroll-margin-inline-end"],
  "scroll-padding-block": ["scroll-padding-block-start", "scroll-padding-block-end"],
  "scroll-padding-inline": ["scroll-padding-inline-start", "scroll-padding-inline-end"],
  outline: ["outline-color", "outline-style", "outline-width"],
  flex: ["flex-grow", "flex-shrink", "flex-basis"],
  "flex-flow": ["flex-direction", "flex-wrap"],
  gap: ["row-gap", "column-gap"],
  "grid-gap": ["row-gap", "column-gap"],
  overflow: ["overflow-x", "overflow-y"],
  "place-items": ["align-items", "justify-items"],
  "place-content": ["align-content", "justify-content"],
  "place-self": ["align-self", "justify-self"],
  "grid-row": ["grid-row-start", "grid-row-end"],
  "grid-column": ["grid-column-start", "grid-column-end"],
  "grid-area": ["grid-row-start", "grid-column-start", "grid-row-end", "grid-column-end"],
  background: ["background-image", "background-position-x", "background-position-y", "background-size", "background-repeat", "background-attachment", "background-origin", "background-clip", "background-color"],
  "background-position": ["background-position-x", "background-position-y"],
  "text-decoration": ["text-decoration-line", "text-decoration-thickness", "text-decoration-style", "text-decoration-color"],
  "text-wrap": ["text-wrap-mode", "text-wrap-style"],
  "white-space": ["white-space-collapse", "text-wrap-mode"],
  "list-style": ["list-style-position", "list-style-image", "list-style-type"],
  "font-synthesis": ["font-synthesis-weight", "font-synthesis-style", "font-synthesis-small-caps"],
  "word-wrap": ["overflow-wrap"],
  "border-spacing": ["-webkit-border-horizontal-spacing", "-webkit-border-vertical-spacing"],
  "contain-intrinsic-size": ["contain-intrinsic-width", "contain-intrinsic-height"],
  "text-emphasis": ["text-emphasis-style", "text-emphasis-color"],
  "column-rule": ["column-rule-width", "column-rule-style", "column-rule-color"],
  columns: ["column-width", "column-count", "column-height", "column-wrap"],
  transition: ["transition-behavior", "transition-duration", "transition-timing-function", "transition-delay", "transition-property"],
  animation: ["animation-duration", "animation-timing-function", "animation-delay", "animation-iteration-count", "animation-direction", "animation-fill-mode",
    "animation-play-state", "animation-name", "animation-timeline", "animation-range-start", "animation-range-end"],
  "animation-range": ["animation-range-start", "animation-range-end"],
  mask: ["mask-image", "-webkit-mask-position-x", "-webkit-mask-position-y", "mask-size", "mask-repeat", "mask-origin", "mask-clip", "mask-composite", "mask-mode"],
  "mask-position": ["-webkit-mask-position-x", "-webkit-mask-position-y"],
  "-webkit-text-stroke": ["-webkit-text-stroke-width", "-webkit-text-stroke-color"],
  "grid-template": ["grid-template-rows", "grid-template-columns", "grid-template-areas"],
  grid: ["grid-template-columns", "grid-template-rows", "grid-template-areas", "grid-auto-flow", "grid-auto-columns", "grid-auto-rows"],
  "font-variant": ["font-variant-ligatures", "font-variant-numeric", "font-variant-east-asian", "font-variant-caps", "font-variant-alternates", "font-variant-position", "font-variant-emoji"],
  "overscroll-behavior": ["overscroll-behavior-x", "overscroll-behavior-y"],
  container: ["container-name", "container-type"],
  marker: ["marker-start", "marker-mid", "marker-end"],
  font: ["font-style", "font-variant-ligatures", "font-variant-caps", "font-variant-numeric", "font-variant-east-asian", "font-variant-alternates", "font-variant-position", "font-variant-emoji", "font-weight", "font-stretch", "font-size", "line-height", "font-family", "font-optical-sizing", "font-size-adjust", "font-kerning", "font-feature-settings", "font-variation-settings", "font-language-override"],
};

// ------------------------------------------------------------------------------------------- longhand grammar
const LENGTHY = new Set([
  "width", "height", "min-width", "min-height", "max-width", "max-height", "inline-size", "block-size", "min-inline-size", "min-block-size", "max-inline-size", "max-block-size",
  ...box("margin-*"), ...box("padding-*"), "top", "right", "bottom", "left",
  "margin-block-start", "margin-block-end", "margin-inline-start", "margin-inline-end", "padding-block-start", "padding-block-end", "padding-inline-start", "padding-inline-end",
  "inset-block-start", "inset-block-end", "inset-inline-start", "inset-inline-end",
  "flex-basis", "row-gap", "column-gap", "letter-spacing", "word-spacing", "text-indent", "font-size", "outline-width", "outline-offset",
  ...box("border-*-width"), "border-block-start-width", "border-block-end-width", "border-inline-start-width", "border-inline-end-width",
  "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius", "border-bottom-left-radius",
  "background-size", "background-position-x", "background-position-y", "-webkit-border-horizontal-spacing", "-webkit-border-vertical-spacing",
  "column-width", "column-rule-width", "perspective", "vertical-align", "translate", "transform", "grid-template-columns", "grid-template-rows", "grid-auto-columns",
  "grid-auto-rows", "text-underline-offset", "text-decoration-thickness", "shape-margin", "scroll-margin-top", "scroll-margin-right", "scroll-margin-bottom", "scroll-margin-left",
  "scroll-padding-top", "scroll-padding-right", "scroll-padding-bottom", "scroll-padding-left", "contain-intrinsic-width", "contain-intrinsic-height", "mask-size", "mask-position",
  "transform-origin", "perspective-origin", "object-position", "offset-distance", "stroke-width", "stroke-dashoffset", "cx", "cy", "r", "rx", "ry", "x", "y",
]);
const COLORISH = new Set(["color", "background-color", ...box("border-*-color"), "border-block-start-color", "border-block-end-color", "border-inline-start-color", "border-inline-end-color",
  "outline-color", "text-decoration-color", "caret-color", "column-rule-color", "accent-color", "-webkit-text-fill-color", "-webkit-text-stroke-color", "text-emphasis-color",
  "flood-color", "lighting-color", "stop-color", "-webkit-tap-highlight-color"]);
const KEEP_CASE = new Set(["grid-template-areas", "animation-name", "view-transition-name", "counter-reset", "counter-increment", "counter-set", "font-feature-settings", "font-variation-settings",
  "quotes", "content", "will-change", "transition-property", "container-name", "anchor-name", "position-anchor"]);

/** Properties whose numbers are <integer>s: written in full, clamped to the int range (not as 1e+06). */
const INTEGER_PROPS = new Set(["z-index", "order", "column-count", "grid-row-start", "grid-row-end", "grid-column-start", "grid-column-end", "-webkit-line-clamp", "orphans", "widows",
  "counter-increment", "counter-reset", "counter-set", "-webkit-box-ordinal-group", "math-depth", "initial-letter", "line-clamp"]);

// ------------------------------------------------------------------------------------------- keyword grammar
type KwMap = Record<string, 1 | string>;
const KW = KEYWORDS as unknown as { all: string[]; customIdent: string[]; props: Record<string, { one: KwMap; two?: KwMap; three?: KwMap }> };
const CUSTOM_IDENT = new Set(KW.customIdent);
const KNOWN_KEYWORD = new Set(KW.all);
const WORD = /^-?[a-z][a-z0-9-]*$/;
/** A value made of keywords only, checked against the keywords Chrome takes for the property and written its way:
 * the value (maybe shortened: flex-wrap "wrap balance" is "balance"), null when Chrome rejects it, undefined when the
 * value is not keywords only, the property takes any identifier, or the table doesn't cover the combination. */
export function keywordValue(prop: string, value: string): string | null | undefined {
  const t = KW.props[prop];
  if (!t || CUSTOM_IDENT.has(prop)) return undefined;
  const words = value.trim().split(/\s+/);
  if (!words.every((w) => WORD.test(w)) || words.some((w) => WIDE.test(w))) return undefined;
  if (words.some((w) => !KNOWN_KEYWORD.has(w))) return null; // not a CSS keyword at all
  const pick = (m: KwMap | undefined, k: string) => (m && m[k] !== undefined ? (m[k] === 1 ? k : (m[k] as string)) : undefined);
  if (words.length === 1) return pick(t.one, words[0]!) ?? null;
  const key = words.join(" ");
  const table = words.length === 2 ? t.two : words.length === 3 ? t.three : undefined;
  const hit = pick(table, key);
  if (hit !== undefined) return hit;
  // display takes keywords only, and its tables list every value Chrome takes (no grid-lanes in Chrome 156)
  if (prop === "display") return null;
  const covered = table !== undefined && words.every((w) => t.one[w] !== undefined) && new Set(words).size === words.length;
  return covered ? null : undefined;
}

/** One longhand's value as Chrome writes it, or null when Chrome rejects it (the few checks made here). */
export function serLonghand(prop: string, toks: Tok[]): string | null {
  const ps = parts(toks);
  if (!ps.length) return null;
  // a negative number, dimension or percentage where Chrome takes none (keywords.json nonNegative); calc() is clamped at use
  const neg = NONNEG[prop];
  if (neg && !substituted(toks) && ps.some((t) => t.t === "num" && t.n < 0 && (t.unit === "" ? neg.has("-1") : t.unit === "%" ? neg.has("-1%") : neg.has("-1px")))) return null;
  if (ps.length === 1 && ps[0]!.t === "ident" && WIDE.test(ps[0]!.v)) return ps[0]!.v.toLowerCase();
  // the grid track grammars (grid.ts): Chrome drops a list that fails them
  if (/^grid-template-(columns|rows)$/.test(prop)) {
    if (!substituted(toks) && !validTemplateTracks(ps)) return null;
    return serList(markLineNames(toks), { zeroPx: true });
  }
  if (/^grid-auto-(columns|rows)$/.test(prop) && !substituted(toks) && !validAutoTracks(ps)) return null;
  if (INTEGER_PROPS.has(prop)) {
    if (ps.some((t) => t.t === "num" && (t.unit !== "" || !/^[+-]?\d+$/.test(t.raw)))) return null;
    if (!substituted(toks)) {
      const isIdent = (t: Tok, re: RegExp) => t.t === "ident" && re.test(t.v);
      // a grid line: Chrome writes span, then the integer, then the name ("u 1" is "1 u"); span goes first or last
      if (/^grid-(row|column)-(start|end)$/.test(prop) && ps.length > 1) {
        const span = ps.filter((t) => isIdent(t, /^span$/i)), n = ps.filter((t) => t.t === "num"), name = ps.filter((t) => isIdent(t, /^(?!span$)/i));
        if (span.length + n.length + name.length === ps.length && span.length <= 1 && n.length <= 1 && name.length <= 1) {
          if (span.length && ps[0] !== span[0] && ps[ps.length - 1] !== span[0]) return null;
          return [span.length ? "span" : "", n.length ? fmtInt((n[0] as Tok & { t: "num" }).n) : "", name.length ? serTok(name[0]!, { keepCase: true }) : ""].filter(Boolean).join(" ");
        }
      }
      // a counter with no integer gets the default: 0 to reset and set, 1 to increment (reversed() is not in Chrome 156)
      if (/^counter-(reset|increment|set)$/.test(prop) && !(ps.length === 1 && isIdent(ps[0]!, /^none$/i))) {
        if (ps.some((t) => t.t !== "ident" && t.t !== "num") || ps[0]!.t !== "ident") return null;
        const out: string[] = [];
        for (let i = 0; i < ps.length; i++) {
          const t = ps[i]!;
          if (t.t !== "ident") return null;
          const next = ps[i + 1];
          out.push(serTok(t, { keepCase: true }), next?.t === "num" ? fmtInt(next.n) : prop === "counter-increment" ? "1" : "0");
          if (next?.t === "num") i++;
        }
        return out.join(" ");
      }
    }
    return ps.map((t) => (t.t === "num" ? fmtInt(t.n) : serTok(t, { keepCase: t.t === "ident" && !/^(auto|span|none)$/i.test(t.v) }))).join(" ");
  }
  if (prop === "font-family") return serFamilies(toks);
  // keywords only, one of them for text-overflow (Chrome 156 takes no <string>)
  if ((prop === "text-overflow" || prop === "display") && !substituted(toks) && (ps.some((t) => t.t !== "ident") || (prop === "text-overflow" && ps.length > 1))) return null;
  if (prop === "aspect-ratio") return serAspect(ps);
  if (prop === "box-shadow" || prop === "text-shadow") return splitComma(toks).map((l) => serShadow(l)).join(", ");
  if (prop === "filter" || prop === "backdrop-filter") return ps.map((t) => (t.t === "fn" && t.name.toLowerCase() === "drop-shadow" ? "drop-shadow(" + serShadow(t.args) + ")" : serTok(t, { zeroPx: true }))).join(" ");
  if (/^(background-image|mask-image|-webkit-mask-image|border-image-source|list-style-image)$/.test(prop)) return splitComma(toks).map((l) => l.map((t) => serImage(t)).join(" ")).join(", ");
  if (COLORISH.has(prop) || prop === "fill" || prop === "stroke") {
    if (ps.length === 1 && (isColorTok(ps[0]!) || prop === "fill" || prop === "stroke")) return ps[0]!.t === "url" ? serList(toks) : serColor(ps[0]!);
    return serList(toks);
  }
  if (prop === "display") return serDisplay(ps);
  if (/^border-(top|bottom)-(left|right)-radius$/.test(prop)) {
    const v = ps.map((t) => serTok(t, { zeroPx: true }));
    return v.length === 2 && v[0] === v[1] ? v[0]! : v.join(" ");
  }
  if (prop === "background-position-x" || prop === "background-position-y") return serList(toks, { zeroPx: true });
  return serList(toks, { zeroPx: LENGTHY.has(prop), keepCase: KEEP_CASE.has(prop) });
}

function serAspect(ps: Tok[]): string | null {
  const words: string[] = [];
  const nums: string[] = [];
  let slash = false;
  for (const t of ps) {
    if (t.t === "ident" && t.v.toLowerCase() === "auto") words.push("auto");
    else if (t.t === "num" && t.unit === "") nums.push(fmtNum(t.n));
    else if (t.t === "slash") slash = true;
    else return null;
  }
  if (!nums.length) return words.length ? "auto" : null;
  const ratio = nums[0] + " / " + (slash && nums[1] !== undefined ? nums[1] : "1");
  return words.length ? "auto " + ratio : ratio;
}

/** A shadow: Chrome writes the colour first, then the lengths, then inset. */
function serShadow(toks: Tok[]): string {
  const ps = parts(toks);
  if (ps.length === 1 && ps[0]!.t === "ident" && ps[0]!.v.toLowerCase() === "none") return "none";
  let color: string | null = null, inset = false;
  const lens: string[] = [];
  for (const t of ps) {
    if (t.t === "ident" && t.v.toLowerCase() === "inset") inset = true;
    else if (isColorTok(t)) color = serColor(t);
    else lens.push(serTok(t, { zeroPx: true }));
  }
  return [color, ...lens, inset ? "inset" : null].filter(Boolean).join(" ");
}

/** An image: gradients as Chrome writes them (the default direction dropped, the angle before the colour space). */
function serImage(t: Tok): string {
  if (t.t !== "fn" || !/gradient$/i.test(t.name)) return serTok(t);
  const name = t.name.toLowerCase();
  const items = splitComma(t.args);
  const first = parts(items[0] ?? []);
  const isStop = first.length > 0 && isColorTok(first[0]!);
  const head: string[] = [];
  let rest = items;
  if (!isStop && /linear-gradient$/.test(name)) {
    rest = items.slice(1);
    let angle: string | null = null, to: string[] = [], space: string[] = [];
    for (let k = 0; k < first.length; k++) {
      const x = first[k]!;
      if (x.t === "ident" && x.v.toLowerCase() === "in") {
        let j = k + 1;
        while (j < first.length && first[j]!.t === "ident" && !/^to$/i.test((first[j] as any).v)) space.push(serTok(first[j++]!));
        k = j - 1;
        continue;
      }
      if (x.t === "ident" && x.v.toLowerCase() === "to") { to = []; let j = k + 1; while (j < first.length && first[j]!.t === "ident" && !/^in$/i.test((first[j] as any).v)) to.push(serTok(first[j++]!)); k = j - 1; continue; }
      if (x.t === "num") angle = serTok(x);
    }
    if (to.length === 2 && /^(top|bottom)$/.test(to[0]!) && /^(left|right)$/.test(to[1]!)) to.reverse();
    const dir = to.length ? "to " + to.join(" ") : angle;
    const deflt = !dir || dir === "180deg" || dir === "to bottom";
    if (!deflt) head.push(dir!);
    if (space.length) head.push("in " + space.join(" "));
  } else if (!isStop) {
    rest = items.slice(1);
    // radial/conic: Chrome drops the defaults (ellipse, farthest-corner, at center)
    const w = first.map((x) => serTok(x, { zeroPx: true }));
    const at = w.indexOf("at"), inn = w.indexOf("in");
    const shape = w.slice(0, at >= 0 ? at : inn >= 0 ? inn : w.length);
    let pos = at >= 0 ? w.slice(at + 1, inn > at ? inn : w.length) : [];
    const space = inn >= 0 ? w.slice(inn) : [];
    const sizes = shape.filter((x) => x !== "ellipse" && x !== "farthest-corner");
    const sh = /radial/.test(name) ? (shape.includes("circle") ? sizes : sizes.length ? sizes : []) : shape;
    if (pos.join(" ") === "50% 50%" || pos.join(" ") === "center" || pos.join(" ") === "center center") pos = [];
    head.push([...sh, ...(pos.length ? ["at", ...pos] : []), ...space].join(" "));
  }
  // a stop with two positions is two stops of one colour, as Chrome computes it
  const position = /conic-gradient$/.test(name) ? { zeroDeg: true } : { zeroPx: true };
  const stops = rest.flatMap((l) => {
    const ps = parts(l);
    const c = ps.find((x) => isColorTok(x)), pos = ps.filter((x) => !isColorTok(x)).map((x) => serTok(x, position));
    if (c && pos.length === 2) return pos.map((p) => serColor(c) + " " + p);
    return [ps.map((x) => (isColorTok(x) ? serColor(x) : serTok(x, position))).join(" ")];
  });
  return name + "(" + [head.filter(Boolean).join(" "), ...stops].filter((s) => s !== "").join(", ") + ")";
}

function serDisplay(ps: Tok[]): string {
  const w = ps.map((t) => serTok(t));
  const s = w.join(" ");
  const two: Record<string, string> = {
    "block flow": "block", "inline flow": "inline", "inline flow-root": "inline-block", "block flex": "flex", "inline flex": "inline-flex", "block grid": "grid",
    "inline grid": "inline-grid", "block flow-root": "flow-root", "block table": "table", "inline table": "inline-table", "block flow list-item": "list-item",
    "list-item block": "list-item", "list-item flow": "list-item", "flow list-item": "list-item", "block list-item": "list-item",
  };
  return two[s] ?? s;
}

// ------------------------------------------------------------------------------------------- shorthands
const INITIAL: Record<string, string> = {
  "flex-direction": "row", "flex-wrap": "nowrap", "border-image-source": "none", "border-image-slice": "100%", "border-image-width": "1",
  "border-image-outset": "0", "border-image-repeat": "stretch", "grid-row-end": "auto", "grid-column-end": "auto", "grid-row-start": "auto", "grid-column-start": "auto",
};
const BORDER_STYLES = new Set(["none", "hidden", "dotted", "dashed", "solid", "double", "groove", "ridge", "inset", "outset"]);
const isWidth = (t: Tok) => (t.t === "num" && (t.unit !== "" || t.n === 0) && t.unit !== "%") || (t.t === "ident" && /^(thin|medium|thick)$/i.test(t.v)) || (t.t === "fn" && /^(calc|min|max|clamp)$/i.test(t.name));
const isStyle = (t: Tok) => t.t === "ident" && BORDER_STYLES.has(t.v.toLowerCase());

/** Four box values from one to four. */
function four(ps: Tok[]): Tok[] | null {
  if (ps.length < 1 || ps.length > 4) return null;
  const [a, b = a, c = a, d = b] = ps;
  return [a!, b!, c!, d!];
}

/** Values only the browser's own sheet may write (Chrome rejects them from an author). */
const UA_ONLY = /-internal-|\bmatch-parent\b/i;

const EXPAND_CACHE = new Map<string, [string, string][]>();
const EXPAND_CACHE_MAX = 50000;

export function expand(name: string, value: string, opts: { ua?: boolean } = {}): [string, string][] {
  const ua = !!opts.ua;
  const cacheKey = (ua ? "1:" : "0:") + name + "\0" + value;
  const cached = EXPAND_CACHE.get(cacheKey);
  if (cached !== undefined) return cached;
  const lower = name.toLowerCase();
  const prop = ALIAS[lower] ?? lower;
  let result: [string, string][];
  if ((!ua && UA_ONLY.test(value)) || /\bmatch-parent\b/i.test(value)) {
    result = [];
  } else {
    const got = expandRaw(prop, value);
    if (ua) {
      result = got;
    } else {
      const out: [string, string][] = [];
      let valid = true;
      for (const [lh, v] of got) {
        const k = keywordValue(lh, v);
        if (k === null) { valid = false; break; }
        out.push([lh, k === undefined ? v : k]);
      }
      result = valid ? out : [];
    }
  }
  if (EXPAND_CACHE.size >= EXPAND_CACHE_MAX) EXPAND_CACHE.clear();
  EXPAND_CACHE.set(cacheKey, result);
  return result;
}

function expandRaw(name: string, value: string): [string, string][] {
  const toks = tokenize(value);
  const ps = parts(toks);
  const longs = SHORTHANDS[name];
  if (!longs) {
    if (!ps.length || !(name in INITIAL_VALUES || EXTRA_LONGHANDS.has(name) || name.startsWith("--"))) return [];
    if (/^(border-(top|right|bottom|left|block-start|block-end|inline-start|inline-end)|outline|column-rule)-width$/.test(name) && ps.some((t) => t.t === "num" && t.unit === "%")) return [];
    if (name === "background-size") {
      const v = splitComma(toks).map((l) => { const q = parts(l); const s = q.map((x) => serTok(x, { zeroPx: true })); return s.length === 1 && !/^(cover|contain|auto)$/.test(s[0]!) ? s[0] + " auto" : s.join(" "); });
      return [[name, v.join(", ")]];
    }
    if ((name === "clip-path" || name === "shape-outside") && ps.some((t) => t.t === "fn" && /^(inset|polygon|circle|ellipse)$/i.test(t.name))) {
      const w = ps.map((t) => (t.t === "fn" && /^inset$/i.test(t.name) ? serInset(t) : t.t === "fn" && /^(polygon|circle|ellipse)$/i.test(t.name) ? serShape(t) : serTok(t, { zeroPx: true })));
      // clip-path's default reference box goes unwritten, as Chrome serializes it
      return [[name, (name === "clip-path" && w.length > 1 ? w.filter((x) => x.toLowerCase() !== "border-box") : w).join(" ")]];
    }
    // font-feature-settings as Chrome's CSSOM writes it: each tag in the author's order, its value left out when 1
    // (or on), off as 0 ("tnum" 1, "lnum" on is "tnum", "lnum")
    if (name === "font-feature-settings" && ps.some((t) => t.t === "str")) {
      const items = splitComma(toks).map((l) => {
        const q = parts(l);
        if (!q.length || q[0]!.t !== "str" || q.length > 2) return null;
        const tag = serTok(q[0]!);
        const v = q[1];
        if (!v) return tag;
        if (v.t === "ident" && /^on$/i.test(v.v)) return tag;
        if (v.t === "ident" && /^off$/i.test(v.v)) return tag + " 0";
        if (v.t === "num" && v.unit === "") return v.n === 1 ? tag : tag + " " + fmtNum(v.n);
        return null;
      });
      if (items.some((x) => x === null)) return [];
      return [[name, items.join(", ")]];
    }
    // clip: rect() with its four edges comma-separated, lengths in px (Chrome's CSSOM)
    if (name === "clip" && ps.length === 1 && ps[0]!.t === "fn" && /^rect$/i.test(ps[0]!.name)) {
      const e = splitComma((ps[0] as any).args).length === 4 ? splitComma((ps[0] as any).args).map((l: Tok[]) => parts(l)[0]!) : parts((ps[0] as any).args);
      if (e.length !== 4) return [];
      return [[name, "rect(" + e.map((t: Tok) => serTok(t, { zeroPx: true })).join(", ") + ")"]];
    }
    if (name === "color-scheme") { const w = ps.map((t) => serTok(t)); const only = w.includes("only"); return [[name, [...w.filter((x) => x !== "only"), ...(only ? ["only"] : [])].join(" ")]]; }
    const v = serLonghand(name, toks);
    return v === null ? [] : [[name, v]];
  }
  if (ps.length === 1 && ps[0]!.t === "ident" && WIDE.test(ps[0]!.v)) return longs.map((l) => [l, ps[0]!.v.toLowerCase()]);
  const z = (t: Tok) => serTok(t, { zeroPx: true });
  const out = (vals: (string | null)[]): [string, string][] => (vals.some((v) => v === null) ? [] : longs.map((l, k) => [l, vals[k]!]));
  switch (name) {
    case "margin": case "padding": case "inset": case "border-width": case "scroll-margin": case "scroll-padding": {
      if (name === "border-width" && ps.some((t) => (t.t === "num" && (t.unit === "%" || (t.unit === "" && t.n !== 0))) || (t.t === "ident" && !/^(thin|medium|thick)$/i.test(t.v)))) return [];
      const f = four(ps);
      return f ? out(f.map(z)) : [];
    }
    case "border-style": case "border-color": {
      const f = four(ps);
      return f ? out(f.map((t) => (name === "border-color" ? serColor(t) : serTok(t)))) : [];
    }
    case "border-radius": {
      const sl = ps.findIndex((t) => t.t === "slash");
      const h = four(sl >= 0 ? ps.slice(0, sl) : ps), v = sl >= 0 ? four(ps.slice(sl + 1)) : h;
      if (!h || !v) return [];
      return out(h.map((t, k) => { const a = z(t), b = z(v[k]!); return a === b ? a : a + " " + b; }));
    }
    case "margin-block": case "margin-inline": case "padding-block": case "padding-inline": case "inset-block": case "inset-inline":
    case "border-block-width": case "border-inline-width": case "gap": case "grid-gap":
    case "scroll-margin-block": case "scroll-margin-inline": case "scroll-padding-block": case "scroll-padding-inline": {
      if (ps.length < 1 || ps.length > 2) return [];
      if (/border/.test(name) && ps.some((t) => t.t === "num" && t.unit === "%")) return [];
      return out([z(ps[0]!), z(ps[1] ?? ps[0]!)]);
    }
    case "border-block-style": case "border-inline-style": case "border-block-color": case "border-inline-color": {
      if (ps.length < 1 || ps.length > 2) return [];
      const f = (t: Tok) => (/color/.test(name) ? serColor(t) : serTok(t));
      return out([f(ps[0]!), f(ps[1] ?? ps[0]!)]);
    }
    case "overflow": {
      if (ps.length < 1 || ps.length > 2) return [];
      return out([serTok(ps[0]!), serTok(ps[1] ?? ps[0]!)]);
    }
    case "place-items": case "place-content": case "place-self": {
      const sl = ps.map((t) => serTok(t));
      if (!sl.length) return [];
      // a two-word value (first baseline, safe center) stays together
      const joined = sl.join(" ");
      const pair = /^(first|last) baseline$|^(safe|unsafe) \S+$/.test(joined) ? [joined, joined] : sl.length === 1 ? [sl[0]!, sl[0]!] : sl.length === 2 ? [sl[0]!, sl[1]!] : null;
      if (!pair) return [];
      // place-content: a single <baseline-position> sets justify-content to start
      if (name === "place-content" && sl.length === 1 && /baseline$/.test(joined)) pair[1] = "start";
      return out(pair);
    }
    case "border": case "border-top": case "border-right": case "border-bottom": case "border-left":
    case "border-block-start": case "border-block-end": case "border-inline-start": case "border-inline-end": case "border-block": case "border-inline": case "outline": case "column-rule": {
      let w: string | null = null, s: string | null = null, c: string | null = null;
      for (const t of ps) {
        if (!s && (isStyle(t) || (name === "outline" && t.t === "ident" && t.v.toLowerCase() === "auto"))) s = serTok(t);
        else if (!w && isWidth(t)) w = z(t);
        else if (!c && isColorTok(t)) c = serColor(t);
        else return [];
      }
      const W = w ?? "medium", S = s ?? "none", C = c ?? "currentcolor";
      if (name === "border") return out([W, W, W, W, S, S, S, S, C, C, C, C, "none", "100%", "1", "0", "stretch"]);
      if (name === "outline") return out([c ?? "initial", s ?? "initial", w ?? "initial"]);
      if (name === "column-rule") return out([W, S, C]);
      if (name === "border-block" || name === "border-inline") return out([W, W, S, S, C, C]);
      return out([W, S, C]);
    }
    case "flex": {
      if (ps.length === 1 && ps[0]!.t === "ident") {
        const k = ps[0]!.v.toLowerCase();
        if (k === "none") return out(["0", "0", "auto"]);
        if (k === "auto") return out(["1", "1", "auto"]);
        return out(["1", "1", serTok(ps[0]!)]);
      }
      const nums = ps.filter((t) => t.t === "num" && t.unit === "");
      const basis = ps.filter((t) => !(t.t === "num" && t.unit === ""));
      // a bare 0 after two numbers is the basis
      if (nums.length === 3) return out([fmtNum((nums[0] as any).n), fmtNum((nums[1] as any).n), "0px"]);
      if (basis.length > 1 || nums.length > 2) return [];
      const g = nums[0] ? fmtNum((nums[0] as any).n) : "1";
      const s = nums[1] ? fmtNum((nums[1] as any).n) : "1";
      const b = basis[0] ? z(basis[0]) : "0%";
      return out([g, s, b]);
    }
    case "flex-flow": {
      let d: string | null = null, w: string | null = null;
      for (const t of ps) {
        const k = serTok(t);
        if (/^(row|row-reverse|column|column-reverse)$/.test(k) && !d) d = k;
        else if (/^(nowrap|wrap|wrap-reverse)$/.test(k) && !w) w = k;
        else return [];
      }
      return out([d ?? "row", w ?? "nowrap"]);
    }
    case "grid-row": case "grid-column": {
      const sl = splitSlash(toks);
      if (sl.length > 2) return [];
      const a = gridLine(sl[0]!);
      const b = sl[1] ? gridLine(sl[1]) : a !== null && /^-?[a-z_][\w-]*$/i.test(a) && a !== "auto" ? a : "auto";
      return out([a, b]);
    }
    case "grid-area": {
      const sl = splitSlash(toks);
      if (sl.length > 4) return [];
      const v = sl.map(gridLine);
      const ident = (x: string | null | undefined) => (x && /^-?[a-z_][\w-]*$/i.test(x) && x !== "auto" ? x : "auto");
      const rs = v[0]!, cs = v[1] ?? ident(rs), re = v[2] ?? ident(rs), ce = v[3] ?? ident(cs);
      return out([rs, cs, re, ce]);
    }
    case "background-position": {
      const layers = splitComma(toks).map((l) => bgPosition(l));
      if (!layers.length || layers.some((l) => !l)) return [];
      return out([layers.map((l) => l![0]).join(", "), layers.map((l) => l![1]).join(", ")]);
    }
    case "background": return background(toks);
    case "text-decoration": {
      let line: string[] = [], th: string | null = null, st: string | null = null, c: string | null = null;
      for (const t of ps) {
        const k = t.t === "ident" ? t.v.toLowerCase() : "";
        if (/^(none|underline|overline|line-through|blink|spelling-error|grammar-error)$/.test(k)) line.push(k);
        else if (/^(solid|double|dotted|dashed|wavy)$/.test(k) && !st) st = k;
        else if ((t.t === "num" || k === "auto" || k === "from-font") && !th) th = z(t);
        else if (isColorTok(t) && !c) c = serColor(t);
        else return [];
      }
      return out([line.length ? line.join(" ") : "initial", th ?? "initial", st ?? "initial", c ?? "initial"]);
    }
    case "text-wrap": {
      let m: string | null = null, s: string | null = null;
      for (const t of ps) {
        const k = serTok(t);
        if (/^(wrap|nowrap)$/.test(k) && !m) m = k;
        else if (/^(auto|balance|stable|pretty|avoid-orphans)$/.test(k) && !s) s = k;
        else return [];
      }
      return out([m ?? "initial", s ?? "initial"]);
    }
    case "white-space": {
      if (ps.length === 1) {
        const k = serTok(ps[0]!);
        const map: Record<string, [string, string]> = { normal: ["collapse", "wrap"], nowrap: ["collapse", "nowrap"], pre: ["preserve", "nowrap"], "pre-wrap": ["preserve", "wrap"], "pre-line": ["preserve-breaks", "wrap"], "break-spaces": ["break-spaces", "wrap"] };
        if (map[k]) return out(map[k]!);
      }
      let c: string | null = null, m: string | null = null;
      for (const t of ps) {
        const k = serTok(t);
        if (/^(collapse|preserve|preserve-breaks|preserve-spaces|break-spaces)$/.test(k) && !c) c = k;
        else if (/^(wrap|nowrap)$/.test(k) && !m) m = k;
        else return [];
      }
      return out([c ?? "collapse", m ?? "wrap"]);
    }
    case "list-style": {
      let pos: string | null = null, img: string | null = null, type: string | null = null, nones = 0;
      for (const t of ps) {
        const k = t.t === "ident" ? t.v.toLowerCase() : "";
        if (k === "none") nones++;
        else if (/^(inside|outside)$/.test(k) && !pos) pos = k;
        else if ((t.t === "url" || (t.t === "fn" && /gradient$|image/i.test(t.name))) && !img) img = serImage(t);
        else if (!type && (t.t === "ident" || t.t === "str" || t.t === "fn")) type = serTok(t, { keepCase: t.t === "ident" && !/^[a-z-]+$/.test(t.v) });
        else return [];
      }
      if (nones === 2) { if (img || type) return []; img = "none"; type = "none"; }
      else if (nones === 1) { if (!type) type = "none"; else if (!img) img = "none"; else return []; }
      return out([pos ?? "initial", img ?? "initial", type ?? "initial"]);
    }
    case "font": {
      // a system font: the longhands have no value an author could write (the resolver takes Chrome's computed ones)
      if (ps.length === 1 && ps[0]!.t === "ident" && /^(caption|icon|menu|message-box|small-caption|status-bar|-webkit-small-control|-webkit-mini-control|-webkit-control)$/i.test(ps[0]!.v)) return out(longs.map(() => ""));
      return fontShorthand(toks, longs);
    }
    case "text-emphasis": {
      let st: string[] = [], c: string | null = null;
      for (const t of ps) {
        if (isColorTok(t) && !c) c = serColor(t);
        else st.push(serTok(t));
      }
      return out([st.length ? st.join(" ") : "initial", c ?? "initial"]);
    }
    case "font-synthesis": {
      const ks = ps.map((t) => serTok(t));
      if (ks.length === 1 && ks[0] === "none") return out(["none", "none", "none"]);
      if (ks.some((k) => !/^(weight|style|small-caps|position)$/.test(k))) return [];
      return out([ks.includes("weight") ? "auto" : "none", ks.includes("style") ? "auto" : "none", ks.includes("small-caps") ? "auto" : "none"]);
    }
    case "word-wrap": return ps.length === 1 ? out([serTok(ps[0]!)]) : [];
    case "contain-intrinsic-size": {
      const vals: string[] = [];
      for (let k = 0; k < ps.length; k++) {
        const t = ps[k]!;
        if (t.t === "ident" && t.v.toLowerCase() === "auto" && ps[k + 1]) { vals.push("auto " + z(ps[++k]!)); continue; }
        vals.push(z(t));
      }
      if (vals.length < 1 || vals.length > 2) return [];
      return out([vals[0]!, vals[1] ?? vals[0]!]);
    }
    case "border-spacing": {
      if (ps.length < 1 || ps.length > 2) return [];
      return out([z(ps[0]!), z(ps[1] ?? ps[0]!)]);
    }
    case "columns": {
      let w: string | null = null, c: string | null = null;
      for (const t of ps) {
        if (t.t === "num" && t.unit === "" && !c) c = fmtNum(t.n);
        else if (!w) w = z(t);
        else if (!c) c = serTok(t);
        else return [];
      }
      return out([w ?? "auto", c ?? "auto", "auto", "auto"]);
    }
    case "transition": {
      const layers = splitComma(toks).map((l) => {
        let prop: string | null = null, dur: string | null = null, tf: string | null = null, delay: string | null = null, beh: string | null = null;
        for (const t of parts(l)) {
          const k = t.t === "ident" ? t.v.toLowerCase() : "";
          if (isTime(t)) { if (dur === null) dur = serTok(t); else if (delay === null) delay = serTok(t); else return null; }
          else if (isTiming(t)) { if (tf !== null) return null; tf = serTiming(t); }
          else if ((k === "normal" || k === "allow-discrete") && beh === null) beh = k;
          else if (t.t === "ident" && prop === null) prop = k in INITIAL_VALUES || k === "all" || k === "none" ? k : t.v;
          else return null;
        }
        return [beh ?? "normal", dur ?? "0s", tf ?? "ease", delay ?? "0s", prop ?? "all"];
      });
      if (!layers.length || layers.some((l) => !l) || (layers.length > 1 && layers.some((l) => l![4] === "none"))) return [];
      return out([0, 1, 2, 3, 4].map((k) => layers.map((l) => l![k]).join(", ")));
    }
    case "animation": {
      const layers = splitComma(toks).map((l) => {
        let dur: string | null = null, tf: string | null = null, delay: string | null = null, count: string | null = null, dir: string | null = null, fill: string | null = null, play: string | null = null, nm: string | null = null;
        for (const t of parts(l)) {
          const k = t.t === "ident" ? t.v.toLowerCase() : "";
          if (isTime(t)) { if (dur === null) dur = serTok(t); else if (delay === null) delay = serTok(t); else return null; }
          else if (isTiming(t) && tf === null) tf = serTiming(t);
          else if (((t.t === "num" && t.unit === "") || k === "infinite") && count === null) count = t.t === "num" ? fmtNum(t.n) : k;
          else if (/^(normal|reverse|alternate|alternate-reverse)$/.test(k) && dir === null) dir = k;
          else if (/^(none|forwards|backwards|both)$/.test(k) && fill === null) fill = k;
          else if (/^(running|paused)$/.test(k) && play === null) play = k;
          else if ((t.t === "ident" || t.t === "str") && nm === null) nm = k === "none" ? "none" : serTok(t, { keepCase: true });
          else return null;
        }
        return [dur ?? "auto", tf ?? "ease", delay ?? "0s", count ?? "1", dir ?? "normal", fill ?? "none", play ?? "running", nm ?? "none"];
      });
      if (!layers.length || layers.some((l) => !l)) return [];
      return out([...[0, 1, 2, 3, 4, 5, 6, 7].map((k) => layers.map((l) => l![k]).join(", ")), "auto", "normal", "normal"]);
    }
    case "animation-range": {
      const ws = ps.map((t) => z(t));
      if (!ws.length) return [];
      // a range name alone sets the end to the same name; a name with a percentage starts there and ends at normal
      const names = /^(normal|cover|contain|entry|exit|entry-crossing|exit-crossing|scroll)$/;
      if (ws.length === 1) return out([ws[0]!, names.test(ws[0]!) && ws[0] !== "normal" ? ws[0]! : "normal"]);
      if (ws.length === 2 && names.test(ws[0]!) && !names.test(ws[1]!)) return out([ws.join(" "), "normal"]);
      if (ws.length === 2) return out([ws[0]!, ws[1]!]);
      if (ws.length === 3) return names.test(ws[1]!) ? out([ws[0]!, ws[1] + " " + ws[2]]) : out([ws[0] + " " + ws[1], ws[2]!]);
      if (ws.length === 4) return out([ws[0] + " " + ws[1], ws[2] + " " + ws[3]]);
      return [];
    }
    case "mask": case "mask-position": {
      if (name === "mask-position") {
        const layers = splitComma(toks).map((l) => bgPosition(l));
        if (!layers.length || layers.some((l) => !l)) return [];
        return out([layers.map((l) => l![0]).join(", "), layers.map((l) => l![1]).join(", ")]);
      }
      const L: string[][] = longs.map(() => []);
      for (const layer of splitComma(toks)) {
        const q = parts(layer);
        let image: string | null = null, pos: Tok[] = [], size: Tok[] = [], repeat: string[] = [], boxes: string[] = [], comp: string | null = null, mode: string | null = null;
        let k = 0;
        while (k < q.length) {
          const t = q[k]!;
          const kv = t.t === "ident" ? t.v.toLowerCase() : "";
          if (!image && (t.t === "url" || (t.t === "fn" && /gradient$|^image|^cross-fade$/i.test(t.name)) || kv === "none")) { image = serImage(t); k++; continue; }
          if (/^(repeat|repeat-x|repeat-y|no-repeat|space|round)$/.test(kv)) { repeat.push(kv); k++; continue; }
          if (/^(border-box|padding-box|content-box|fill-box|stroke-box|view-box|no-clip)$/.test(kv)) { boxes.push(kv); k++; continue; }
          if (/^(add|subtract|intersect|exclude)$/.test(kv) && !comp) { comp = kv; k++; continue; }
          if (/^(alpha|luminance|match-source)$/.test(kv) && !mode) { mode = kv; k++; continue; }
          if (t.t === "num" || /^(left|right|top|bottom|center)$/.test(kv) || (t.t === "fn" && /^(calc|min|max|clamp)$/i.test(t.name))) {
            while (k < q.length && (q[k]!.t === "num" || /^(left|right|top|bottom|center)$/i.test((q[k] as any).v ?? "") || (q[k]!.t === "fn" && /^(calc|min|max|clamp)$/i.test((q[k] as any).name)))) pos.push(q[k++]!);
            if (q[k] && q[k]!.t === "slash") {
              k++;
              while (k < q.length && (q[k]!.t === "num" || /^(auto|cover|contain)$/i.test((q[k] as any).v ?? "") || (q[k]!.t === "fn" && /^(calc|min|max|clamp)$/i.test((q[k] as any).name)))) size.push(q[k++]!);
            }
            continue;
          }
          return [];
        }
        const xy = pos.length ? bgPosition(pos) : null;
        if (pos.length && !xy) return [];
        const sz = size.map((t) => serTok(t, { zeroPx: true }));
        const rep = repeat.length === 2 ? (repeat[0] === repeat[1] ? repeat[0]! : repeat.join(" ") === "repeat no-repeat" ? "repeat-x" : repeat.join(" ") === "no-repeat repeat" ? "repeat-y" : repeat.join(" ")) : repeat[0] ?? "repeat";
        if (boxes.length > 2 || (boxes[0] === "no-clip")) return [];
        [image ?? "none", xy ? xy[0] : "0%", xy ? xy[1] : "0%", sz.length === 1 && !/^(cover|contain|auto)$/.test(sz[0]!) ? sz[0] + " auto" : sz.length ? sz.join(" ") : "auto",
          rep, boxes[0] ?? "border-box", boxes[1] ?? boxes[0] ?? "border-box", comp ?? "add", mode ?? "match-source"].forEach((v, i) => L[i]!.push(v));
      }
      return out(L.map((l) => l.join(", ")));
    }
    case "border-image": {
      let src: string | null = null, rep: string[] = [];
      let slice: string[] = [], fill = false, width: string[] = [], outset: string[] = [], stage = 0; // 0 none, 1 slice, 2 width, 3 outset
      for (const t of ps) {
        const kv = t.t === "ident" ? t.v.toLowerCase() : "";
        if (!src && (t.t === "url" || (t.t === "fn" && /gradient$|^image|^cross-fade$/i.test(t.name)) || kv === "none")) { src = serImage(t); continue; }
        if (/^(stretch|repeat|round|space)$/.test(kv)) { rep.push(kv); continue; }
        if (t.t === "slash") { if (stage === 0 || stage >= 3) return []; stage++; continue; }
        if (kv === "fill" && stage <= 1) { fill = true; stage = 1; continue; }
        if (t.t === "num" || kv === "auto") {
          if (stage === 0) stage = 1;
          (stage === 1 ? slice : stage === 2 ? width : outset).push(t.t === "num" && t.unit === "" ? fmtNum(t.n) : z(t));
          continue;
        }
        return [];
      }
      if (rep.length > 2 || slice.length > 4 || width.length > 4 || outset.length > 4) return [];
      return out([src ?? "none", slice.length ? shortest4(slice).join(" ") + (fill ? " fill" : "") : fill ? "100% fill" : "100%", width.length ? shortest4(width).join(" ") : "1",
        outset.length ? shortest4(outset).join(" ") : "0", rep.length === 2 && rep[0] !== rep[1] ? rep.join(" ") : rep[0] ?? "stretch"]);
    }
    case "-webkit-text-stroke": {
      let w: string | null = null, c: string | null = null;
      for (const t of ps) {
        if (!c && isColorTok(t)) c = serColor(t);
        else if (!w && (t.t === "num" || (t.t === "ident" && /^(thin|medium|thick)$/i.test(t.v)))) w = z(t);
        else return [];
      }
      return out([w ?? "initial", c ?? "initial"]);
    }
    case "grid-template": case "grid": {
      const marked = markLineNames(toks);
      const tpl = gridTemplate(marked);
      if (name === "grid-template") return tpl ? out([tpl.rows, tpl.cols, tpl.areas]) : [];
      if (tpl) return out([tpl.cols, tpl.rows, tpl.areas, "row", "auto", "auto"]);
      // <rows> / auto-flow dense? <auto-columns>?  |  auto-flow dense? <auto-rows>? / <columns>
      const sl = splitSlash(marked);
      if (sl.length !== 2) return [];
      const flowOf = (q: Tok[]) => { const ws = parts(q); const i = ws.findIndex((t) => t.t === "ident" && t.v.toLowerCase() === "auto-flow"); if (i < 0) return null; const dense = ws.some((t) => t.t === "ident" && t.v.toLowerCase() === "dense"); const rest = ws.filter((t) => !(t.t === "ident" && /^(auto-flow|dense)$/i.test(t.v))); if (rest.length && !substituted(rest) && !validAutoTracks(rest)) return { bad: true, dense, size: "" }; return { bad: false, dense, size: rest.length ? rest.map((t) => serTok(t, { zeroPx: true })).join(" ") : "auto" }; };
      const left = flowOf(sl[0]!), right = flowOf(sl[1]!);
      // the auto-flow side's sizes are grid-auto-rows / grid-auto-columns: <track-size>+
      if (left?.bad || right?.bad) return [];
      const track = (q: Tok[]) => serLonghand("grid-template-rows", q);
      if (left && !right) { const cols = serLonghand("grid-template-columns", sl[1]!); return cols === null ? [] : out([cols, "none", "none", left.dense ? "row dense" : "row", "auto", left.size]); }
      if (right && !left) { const rows = track(sl[0]!); return rows === null ? [] : out(["none", rows, "none", right.dense ? "column dense" : "column", right.size, "auto"]); }
      return [];
    }
    case "font-variant": {
      const ws = ps.map((t) => serTok(t));
      if (ws.length === 1 && (ws[0] === "normal" || ws[0] === "none")) return out([ws[0]!, "normal", "normal", "normal", "normal", "normal", "normal"]);
      const groups: string[][] = [[], [], [], [], [], [], []];
      for (const w of ws) {
        if (/^(no-)?(common-ligatures|discretionary-ligatures|historical-ligatures|contextual)$/.test(w)) groups[0]!.push(w);
        else if (/^(lining-nums|oldstyle-nums|proportional-nums|tabular-nums|diagonal-fractions|stacked-fractions|ordinal|slashed-zero)$/.test(w)) groups[1]!.push(w);
        else if (/^(jis78|jis83|jis90|jis04|simplified|traditional|full-width|proportional-width|ruby)$/.test(w)) groups[2]!.push(w);
        else if (/^(small-caps|all-small-caps|petite-caps|all-petite-caps|unicase|titling-caps)$/.test(w)) groups[3]!.push(w);
        else if (/^historical-forms$/.test(w)) groups[4]!.push(w);
        else if (/^(sub|super)$/.test(w)) groups[5]!.push(w);
        else if (/^(text|emoji|unicode)$/.test(w)) groups[6]!.push(w);
        else return [];
      }
      return out(groups.map((g) => (g.length ? g.join(" ") : "normal")));
    }
    case "overscroll-behavior": {
      if (ps.length < 1 || ps.length > 2) return [];
      return out([serTok(ps[0]!), serTok(ps[1] ?? ps[0]!)]);
    }
    case "container": {
      const sl = splitSlash(toks);
      if (sl.length > 2) return [];
      const nm = parts(sl[0]!).map((t) => serTok(t, { keepCase: true })).join(" ");
      const ty = sl[1] ? parts(sl[1]).map((t) => serTok(t)).join(" ") : "normal";
      return nm ? out([nm, ty]) : [];
    }
    case "marker": {
      if (ps.length !== 1) return [];
      const v = ps[0]!.t === "url" ? serImage(ps[0]!) : serTok(ps[0]!);
      return out([v, v, v]);
    }
    default:
      return [];
  }
}

/** font: [style || variant || weight || stretch]? size [/ line-height]? family; the rest reset to normal (Chrome's CSSOM). */
function fontShorthand(toks: Tok[], longs: string[]): [string, string][] {
  const ps = parts(toks);
  let style: string | null = null, variant: string | null = null, weight: string | null = null, stretch: string | null = null;
  let k = 0;
  for (; k < ps.length; k++) {
    const t = ps[k]!;
    const v = t.t === "ident" ? t.v.toLowerCase() : "";
    if (v === "normal") continue;
    if (!style && /^(italic|oblique)$/.test(v)) { style = v; continue; }
    if (!variant && v === "small-caps") { variant = v; continue; }
    if (!weight && (/^(bold|bolder|lighter)$/.test(v) || (t.t === "num" && t.unit === "" && t.n >= 1 && t.n <= 1000))) { weight = serTok(t); continue; }
    if (!stretch && /^(ultra-condensed|extra-condensed|condensed|semi-condensed|semi-expanded|expanded|extra-expanded|ultra-expanded)$/.test(v)) { stretch = v; continue; }
    break;
  }
  const size = ps[k];
  if (!size) return [];
  const sizeS = serTok(size, { zeroPx: true });
  k++;
  let lh = "normal";
  if (ps[k] && ps[k]!.t === "slash") { const l = ps[k + 1]; if (!l) return []; lh = serTok(l); k += 2; }
  // the family: the tokens after, with their spaces (from the original list)
  const rest = toks.slice(toks.indexOf(ps[k - 1]!) + 1);
  if (!parts(rest).length) return [];
  const fam = serFamilies(trimWs(rest));
  const vals: Record<string, string> = {
    "font-style": style ?? "normal", "font-variant-ligatures": "normal", "font-variant-caps": variant ?? "normal", "font-variant-numeric": "normal",
    "font-variant-east-asian": "normal", "font-variant-alternates": "normal", "font-variant-position": "normal", "font-variant-emoji": "normal",
    "font-weight": weight ?? "normal", "font-stretch": stretch ?? "normal", "font-size": sizeS, "line-height": lh, "font-family": fam,
    "font-optical-sizing": "auto", "font-size-adjust": "none", "font-kerning": "auto", "font-feature-settings": "normal", "font-variation-settings": "normal", "font-language-override": "normal",
  };
  return longs.map((l) => [l, vals[l]!]);
}

/** Longhands Chrome's computed style doesn't list (logical aliases among them) that it still accepts. */
const EXTRA_LONGHANDS = new Set(["margin-block-start", "margin-block-end", "margin-inline-start", "margin-inline-end", "padding-block-start", "padding-block-end", "padding-inline-start",
  "padding-inline-end", "inset-block-start", "inset-block-end", "inset-inline-start", "inset-inline-end", "inline-size", "block-size", "min-inline-size", "min-block-size", "max-inline-size",
  "max-block-size", "border-block-start-width", "border-block-end-width", "border-inline-start-width", "border-inline-end-width", "border-block-start-style", "border-block-end-style",
  "border-inline-start-style", "border-inline-end-style", "border-block-start-color", "border-block-end-color", "border-inline-start-color", "border-inline-end-color",
  "border-start-start-radius", "border-start-end-radius", "border-end-start-radius", "border-end-end-radius", "overflow-block", "overflow-inline", "contain-intrinsic-inline-size",
  "contain-intrinsic-block-size", "scroll-margin-block-start", "scroll-margin-block-end", "scroll-margin-inline-start", "scroll-margin-inline-end", "scroll-padding-block-start",
  "scroll-padding-block-end", "scroll-padding-inline-start", "scroll-padding-inline-end", "-webkit-line-clamp", "-webkit-box-orient", "-webkit-box-align", "-webkit-box-pack",
  "-webkit-box-flex", "-webkit-box-ordinal-group", "-webkit-box-direction", "-webkit-box-lines"]);

function splitSlash(toks: Tok[]): Tok[][] {
  const out: Tok[][] = [[]];
  for (const t of toks) {
    if (t.t === "slash") out.push([]);
    else out[out.length - 1]!.push(t);
  }
  return out.map(trimWs);
}
/** one grid line of grid-row, grid-column or grid-area, written as the longhand is */
function gridLine(toks: Tok[]): string | null {
  return serLonghand("grid-row-start", toks);
}

/** background-position as x and y, Chrome's way: a lone keyword or value gives the other axis center. */
/** top right bottom left in their shortest form (as margin and border-radius serialize) */
function shortest4(v: string[]): string[] {
  const [a, b = a, c = a, d = b] = v;
  if (d !== b) return [a!, b, c, d];
  if (c !== a) return [a!, b, c];
  if (b !== a) return [a!, b];
  return [a!];
}
/** inset(): the insets and the radii in their shortest forms, zero radii left out (Chrome 156) */
/** polygon(), circle(), ellipse() as Chrome's CSSOM writes them: a zero length is 0px (polygon(0 0, …) → polygon(0px 0px, …)) */
function serShape(t: Tok): string {
  if (t.t !== "fn") return serTok(t);
  const z = (x: Tok) => serTok(x, { zeroPx: true });
  const fname = t.name.toLowerCase();
  if (fname === "polygon") return "polygon(" + splitComma(t.args).map((l) => parts(l).map(z).join(" ")).join(", ") + ")";
  return fname + "(" + parts(t.args).map(z).join(" ") + ")";
}

function serInset(t: Tok): string {
  if (t.t !== "fn") return serTok(t);
  const z = (x: Tok) => serTok(x, { zeroPx: true });
  const q = parts(t.args);
  const k = q.findIndex((x) => x.t === "ident" && x.v.toLowerCase() === "round");
  const lens = (k < 0 ? q : q.slice(0, k)).map(z);
  if (!lens.length || lens.length > 4) return serTok(t);
  let s = "inset(" + shortest4(lens).join(" ");
  if (k >= 0) {
    const words = q.slice(k + 1).map((x) => z(x).trim()).filter(Boolean);
    const at = words.indexOf("/");
    const h = shortest4(at < 0 ? words : words.slice(0, at));
    const v = at < 0 ? h : shortest4(words.slice(at + 1));
    const zero = (l: string[]) => l.every((x) => x === "0px");
    if (!(zero(h) && zero(v))) s += " round " + h.join(" ") + (v.join(" ") === h.join(" ") ? "" : " / " + v.join(" "));
  }
  return s + ")";
}

function bgPosition(toks: Tok[]): [string, string] | null {
  const ps = parts(toks);
  const z = (t: Tok) => serTok(t, { zeroPx: true });
  const isX = (k: string) => k === "left" || k === "right";
  const isY = (k: string) => k === "top" || k === "bottom";
  const kw = (t: Tok) => (t.t === "ident" ? t.v.toLowerCase() : "");
  if (ps.length === 1) {
    const k = kw(ps[0]!);
    if (isY(k)) return ["center", k];
    return [z(ps[0]!), "center"];
  }
  if (ps.length === 2) {
    const [a, b] = ps as [Tok, Tok];
    const ka = kw(a), kb = kw(b);
    if (isY(ka) || isX(kb)) return [z(b), z(a)];
    return [z(a), z(b)];
  }
  if (ps.length === 3 || ps.length === 4) {
    // keyword + offset pairs
    let x: string | null = null, y: string | null = null;
    for (let k = 0; k < ps.length; k++) {
      const key = kw(ps[k]!);
      const next = ps[k + 1];
      const off = next && next.t === "num" ? z(next) : null;
      if (isX(key) || (key === "center" && x === null && !(next && isX(kw(next))))) { x = off ? key + " " + off : key; if (off) k++; }
      else if (isY(key) || key === "center") { y = off ? key + " " + off : key; if (off) k++; }
      else return null;
    }
    return x && y ? [x, y] : null;
  }
  return null;
}

/** background: one layer (or several); the longhands it doesn't set are "initial", as Chrome's CSSOM writes them. */
function background(toks: Tok[]): [string, string][] {
  const layers = splitComma(toks);
  const L = { image: [] as string[], px: [] as string[], py: [] as string[], size: [] as string[], repeat: [] as string[], att: [] as string[], origin: [] as string[], clip: [] as string[] };
  let color: string | null = null;
  let anyImage = false, anyPos = false, anySize = false, anyRepeat = false, anyAtt = false, anyBox = false;
  for (let li = 0; li < layers.length; li++) {
    const ps = parts(layers[li]!);
    let image: string | null = null, pos: Tok[] = [], size: Tok[] = [], repeat: string[] = [], att: string | null = null, boxes: string[] = [];
    let k = 0;
    while (k < ps.length) {
      const t = ps[k]!;
      const kv = t.t === "ident" ? t.v.toLowerCase() : "";
      if (!image && (t.t === "url" || (t.t === "fn" && /gradient$|^image|^cross-fade$/i.test(t.name)) || kv === "none")) { image = serImage(t); k++; continue; }
      if (/^(repeat|repeat-x|repeat-y|no-repeat|space|round)$/.test(kv)) { repeat.push(kv); k++; continue; }
      if (/^(scroll|fixed|local)$/.test(kv)) { att = kv; k++; continue; }
      if (/^(border-box|padding-box|content-box|text)$/.test(kv)) { boxes.push(kv); k++; continue; }
      if (t.t === "num" || /^(left|right|top|bottom|center)$/.test(kv) || (t.t === "fn" && /^(calc|min|max|clamp)$/i.test(t.name))) {
        while (k < ps.length && (ps[k]!.t === "num" || /^(left|right|top|bottom|center)$/i.test((ps[k] as any).v ?? "") || (ps[k]!.t === "fn" && /^(calc|min|max|clamp)$/i.test((ps[k] as any).name)))) pos.push(ps[k++]!);
        if (ps[k] && ps[k]!.t === "slash") {
          k++;
          while (k < ps.length) {
            const next = ps[k]!;
            if (!(next.t === "num" || (next.t === "ident" && /^(auto|cover|contain)$/i.test(next.v)) ||
                (next.t === "fn" && /^(calc|min|max|clamp)$/i.test(next.name)))) break;
            size.push(next);
            k++;
          }
          if (!size.length || size.length > 2 || (size.length > 1 && size.some(v => v.t === "ident" && /^(cover|contain)$/i.test(v.v)))) return [];
        }
        continue;
      }
      if (li === layers.length - 1 && !color && isColorTok(t)) { color = serColor(t); k++; continue; }
      return [];
    }
    if (image) anyImage = true;
    const xy = pos.length ? bgPosition(pos) : null;
    if (pos.length && !xy) return [];
    if (xy) anyPos = true;
    if (size.length) anySize = true;
    if (repeat.length) anyRepeat = true;
    if (att) anyAtt = true;
    if (boxes.length) anyBox = true;
    L.image.push(image ?? "none");
    L.px.push(xy ? xy[0] : "0%");
    L.py.push(xy ? xy[1] : "0%");
    L.size.push(size.length ? size.map((t) => serTok(t, { zeroPx: true })).join(" ") : "auto");
    L.repeat.push(repeat.length ? repeat.join(" ") : "repeat");
    L.att.push(att ?? "scroll");
    L.origin.push(boxes[0] ?? "padding-box");
    L.clip.push(boxes[1] ?? boxes[0] ?? "border-box");
  }
  const one = layers.length === 1;
  const v = (any: boolean, list: string[]) => (one && !any ? "initial" : list.join(", "));
  return [
    ["background-image", v(anyImage, L.image)], ["background-position-x", v(anyPos, L.px)], ["background-position-y", v(anyPos, L.py)],
    ["background-size", v(anySize, L.size)], ["background-repeat", v(anyRepeat, L.repeat)], ["background-attachment", v(anyAtt, L.att)],
    ["background-origin", v(anyBox, L.origin)], ["background-clip", v(anyBox, L.clip)], ["background-color", color ?? "initial"],
  ];
}

// ------------------------------------------------------------------------------------------- times and timing functions
const isTime = (t: Tok) => t.t === "num" && /^(s|ms)$/i.test(t.unit);
const TIMING_KW = /^(ease|linear|ease-in|ease-out|ease-in-out|step-start|step-end)$/i;
const isTiming = (t: Tok) => (t.t === "ident" && TIMING_KW.test(t.v)) || (t.t === "fn" && /^(cubic-bezier|steps|linear)$/i.test(t.name));
/** a timing function as Chrome writes it: steps(n, end) as steps(n), linear() with every stop placed */
function serTiming(t: Tok): string {
  if (t.t === "ident") return t.v.toLowerCase();
  if (t.t !== "fn") return serTok(t);
  const fname = t.name.toLowerCase();
  const items = splitComma(t.args).map((l) => parts(l));
  if (fname === "cubic-bezier") return "cubic-bezier(" + items.map((q) => (q[0] && q[0].t === "num" ? fmtNum(q[0].n) : serTok(q[0]!))).join(", ") + ")";
  if (fname === "steps") {
    const n = items[0]?.[0]; const pos = items[1]?.[0];
    const p = pos && pos.t === "ident" ? pos.v.toLowerCase() : "end";
    return "steps(" + (n && n.t === "num" ? fmtNum(n.n) : "1") + (p === "end" || p === "jump-end" ? "" : ", " + p) + ")";
  }
  // linear(): a stop with no position goes halfway between its neighbours (first 0%, last 100%); two positions, two stops
  const pts: { v: number; at: number | null }[] = [];
  for (const q of items) {
    const v = q[0] && q[0].t === "num" ? q[0].n : 0;
    const at = q.slice(1).filter((x) => x.t === "num" && x.unit === "%").map((x) => (x as any).n as number);
    if (!at.length) pts.push({ v, at: null });
    else for (const a of at) pts.push({ v, at: a });
  }
  if (pts.length && pts[0]!.at === null) pts[0]!.at = 0;
  if (pts.length && pts[pts.length - 1]!.at === null) pts[pts.length - 1]!.at = 100;
  for (let i = 0; i < pts.length; i++) {
    if (pts[i]!.at !== null) continue;
    let j = i; while (pts[j]!.at === null) j++;
    const a = pts[i - 1]!.at!, b = pts[j]!.at!;
    for (let k = i; k < j; k++) pts[k]!.at = a + ((b - a) * (k - i + 1)) / (j - i + 1);
    i = j;
  }
  return "linear(" + pts.map((p) => fmtNum(p.v) + " " + fmtNum(p.at!) + "%").join(", ") + ")";
}

/** grid-template's template forms: none, <rows> / <columns>, and the areas form ("a b" 40px / 1fr). null otherwise. */
function gridTemplate(toks: Tok[]): { rows: string; cols: string; areas: string } | null {
  const ps = parts(toks);
  if (ps.length === 1 && ps[0]!.t === "ident" && ps[0]!.v.toLowerCase() === "none") return { rows: "none", cols: "none", areas: "none" };
  const sl = splitSlash(toks);
  if (sl.length > 2) return null;
  const rowsPart = parts(sl[0]!);
  if (rowsPart.some((t) => t.t === "ident" && /^(auto-flow|dense)$/i.test(t.v))) return null;
  if (sl.length === 2 && parts(sl[1]!).some((t) => t.t === "ident" && /^(auto-flow|dense)$/i.test(t.v))) return null;
  const cols = sl.length === 2 ? serLonghand("grid-template-columns", sl[1]!) : "none";
  if (cols === null) return null;
  if (!rowsPart.some((t) => t.t === "str")) {
    if (sl.length !== 2) return null;
    const rows = serLonghand("grid-template-rows", sl[0]!);
    return rows === null ? null : { rows, cols, areas: "none" };
  }
  // areas: each string a row, its size after it (auto when none), line names kept where written
  const rows: string[] = [], areas: string[] = [];
  let k = 0;
  while (k < rowsPart.length) {
    const t = rowsPart[k]!;
    if (t.t === "str") {
      areas.push(serTok(t));
      const next = rowsPart[k + 1];
      if (next && next.t !== "str" && !(next.t === "block" || (next as any).t === "brackets")) { rows.push(serTok(next, { zeroPx: true })); k += 2; }
      else { rows.push("auto"); k++; }
      continue;
    }
    rows.push(serTok(t, { keepCase: true }));
    k++;
  }
  return { rows: rows.join(" ").replace(/\[\s+/g, "[").replace(/\s+\]/g, "]"), cols, areas: areas.join(" ") };
}
