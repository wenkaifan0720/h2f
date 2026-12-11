// Media queries at one viewport (M1: a page read at one width; M2 turns width conditions into ranges).
import type { Messages } from "./messages.ts";

/** seen: every media query text read (whether it holds or not), for the width ranges */
/** scheme: the preferred colour scheme (prefers-color-scheme), light unless a dark read asks; mediaRules: every @media
 *  rule's query an author sheet has, matching or not (the resolver's darkRule looks at CSSMediaRules only) */
export type Env = { width: number; height: number; seen?: string[]; scheme?: "light" | "dark"; mediaRules?: string[] };

/** Whether a media query list holds at env. Unknown features count false and give a message. */
export function mediaMatches(q: string, env: Env, msgs?: Messages, at = ""): boolean {
  env.seen?.push(q);
  const list = splitTopComma(q.trim());
  if (!list.length || (list.length === 1 && list[0] === "")) return true;
  return list.some((one) => queryMatches(one.trim(), env, msgs, at));
}
function splitTopComma(s: string): string[] {
  const out: string[] = [];
  let d = 0, at = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") d++;
    else if (c === ")") d--;
    else if (c === "," && d === 0) { out.push(s.slice(at, i)); at = i + 1; }
  }
  out.push(s.slice(at));
  return out;
}
function queryMatches(q: string, env: Env, msgs?: Messages, at = ""): boolean {
  let s = q.toLowerCase().trim();
  let not = false;
  if (s.startsWith("not ")) { not = true; s = s.slice(4).trim(); }
  if (s.startsWith("only ")) s = s.slice(5).trim();
  const m = /^(all|screen|print|speech|tv|projection|handheld)\b\s*(?:and\s+)?/.exec(s);
  let typeOk = true;
  if (m) { typeOk = m[1] === "all" || m[1] === "screen"; s = s.slice(m[0].length); }
  const ok = typeOk && (s === "" || condition(s, env, msgs, at));
  return not ? !ok : ok;
}
/** A condition: (f) and (g), (f) or (g), not (f), nested. */
function condition(s: string, env: Env, msgs?: Messages, at = ""): boolean {
  s = s.trim();
  if (s.startsWith("not ")) return !condition(s.slice(4), env, msgs, at);
  const parts: string[] = [];
  const ops: string[] = [];
  let d = 0, start = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") { if (d === 0) start = i; d++; }
    else if (c === ")") { d--; if (d === 0) parts.push(s.slice(start + 1, i)); }
    else if (d === 0) {
      const rest = s.slice(i);
      const o = /^\s*(and|or)\s+/.exec(rest);
      if (o) { ops.push(o[1]!); i += o[0].length - 1; }
    }
  }
  if (!parts.length) { msgs?.add(at, "media condition not read: " + s); return false; }
  const vals = parts.map((p) => (/^\s*\(|^\s*not\s|\s(and|or)\s/.test(p) && !/^[a-z-]+\s*:/.test(p.trim()) ? condition(p, env, msgs, at) : feature(p.trim(), env, msgs, at)));
  if (ops.includes("or")) return vals.some(Boolean);
  return vals.every(Boolean);
}
function px(v: string): number | null {
  const m = /^(-?[\d.]+)(px|em|rem)?$/.exec(v.trim());
  if (!m) return null;
  const n = parseFloat(m[1]!);
  return m[2] === "em" || m[2] === "rem" ? n * 16 : n;
}
const FIXED: Record<string, string> = {
  "prefers-color-scheme": "light", "prefers-reduced-motion": "no-preference", "prefers-contrast": "no-preference", "forced-colors": "none",
  "hover": "hover", "any-hover": "hover", "pointer": "fine", "any-pointer": "fine", "orientation": "", "display-mode": "browser", "color-gamut": "srgb",
  "scripting": "enabled", "update": "fast", "prefers-reduced-transparency": "no-preference", "inverted-colors": "none", "dynamic-range": "standard",
  "video-dynamic-range": "standard", "overflow-block": "scroll", "overflow-inline": "scroll", "prefers-reduced-data": "no-preference",
};
function ratio(v: string): number | null {
  const s = v.trim();
  const frac = /^([\d.]+)\s*\/\s*([\d.]+)$/.exec(s);
  if (frac) {
    const a = parseFloat(frac[1]!);
    const b = parseFloat(frac[2]!);
    return b > 0 ? a / b : null;
  }
  const n = /^([\d.]+)$/.exec(s);
  return n ? parseFloat(n[1]!) : null;
}
function feature(f: string, env: Env, msgs?: Messages, at = ""): boolean {
  if (FIXED.orientation === "") FIXED.orientation = "";
  // range syntax: width >= 600px, 400px <= width <= 800px, aspect-ratio >= 16/9
  const r = /^(?:([\d.]+(?:\s*\/\s*[\d.]+|px|em|rem)?)\s*(<=|<|>=|>)\s*)?(width|height|aspect-ratio)\s*(?:(<=|<|>=|>|=)\s*([\d.]+(?:\s*\/\s*[\d.]+|px|em|rem)?))?$/.exec(f);
  if (r && (r[1] || r[5])) {
    const isRatio = r[3] === "aspect-ratio";
    const val = isRatio ? (env.height > 0 ? env.width / env.height : 0) : r[3] === "width" ? env.width : env.height;
    const parseBound = isRatio ? ratio : px;
    const cmp = (a: number, op: string, b: number) => (op === "<" ? a < b : op === "<=" ? a <= b : op === ">" ? a > b : op === ">=" ? a >= b : Math.abs(a - b) < 1e-6);
    let ok = true;
    if (r[1]) { const a = parseBound(r[1]); if (a === null) return false; ok = ok && cmp(a, r[2]!, val); }
    if (r[5]) { const b = parseBound(r[5]); if (b === null) return false; ok = ok && cmp(val, r[4]!, b); }
    return ok;
  }
  const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
  if (!m) { msgs?.add(at, "media feature not read: (" + f + ")"); return false; }
  const name = m[1]!, v = (m[2] ?? "").trim();
  const dim = /^(min-|max-)?(device-)?(width|height)$/.exec(name);
  if (dim) {
    const val = dim[3] === "width" ? env.width : env.height;
    if (!v) return val > 0;
    const n = px(v);
    if (n === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    return dim[1] === "min-" ? val >= n : dim[1] === "max-" ? val <= n : val === n;
  }
  const ar = /^(min-|max-)?(device-)?aspect-ratio$/.exec(name);
  if (ar) {
    const val = env.height > 0 ? env.width / env.height : 0;
    if (!v) return val > 0;
    const n = ratio(v);
    if (n === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    return ar[1] === "min-" ? val >= n - 1e-6 : ar[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  if (name === "orientation") return v === (env.height >= env.width ? "portrait" : "landscape");
  if (/^(min-|max-)?(-webkit-)?(device-pixel-ratio|resolution)$/.test(name) || name === "-webkit-min-device-pixel-ratio" || name === "-webkit-max-device-pixel-ratio") {
    const n = parseFloat(v);
    return /min/.test(name) ? 1 >= n : /max/.test(name) ? 1 <= n : 1 === n;
  }
  if (name === "color") return v ? 8 >= parseFloat(v) : true;
  if (name in FIXED) {
    const fixed = name === "prefers-color-scheme" ? env.scheme ?? "light" : FIXED[name];
    return v ? fixed === v : fixed !== "none" && fixed !== "no-preference";
  }
  msgs?.add(at, "media feature not read: (" + f + ")");
  return false;
}

/** (M2) The width ranges a page's media texts make, as the resolver's breakpoints() reads them: each min-width,
 *  max-width or range-syntax width bound an integer boundary b (the predicate changes between b-1 and b); em and rem
 *  count 16px. Each range is resolved at the first of the widths inside it, else at its lower bound (upper for the first). */
export type WidthRange = { min: number; max: number | null; at: number; base: boolean };
export function widthBounds(media: string[]): number[] {
  const bounds = new Set<number>();
  const px = (num: string, unit?: string) => parseFloat(num) * (/r?em/i.test(unit || "") ? 16 : 1);
  for (const text of media) {
    const t = text.toLowerCase();
    let m: RegExpExecArray | null;
    const reMin = /min-width\s*:\s*([\d.]+)(px|em|rem)?/g;
    while ((m = reMin.exec(t))) bounds.add(Math.ceil(px(m[1]!, m[2])));
    const reMax = /max-width\s*:\s*([\d.]+)(px|em|rem)?/g;
    while ((m = reMax.exec(t))) bounds.add(Math.floor(px(m[1]!, m[2])) + 1);
    const reR1 = /\bwidth\s*(>=|<=|>|<|=)\s*([\d.]+)(px|em|rem)?/g;
    while ((m = reR1.exec(t))) {
      const v = px(m[2]!, m[3]);
      bounds.add(m[1] === ">=" || m[1] === "<" ? Math.ceil(v) : Math.floor(v) + 1);
      if (m[1] === "=") bounds.add(Math.ceil(v));
    }
    const reR2 = /([\d.]+)(px|em|rem)?\s*(>=|<=|>|<)\s*width\b/g;
    while ((m = reR2.exec(t))) {
      const v = px(m[1]!, m[2]);
      bounds.add(m[3] === "<=" || m[3] === ">" ? Math.ceil(v) : Math.floor(v) + 1);
    }
  }
  return [...bounds].filter((b) => b > 0).sort((a, b) => a - b);
}
export function widthRanges(media: string[], base: number, widths: number[], extraBounds: number[] = []): WidthRange[] {
  const list: WidthRange[] = [];
  const allBounds = [...new Set([...widthBounds(media), ...extraBounds])].filter((b) => b > 0).sort((a, b) => a - b);
  let lo = 0;
  for (const b of allBounds) {
    if (b <= lo) continue;
    list.push({ min: lo, max: b - 1, at: 0, base: false });
    lo = b;
  }
  list.push({ min: lo, max: null, at: 0, base: false });
  const inside = (w: number, r: WidthRange) => w >= r.min && (r.max === null || w <= r.max);
  for (const r of list) {
    r.base = inside(base, r);
    r.at = r.base ? base : (widths.find((w) => inside(w, r)) ?? (r.min === 0 ? r.max! : r.min));
  }
  return list;
}
