// Registered custom properties (CSS Properties and Values API 1, @property): the computed value of a registered property
// is its value computed for its syntax (Chrome: <length> to px, <color> to rgb(), calc() folded), and what var()
// substitutes. A value that does not match the syntax is invalid at computed-value time: the property is unset.
import { calcTerms, colorOf, fmtNum, isColorTok, parts, rgbString, serTok, splitComma, tokenize, type Tok } from "./values.ts";
import { viewport } from "./computed.ts";

const VIEWPORT_UNIT: Record<string, (v: { width: number; height: number }) => number> = {
  vw: (v) => v.width / 100, vh: (v) => v.height / 100, vi: (v) => v.width / 100, vb: (v) => v.height / 100,
  vmin: (v) => Math.min(v.width, v.height) / 100, vmax: (v) => Math.max(v.width, v.height) / 100,
};
for (const p of ["s", "l", "d"]) for (const u of ["vw", "vh", "vi", "vb", "vmin", "vmax"]) VIEWPORT_UNIT[p + u] = VIEWPORT_UNIT[u]!;
const ANGLE: Record<string, number> = { deg: 1, rad: 180 / Math.PI, grad: 0.9, turn: 360 };
const TIME: Record<string, number> = { s: 1, ms: 0.001 };
const RESOLUTION: Record<string, number> = { dppx: 1, x: 1, dpi: 1 / 96, dpcm: 2.54 / 96 };
const FONT_RELATIVE = /^(em|rem|ex|rex|ch|rch|ic|ric|cap|rcap|lh|rlh|cq[a-z]+)$/;
/** the element's font size and the root's, for em and rem; absent: a font-relative value is left as written and
 * fontPending() says so, so the caller can come back with them */
export type FontCtx = { em: number; rem: number };
let PENDING = false;
export function fontPending(): boolean { return PENDING; }
export function clearFontPending() { PENDING = false; }

/** a value's terms by canonical unit (px, deg, s, dppx, %, "" for a number); undefined when it holds a unit known
 * only once the element's font is (em, lh, ...), null when it is not a numeric value */
/** em and rem in px through a value's functions (min(10px, 2em)); undefined when there are some and no fonts yet */
function fontUnits(ps: Tok[], fonts?: FontCtx): Tok[] | undefined {
  let missing = false;
  const conv = (t: Tok): Tok => {
    if (t.t === "num") {
      const u = t.unit.toLowerCase();
      if (u !== "em" && u !== "rem") return t;
      if (!fonts) { missing = true; return t; }
      return { ...t, n: t.n * (u === "em" ? fonts.em : fonts.rem), unit: "px" };
    }
    if (t.t === "fn") return { ...t, args: t.args.map(conv) };
    return t;
  };
  const out = ps.map(conv);
  if (missing) { PENDING = true; return undefined; }
  return out;
}
function terms(ps0: Tok[], fonts?: FontCtx): Map<string, number> | null | undefined {
  const ps = fontUnits(ps0, fonts);
  if (!ps) return undefined;
  const one = ps.length === 1 ? ps[0]! : null;
  const body = one && one.t === "fn" && /^calc$/i.test(one.name) ? one.args : ps;
  if (one && one.t !== "num" && !(one.t === "fn" && /^(calc|min|max|clamp)$/i.test(one.name))) return null;
  const s = calcTerms(body);
  if (!s) return null;
  if (s.other.length) return undefined;
  const out = new Map<string, number>();
  for (const [u, n] of s.u) {
    let k = u, x = n;
    if (VIEWPORT_UNIT[u]) { k = "px"; x = n * VIEWPORT_UNIT[u]!(viewport()); }
    else if (u in ANGLE) { k = "deg"; x = n * ANGLE[u]!; }
    else if (u in TIME) { k = "s"; x = n * TIME[u]!; }
    else if (u in RESOLUTION) { k = "dppx"; x = n * RESOLUTION[u]!; }
    else if ((u === "em" || u === "rem") && fonts) { k = "px"; x = n * (u === "em" ? fonts.em : fonts.rem); }
    else if (FONT_RELATIVE.test(u)) { if (u === "em" || u === "rem") PENDING = true; return undefined; }
    else if (u !== "px" && u !== "%" && u !== "") return null;
    out.set(k, (out.get(k) ?? 0) + x);
  }
  return out;
}
const only = (t: Map<string, number>, keys: string[]) => [...t.keys()].every((k) => keys.includes(k));

/** one value of a syntax component; undefined: kept as written (not computed here) */
function component(type: string, ps: Tok[], fonts?: FontCtx): string | null | undefined {
  if (!ps.length) return null;
  const single = ps.length === 1 ? ps[0]! : null;
  switch (type) {
    case "length": case "number": case "integer": case "percentage": case "length-percentage": case "angle": case "time": case "resolution": {
      const t = terms(ps, fonts);
      if (t === undefined) return undefined;
      if (t === null) return null;
      if (type === "length") { if (!only(t, ["px"]) && !(t.size === 1 && t.get("") === 0)) return null; return fmtNum(t.get("px") ?? 0) + "px"; }
      if (type === "number") return only(t, [""]) ? fmtNum(t.get("") ?? 0) : null;
      if (type === "integer") {
        if (!only(t, [""])) return null;
        if (single?.t === "num" && !/^[+-]?\d+$/.test(single.raw)) return null;
        return String(Math.round(t.get("") ?? 0));
      }
      if (type === "percentage") return only(t, ["%"]) ? fmtNum(t.get("%") ?? 0) + "%" : null;
      if (type === "length-percentage") {
        if (!only(t, ["px", "%", ""]) || (t.has("") && t.get("") !== 0)) return null;
        const px = t.get("px"), pc = t.get("%");
        if (pc === undefined) return fmtNum(px ?? 0) + "px";
        if (px === undefined) return fmtNum(pc) + "%";
        return "calc(" + fmtNum(pc) + "% " + (px < 0 ? "- " : "+ ") + fmtNum(Math.abs(px)) + "px)";
      }
      const unit = type === "angle" ? "deg" : type === "time" ? "s" : "dppx";
      return only(t, [unit]) ? fmtNum(t.get(unit) ?? 0) + unit : null;
    }
    case "color": {
      if (!single || !isColorTok(single)) return null;
      if (single.t === "ident" && single.v.toLowerCase() === "currentcolor") return "currentcolor";
      if (single.t === "fn" && single.name.toLowerCase() === "color-mix") return colorMix(single);
      const c = colorOf(single);
      return c ? rgbString(...c) : undefined;
    }
    case "transform-function": return single?.t === "fn" ? transformFns(ps, fonts) : null;
    case "custom-ident": return single?.t === "ident" && !/^(initial|inherit|unset|revert|revert-layer|default)$/i.test(single.v) ? single.v : null;
    case "string": return single?.t === "str" ? serTok(single) : null;
    case "url": return single?.t === "url" ? serTok(single) : null;
    default: return undefined; // <image>, <transform-function>, <transform-list>: kept as written
  }
}

/** The computed value of a registered property's value: null when the value does not match the syntax; undefined when
 * it is kept as written (the universal syntax, or a type not computed here). */
export function registeredValue(syntax: string, value: string, fonts?: FontCtx): string | null | undefined {
  const s = syntax.trim();
  if (s === "*") return undefined;
  const toks = tokenize(value.trim());
  for (const alt of s.split("|").map((x) => x.trim())) {
    const m = /^<([\w-]+)>([+#])?$/.exec(alt);
    if (!m) { const ps = parts(toks); if (ps.length === 1 && ps[0]!.t === "ident" && ps[0]!.v === alt) return alt; continue; }
    const [, type, mult] = m;
    if (type === "transform-list") { const ps = parts(toks); if (ps.length === 1 && ps[0]!.t === "ident" && ps[0]!.v.toLowerCase() === "none") return "none"; /* Chrome takes none (probed) */ if (!ps.length || ps.some((t) => t.t !== "fn")) continue; return transformFns(ps, fonts); }
    const groups = mult === "#" ? splitComma(toks).map(parts) : mult === "+" ? parts(toks).map((t) => [t]) : [parts(toks)];
    const vals = groups.map((g) => component(type!, g, fonts));
    if (vals.some((v) => v === null)) continue;
    if (vals.some((v) => v === undefined)) return undefined;
    return vals.join(mult === "#" ? ", " : " ");
  }
  return null;
}

/** transform functions with their angles in deg and their em and rem in px, as Chrome computes them; undefined when an
 * argument is not read here */
function transformFns(ps: Tok[], fonts?: FontCtx): string | undefined {
  const conv = (t: Tok): Tok | undefined => {
    if (t.t === "num") {
      const u = t.unit.toLowerCase();
      if (u in ANGLE && u !== "deg") return { ...t, n: t.n * ANGLE[u]!, unit: "deg" };
      if (u === "em" || u === "rem") { if (!fonts) { PENDING = true; return undefined; } return { ...t, n: t.n * (u === "em" ? fonts.em : fonts.rem), unit: "px" }; }
      if (FONT_RELATIVE.test(u)) return undefined;
      return t;
    }
    if (t.t === "fn") {
      if (/^(var|env|attr)$/i.test(t.name)) return undefined;
      const args: Tok[] = [];
      for (const a of t.args) { const c = conv(a); if (!c) return undefined; args.push(c); }
      return { ...t, args };
    }
    return t;
  };
  const out: string[] = [];
  for (const t of ps) { const c = conv(t); if (!c) return undefined; out.push(serTok(c)); }
  return out.join(" ");
}

/** color-mix() in srgb as Chrome computes it (CSS Color 5): the shares normalized to 100% (a sum under 100% scales
 * the alpha), premultiplied, written color(srgb r g b [/ a]); undefined for another space or a colour not read here */
function colorMix(t: Tok & { t: "fn" }): string | undefined {
  const items = splitComma(t.args).map(parts);
  if (items.length !== 3) return undefined;
  const head = items[0]!;
  if (head.length !== 2 || head[0]!.t !== "ident" || head[0]!.v.toLowerCase() !== "in" || head[1]!.t !== "ident") return undefined;
  const space = head[1]!.v.toLowerCase();
  if (space !== "srgb" && space !== "hsl" && space !== "hwb") return undefined;
  const side = (ps: Tok[]) => {
    let c: [number, number, number, number] | null = null, p: number | null = null;
    for (const x of ps) {
      if (x.t === "num" && x.unit === "%") p = x.n;
      else if (x.t === "fn" && /^calc$/i.test(x.name)) { const s = terms([x]); if (!s || !only(s, ["%"])) return null; p = s.get("%") ?? 0; }
      else if (isColorTok(x) && !(x.t === "ident" && x.v.toLowerCase() === "currentcolor")) { if (x.t === "fn" && x.name.toLowerCase() === "color-mix") return null; c = colorOf(x); }
      else return null;
    }
    return c ? { c, p } : null;
  };
  const a = side(items[1]!), b = side(items[2]!);
  if (!a || !b) return undefined;
  let p1 = a.p, p2 = b.p;
  if (p1 === null && p2 === null) { p1 = 50; p2 = 50; }
  else if (p1 === null) p1 = 100 - p2!;
  else if (p2 === null) p2 = 100 - p1;
  const sum = p1 + p2!;
  if (sum <= 0) return undefined;
  const mult = sum < 100 ? sum / 100 : 1;
  const w1 = p1 / sum, w2 = p2! / sum;
  const [r1, g1, b1, a1] = a.c, [r2, g2, b2, a2] = b.c;
  const al = a1 * w1 + a2 * w2;
  const ch = (x: number, y: number) => (al === 0 ? 0 : (x * a1 * w1 + y * a2 * w2) / al);
  const outA = al * mult;
  let rgbN: number[];
  if (space === "srgb") rgbN = [ch(r1 / 255, r2 / 255), ch(g1 / 255, g2 / 255), ch(b1 / 255, b2 / 255)];
  else {
    // a polar space: the hue the shorter way round (a powerless hue takes the other's), the rest premultiplied; the
    // result written in srgb, as Chrome does
    const p1 = (space === "hsl" ? toHsl : toHwb)(r1 / 255, g1 / 255, b1 / 255), p2 = (space === "hsl" ? toHsl : toHwb)(r2 / 255, g2 / 255, b2 / 255);
    let h1 = p1[0], h2 = p2[0];
    if (h1 === null && h2 === null) h1 = h2 = 0;
    else if (h1 === null) h1 = h2;
    else if (h2 === null) h2 = h1;
    if (h2! - h1! > 180) h1! += 360; else if (h1! - h2! > 180) h2! += 360;
    const h = (h1! * w1 + h2! * w2) % 360;
    const x = ch(p1[1], p2[1]), y = ch(p1[2], p2[2]);
    rgbN = space === "hsl" ? hslRgb(h, x, y) : hwbRgb(h, x, y);
  }
  const rgb = rgbN.map((v) => fmtNum(Math.abs(v) < 1e-12 ? 0 : v)).join(" ");
  return "color(srgb " + rgb + (outA < 1 ? " / " + fmtNum(outA) : "") + ")";
}

const TYPES = new Set(["length", "number", "percentage", "length-percentage", "color", "image", "url", "integer", "angle", "time", "resolution", "transform-function", "custom-ident", "transform-list", "string"]);
/** An @property rule is valid with a syntax that parses, and (but for the universal syntax) an initial value that
 * matches it and is computationally independent: no var(), no font-relative unit (CSS Properties and Values 1, 3.1). */
export function validRegistration(syntax: string, initial: string | null): boolean {
  const s = syntax.trim();
  if (s === "*") return true;
  if (!s) return false;
  for (const alt of s.split("|").map((x) => x.trim())) {
    const m = /^<([\w-]+)>([+#])?$/.exec(alt);
    if (m) { if (!TYPES.has(m[1]!) || (m[1] === "transform-list" && m[2])) return false; continue; }
    if (!/^-?[a-zA-Z_][\w-]*$/.test(alt) || /^(initial|inherit|unset|revert|revert-layer|default)$/i.test(alt)) return false;
  }
  if (initial === null) return false;
  if (/var\(/i.test(initial)) return false;
  const rel = /(?<![\w.-])-?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(r?em|r?ex|r?ch|r?ic|r?cap|r?lh)\b/i;
  if (rel.test(initial)) return false;
  return registeredValue(s, initial) !== null;
}

/** hue (null where it is powerless), saturation and lightness, 0 to 1 */
function toHsl(r: number, g: number, b: number): [number | null, number, number] {
  const max = Math.max(r, g, b), min = Math.min(r, g, b), l = (max + min) / 2, d = max - min;
  if (d === 0) return [null, 0, l];
  const s = l === 0 || l === 1 ? 0 : (max - l) / Math.min(l, 1 - l);
  const h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [s === 0 ? null : h * 60, s, l];
}
function toHwb(r: number, g: number, b: number): [number | null, number, number] {
  const [h] = toHsl(r, g, b), w = Math.min(r, g, b), bl = 1 - Math.max(r, g, b);
  return [w + bl >= 1 ? null : h, w, bl];
}
function hslRgb(h: number, s: number, l: number): number[] {
  const f = (n: number) => { const k = (n + h / 30) % 12, a = s * Math.min(l, 1 - l); return l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)); };
  return [f(0), f(8), f(4)];
}
function hwbRgb(h: number, w: number, b: number): number[] {
  if (w + b >= 1) { const g = w / (w + b); return [g, g, g]; }
  return hslRgb(h, 1, 0.5).map((c) => c * (1 - w - b) + w);
}
