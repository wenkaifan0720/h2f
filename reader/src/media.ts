// Media queries at one viewport (M1: a page read at one width; M2 turns width conditions into ranges).
import type { Messages } from "./messages.ts";

/** seen: every media query text read (whether it holds or not), for the width ranges */
/** scheme: the preferred colour scheme (prefers-color-scheme), light unless a dark read asks; mediaRules: every @media
 *  rule's query an author sheet has, matching or not (the resolver's darkRule looks at CSSMediaRules only) */
export type Env = { width: number; height: number; seen?: string[]; scheme?: "light" | "dark"; mediaRules?: string[] };

/** Strip CSS block comments, keeping token separation per CSS Syntax 3. */
function stripComments(s: string): string {
  return s.replace(/\/\*[\s\S]*?\*\//g, " ");
}

/** Whether a media query list holds at env. Unknown features count false and give a message. */
export function mediaMatches(q: string, env: Env, msgs?: Messages, at = ""): boolean {
  env.seen?.push(q);
  const cleaned = stripComments(q).trim();
  const list = splitTopComma(cleaned);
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
type MediaCalcVal = { v: number; dim: 0 | 1 };

function parseMediaLeaf(tok: string, env: { width: number; height: number }): MediaCalcVal | null {
  const numM = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.exec(tok);
  if (numM) {
    const n = Number.parseFloat(tok);
    return Number.isFinite(n) ? { v: n, dim: 0 } : null;
  }
  const lenM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px|em|rem|in|cm|mm|pt|pc|q|(?:s|l|d)?(?:vw|vh|vi|vb|vmin|vmax))$/i.exec(tok);
  if (!lenM) return null;
  const n = Number.parseFloat(lenM[1]!);
  if (!Number.isFinite(n)) return null;
  const u = lenM[2]!.toLowerCase();
  if (u === "px") return { v: n, dim: 1 };
  if (u === "em" || u === "rem") return { v: n * 16, dim: 1 };
  if (u === "in") return { v: n * 96, dim: 1 };
  if (u === "cm") return { v: (n * 96) / 2.54, dim: 1 };
  if (u === "mm") return { v: (n * 96) / 25.4, dim: 1 };
  if (u === "pt") return { v: (n * 96) / 72, dim: 1 };
  if (u === "pc") return { v: n * 16, dim: 1 };
  if (u === "q") return { v: (n * 96) / 101.6, dim: 1 };
  const base = u.replace(/^[sld]/, "");
  if (base === "vw" || base === "vi") return Number.isFinite(env.width) ? { v: (n * env.width) / 100, dim: 1 } : null;
  if (base === "vh" || base === "vb") return Number.isFinite(env.height) ? { v: (n * env.height) / 100, dim: 1 } : null;
  if (!Number.isFinite(env.width) || !Number.isFinite(env.height)) return null;
  if (base === "vmin") return { v: (n * Math.min(env.width, env.height)) / 100, dim: 1 };
  if (base === "vmax") return { v: (n * Math.max(env.width, env.height)) / 100, dim: 1 };
  return null;
}

function evalMediaExpr(raw: string, env: { width: number; height: number }): MediaCalcVal | null {
  const s = stripComments(raw).trim();
  if (!s) return null;
  let pos = 0;
  const skipWs = () => { while (pos < s.length && /\s/.test(s[pos]!)) pos++; };
  const addSub = (a: MediaCalcVal, b: MediaCalcVal, op: "+" | "-"): MediaCalcVal | null => {
    if (a.dim === b.dim) return { v: op === "+" ? a.v + b.v : a.v - b.v, dim: a.dim };
    if (a.dim === 0 && Math.abs(a.v) <= 1e-12) return { v: op === "+" ? b.v : -b.v, dim: b.dim };
    if (b.dim === 0 && Math.abs(b.v) <= 1e-12) return { v: a.v, dim: a.dim };
    return null;
  };
  const parseExpr = (): MediaCalcVal | null => {
    let left = parseTerm();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "+" && ch !== "-") break;
      pos++;
      const right = parseTerm();
      if (!right) return null;
      const next = addSub(left, right, ch);
      if (!next) return null;
      left = next;
    }
    return left;
  };
  const parseTerm = (): MediaCalcVal | null => {
    let left = parseUnary();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "*" && ch !== "/") break;
      pos++;
      const right = parseUnary();
      if (!right) return null;
      const nextDim = ch === "*" ? left.dim + right.dim : left.dim - right.dim;
      if (nextDim !== 0 && nextDim !== 1) return null;
      if (ch === "/" && Math.abs(right.v) <= 1e-12) return null;
      left = { v: ch === "*" ? left.v * right.v : left.v / right.v, dim: nextDim };
    }
    return left;
  };
  const parseMathFn = (fn: "calc" | "min" | "max" | "clamp" | "abs"): MediaCalcVal | null => {
    const args: (MediaCalcVal | { none: true })[] = [];
    while (true) {
      skipWs();
      if (fn === "clamp" && (args.length === 0 || args.length === 2) && /^none(?![a-z0-9_-])/i.test(s.slice(pos))) {
        pos += 4;
        args.push({ none: true });
      } else {
        const arg = parseExpr();
        if (!arg) return null;
        args.push(arg);
      }
      skipWs();
      if (s[pos] === ",") { pos++; continue; }
      if (s[pos] === ")") { pos++; break; }
      return null;
    }
    if (fn === "calc") return args.length === 1 && !("none" in args[0]!) ? args[0]! : null;
    if (fn === "abs") return args.length === 1 && !("none" in args[0]!) ? { v: Math.abs(args[0]!.v), dim: args[0]!.dim } : null;
    if (fn === "clamp") {
      if (args.length !== 3 || "none" in args[1]!) return null;
      const present = args.filter((a): a is MediaCalcVal => !("none" in a));
      const commonDim: 0 | 1 = present.some((a) => a.dim === 1) ? 1 : 0;
      for (const a of present) {
        if (a.dim !== commonDim && !(a.dim === 0 && Math.abs(a.v) <= 1e-12)) return null;
      }
      const lo = "none" in args[0]! ? -Infinity : args[0]!.v;
      const mid = args[1]!.v;
      const hi = "none" in args[2]! ? Infinity : args[2]!.v;
      return { v: Math.max(lo, Math.min(mid, hi)), dim: commonDim };
    }
    if (!args.length || args.some((a) => "none" in a)) return null;
    const vals = args as MediaCalcVal[];
    const commonDim: 0 | 1 = vals.some((a) => a.dim === 1) ? 1 : 0;
    for (const a of vals) {
      if (a.dim !== commonDim && !(a.dim === 0 && Math.abs(a.v) <= 1e-12)) return null;
    }
    if (fn === "min") return { v: Math.min(...vals.map((a) => a.v)), dim: commonDim };
    return { v: Math.max(...vals.map((a) => a.v)), dim: commonDim };
  };
  const parseUnary = (): MediaCalcVal | null => {
    skipWs();
    if (s[pos] === "+") { pos++; return parseUnary(); }
    if (s[pos] === "-") { pos++; const inner = parseUnary(); return inner ? { v: -inner.v, dim: inner.dim } : null; }
    const fnM = /^(calc|min|max|clamp|abs)\s*\(/i.exec(s.slice(pos));
    if (fnM) {
      pos += fnM[0].length;
      return parseMathFn(fnM[1]!.toLowerCase() as "calc" | "min" | "max" | "clamp" | "abs");
    }
    if (s[pos] === "(") {
      pos++;
      const inner = parseExpr();
      skipWs();
      if (!inner || s[pos] !== ")") return null;
      pos++;
      return inner;
    }
    const start = pos;
    while (pos < s.length && /[0-9a-zA-Z.%_+-]/.test(s[pos]!)) {
      if (
        (s[pos] === "+" || s[pos] === "-") &&
        !(pos >= start + 2 && (s[pos - 1] === "e" || s[pos - 1] === "E") && /[0-9.]/.test(s[pos - 2]!))
      ) {
        break;
      }
      pos++;
    }
    const tok = s.slice(start, pos);
    if (!tok) return null;
    return parseMediaLeaf(tok, env);
  };
  const res = parseExpr();
  skipWs();
  if (!res || pos !== s.length || !Number.isFinite(res.v)) return null;
  return res;
}

function px(v: string, env: { width: number; height: number } = { width: NaN, height: NaN }): number | null {
  const res = evalMediaExpr(v, env);
  if (!res) return null;
  if (res.dim === 1) return res.v;
  return Math.abs(res.v) <= 1e-12 ? 0 : null;
}

const FIXED: Record<string, string> = {
  "prefers-color-scheme": "light", "prefers-reduced-motion": "no-preference", "prefers-contrast": "no-preference", "forced-colors": "none",
  "hover": "hover", "any-hover": "hover", "pointer": "fine", "any-pointer": "fine", "orientation": "", "display-mode": "browser", "color-gamut": "srgb",
  "scripting": "enabled", "update": "fast", "prefers-reduced-transparency": "no-preference", "inverted-colors": "none", "dynamic-range": "standard",
  "video-dynamic-range": "standard", "overflow-block": "scroll", "overflow-inline": "scroll", "prefers-reduced-data": "no-preference",
};
function ratio(v: string, env: { width: number; height: number } = { width: NaN, height: NaN }): number | null {
  const s = stripComments(v).trim();
  const frac = /^([\d.]+)\s*\/\s*([\d.]+)$/.exec(s);
  if (frac) {
    const a = parseFloat(frac[1]!);
    const b = parseFloat(frac[2]!);
    return b > 0 ? a / b : null;
  }
  const ev = evalMediaExpr(s, env);
  if (ev && ev.dim === 0 && ev.v > 0) return ev.v;
  return null;
}

type RangeOp = "<=" | ">=" | "<" | ">" | "=";
function parseRangeFeature(f: string): { left?: string; op1?: RangeOp; name: "width" | "height" | "aspect-ratio"; op2?: RangeOp; right?: string } | null {
  const ops: { pos: number; len: number; op: RangeOp }[] = [];
  let depth = 0;
  for (let i = 0; i < f.length; i++) {
    const c = f[i]!;
    if (c === "(") depth++;
    else if (c === ")") depth = Math.max(0, depth - 1);
    else if (depth === 0) {
      if ((c === "<" || c === ">") && f[i + 1] === "=") {
        ops.push({ pos: i, len: 2, op: (c + "=") as RangeOp });
        i++;
      } else if (c === "<" || c === ">" || c === "=") {
        ops.push({ pos: i, len: 1, op: c as RangeOp });
      }
    }
  }
  const isName = (s: string): s is "width" | "height" | "aspect-ratio" =>
    s === "width" || s === "height" || s === "aspect-ratio";
  if (ops.length === 1) {
    const o = ops[0]!;
    const a = f.slice(0, o.pos).trim();
    const b = f.slice(o.pos + o.len).trim();
    if (!a || !b) return null;
    if (isName(a)) return { name: a, op2: o.op, right: b };
    if (isName(b)) return { left: a, op1: o.op, name: b };
    return null;
  }
  if (ops.length === 2) {
    const o1 = ops[0]!, o2 = ops[1]!;
    const a = f.slice(0, o1.pos).trim();
    const mid = f.slice(o1.pos + o1.len, o2.pos).trim();
    const b = f.slice(o2.pos + o2.len).trim();
    if (!a || !b || !isName(mid)) return null;
    const lt1 = o1.op === "<" || o1.op === "<=", lt2 = o2.op === "<" || o2.op === "<=";
    const gt1 = o1.op === ">" || o1.op === ">=", gt2 = o2.op === ">" || o2.op === ">=";
    if (!((lt1 && lt2) || (gt1 && gt2))) return null;
    return { left: a, op1: o1.op, name: mid, op2: o2.op, right: b };
  }
  return null;
}

function feature(f: string, env: Env, msgs?: Messages, at = ""): boolean {
  if (FIXED.orientation === "") FIXED.orientation = "";
  const range = parseRangeFeature(f);
  if (range) {
    const isRatio = range.name === "aspect-ratio";
    const val = isRatio ? (env.height > 0 ? env.width / env.height : 0) : range.name === "width" ? env.width : env.height;
    const parseBound = (raw: string) => (isRatio ? ratio(raw, env) : px(raw, env));
    const cmp = (a: number, op: string, b: number) => (op === "<" ? a < b : op === "<=" ? a <= b : op === ">" ? a > b : op === ">=" ? a >= b : Math.abs(a - b) < 1e-6);
    let ok = true;
    if (range.left !== undefined) { const a = parseBound(range.left); if (a === null) return false; ok = ok && cmp(a, range.op1!, val); }
    if (range.right !== undefined) { const b = parseBound(range.right); if (b === null) return false; ok = ok && cmp(val, range.op2!, b); }
    return ok;
  }
  const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
  if (!m) { msgs?.add(at, "media feature not read: (" + f + ")"); return false; }
  const name = m[1]!, v = (m[2] ?? "").trim();
  const dim = /^(min-|max-)?(device-)?(width|height)$/.exec(name);
  if (dim) {
    const val = dim[3] === "width" ? env.width : env.height;
    if (!v) return val > 0;
    const n = px(v, env);
    if (n === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    return dim[1] === "min-" ? val >= n : dim[1] === "max-" ? val <= n : val === n;
  }
  const ar = /^(min-|max-)?(device-)?aspect-ratio$/.exec(name);
  if (ar) {
    const val = env.height > 0 ? env.width / env.height : 0;
    if (!v) return val > 0;
    const n = ratio(v, env);
    if (n === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    return ar[1] === "min-" ? val >= n - 1e-6 : ar[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  if (name === "orientation") return v === (env.height >= env.width ? "portrait" : "landscape");
  if (/^(min-|max-)?(-webkit-)?(device-pixel-ratio|resolution)$/.test(name) || name === "-webkit-min-device-pixel-ratio" || name === "-webkit-max-device-pixel-ratio") {
    const rm = /^([+-]?(?:\d+\.?\d*|\.\d+))\s*(dpi|dpcm|dppx|x)?$/i.exec(v);
    if (!rm) return false;
    let n = parseFloat(rm[1]!);
    const u = (rm[2] ?? "").toLowerCase();
    if (u === "dpi") n /= 96;
    else if (u === "dpcm") n = (n * 2.54) / 96;
    return /min/.test(name) ? 1 >= n - 1e-6 : /max/.test(name) ? 1 <= n + 1e-6 : Math.abs(1 - n) < 1e-6;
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
export function widthBounds(media: string[], envHeight = 844): number[] {
  const bounds = new Set<number>();
  const addBound = (v: number | null, op: "min" | "max" | RangeOp, widthOnRight: boolean) => {
    if (v === null || !Number.isFinite(v)) return;
    if (op === "min") { bounds.add(Math.ceil(v)); return; }
    if (op === "max") { bounds.add(Math.floor(v) + 1); return; }
    if (op === "=") { bounds.add(Math.ceil(v)); bounds.add(Math.floor(v) + 1); return; }
    if (widthOnRight) {
      bounds.add(op === "<=" || op === ">" ? Math.ceil(v) : Math.floor(v) + 1);
    } else {
      bounds.add(op === ">=" || op === "<" ? Math.ceil(v) : Math.floor(v) + 1);
    }
  };
  const evalEnv = { width: NaN, height: envHeight };
  const addStaticSubBounds = (expr: string, op: "min" | "max" | RangeOp, widthOnRight: boolean) => {
    const direct = px(expr, evalEnv);
    if (direct !== null) {
      addBound(direct, op, widthOnRight);
      return;
    }
    // Viewport-width-dependent bounds (e.g. `clamp(400px, 70vw, 600px)`): seed static numeric sub-bounds.
    const re = /\b(\d+(?:\.\d+)?|\.\d+)(px|em|rem|in|cm|mm|pt|pc|q)\b/gi;
    let m: RegExpExecArray | null;
    while ((m = re.exec(expr))) {
      const v = px(m[0]!, evalEnv);
      if (v !== null) addBound(v, op, widthOnRight);
    }
  };
  const scanParens = (s: string) => {
    let d = 0, start = -1;
    for (let i = 0; i < s.length; i++) {
      const c = s[i]!;
      if (c === "(") { if (d === 0) start = i; d++; }
      else if (c === ")") {
        d--;
        if (d === 0 && start >= 0) {
          const inner = s.slice(start + 1, i).trim();
          const range = parseRangeFeature(inner);
          if (range && range.name === "width") {
            if (range.left !== undefined) addStaticSubBounds(range.left, range.op1!, true);
            if (range.right !== undefined) addStaticSubBounds(range.right, range.op2!, false);
          } else {
            const mm = /^(min-|max-)?(?:device-)?width\s*:\s*(.+)$/.exec(inner);
            if (mm) {
              const kind = mm[1] === "min-" ? "min" : mm[1] === "max-" ? "max" : "=";
              addStaticSubBounds(mm[2]!.trim(), kind, false);
            } else if (inner.includes("(")) {
              scanParens(inner);
            }
          }
          start = -1;
        }
      }
    }
  };
  const vwQueries = new Set<string>();
  for (const text of media) {
    const cleaned = stripComments(text).toLowerCase();
    scanParens(cleaned);
    if (/(?:s|l|d)?(?:vw|vi|vmin|vmax)\b|\borientation\b|\baspect-ratio\b/i.test(cleaned)) {
      vwQueries.add(cleaned);
    }
  }
  if (vwQueries.size > 0) {
    // Exact integer crossing discovery for viewport-width-dependent queries (e.g. `width < calc(50vw + 200px)` -> 400).
    const samples: number[] = [];
    for (let w = 1; w <= 2000; w += 4) samples.push(w);
    for (const b of bounds) {
      if (b > 1 && b <= 2000) samples.push(b - 1, b);
    }
    const sortedSamples = [...new Set(samples)].sort((a, b) => a - b);
    for (const q of vwQueries) {
      const evalAt = (w: number) => mediaMatches(q, { width: w, height: envHeight });
      let prevW = sortedSamples[0]!;
      let prevVal = evalAt(prevW);
      for (let i = 1; i < sortedSamples.length; i++) {
        const curW = sortedSamples[i]!;
        const curVal = evalAt(curW);
        if (curVal !== prevVal) {
          let lo = prevW, hi = curW;
          while (hi - lo > 1) {
            const mid = (lo + hi) >> 1;
            if (evalAt(mid) === prevVal) lo = mid;
            else hi = mid;
          }
          bounds.add(hi);
        }
        prevW = curW;
        prevVal = curVal;
      }
    }
  }
  return [...bounds].filter((b) => b > 0).sort((a, b) => a - b);
}
export function widthRanges(media: string[], base: number, widths: number[], extraBounds: number[] = [], envHeight = 844): WidthRange[] {
  const list: WidthRange[] = [];
  const allBounds = [...new Set([...widthBounds(media, envHeight), ...extraBounds])].filter((b) => b > 0).sort((a, b) => a - b);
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
