// Media queries at one viewport (M1: a page read at one width; M2 turns width conditions into ranges).
import type { Messages } from "./messages.ts";

/** seen: every media query text read (whether it holds or not), for the width ranges */
/** scheme: the preferred colour scheme (prefers-color-scheme), light unless a dark read asks; mediaRules: every @media
 *  rule's query an author sheet has, matching or not (the resolver's darkRule looks at CSSMediaRules only);
 *  deferHeightQueries: when true, height/orientation/aspect-ratio queries stay symbolic instead of freezing at
 *  env.height; mediaPredicates: canonical `media:...` predicate keys forced true during a media-state read. */
export type Env = {
  width: number;
  height: number;
  seen?: string[];
  scheme?: "light" | "dark";
  mediaRules?: string[];
  deferHeightQueries?: boolean;
  mediaPredicates?: Set<string>;
};

/** Strip CSS block comments, keeping token separation per CSS Syntax 3. */
function stripComments(s: string): string {
  return s.replace(/\/\*[\s\S]*?\*\//g, " ");
}

/** Whether a media query list holds at env. Unknown features count false and give a message. */
export function mediaMatches(q: string, env: Env, msgs?: Messages, at = ""): boolean {
  env.seen?.push(q);
  if (env.deferHeightQueries) {
    const sym = evalSymbolicMedia(q, env, msgs, at);
    if (typeof sym === "boolean") return sym;
    if (!env.mediaPredicates) return false;
    return env.mediaPredicates.has("media:" + serializeMediaPred(sym));
  }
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
type RangeFeature = "width" | "height" | "aspect-ratio" | "color";
const COLOR_BITS = 8;

// Bits per color component are an integer, including zero for monochrome.
function colorBits(raw: string): number | null {
  return /^[+-]?\d+$/.test(raw) && Number.isSafeInteger(Number(raw)) ? Number(raw) : null;
}

function parseRangeFeature(f: string): { left?: string; op1?: RangeOp; name: RangeFeature; op2?: RangeOp; right?: string } | null {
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
  const isName = (s: string): s is RangeFeature =>
    s === "width" || s === "height" || s === "aspect-ratio" || s === "color";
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
    const val = isRatio ? (env.height > 0 ? env.width / env.height : 0) : range.name === "color" ? COLOR_BITS : env[range.name];
    const parseBound = (raw: string) => isRatio ? ratio(raw, env) : range.name === "color" ? colorBits(raw) : px(raw, env);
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
  if (name === "color" || name === "min-color" || name === "max-color") {
    if (!v) return name === "color" && COLOR_BITS > 0;
    const bits = colorBits(v);
    if (bits === null) return false;
    return name === "min-color" ? COLOR_BITS >= bits : name === "max-color" ? COLOR_BITS <= bits : COLOR_BITS === bits;
  }
  if (name in FIXED) {
    const fixed = name === "prefers-color-scheme" ? env.scheme ?? "light" : FIXED[name];
    return v ? fixed === v : fixed !== "none" && fixed !== "no-preference";
  }
  msgs?.add(at, "media feature not read: (" + f + ")");
  return false;
}

/** Whether a media query list depends on `prefers-color-scheme` (e.g. `(prefers-color-scheme: dark)` or `not (prefers-color-scheme: light)`). */
export function hasColorSchemeQuery(q: string): boolean {
  const cleaned = stripComments(q);
  return /\bprefers-color-scheme\s*:\s*(?:dark|light)\b/i.test(cleaned);
}

/** Whether a media query list depends on viewport `height`, `orientation`, or `aspect-ratio`
 *  (colon, boolean, or Media Queries 4 range syntax). */
export function hasViewportHeightOrOrientationQuery(q: string): boolean {
  const cleaned = stripComments(q);
  return (
    /\b(?:min-|max-)?(?:device-)?height\s*(?::|\))/i.test(cleaned) ||
    /\b(?:min-|max-)?(?:device-)?aspect-ratio\s*(?::|\))/i.test(cleaned) ||
    /\borientation\s*(?::|\))/i.test(cleaned) ||
    /(?:[<>=]\s*height\b|\bheight\s*[<>=])/i.test(cleaned) ||
    /(?:[<>=]\s*aspect-ratio\b|\baspect-ratio\s*[<>=])/i.test(cleaned)
  );
}

export type MediaCmpOp = "<" | "<=" | ">" | ">=" | "==";
export type MediaPredAtom =
  | { kind: "o"; val: "portrait" | "landscape" }
  | { kind: "h"; op: MediaCmpOp; val: number }
  | { kind: "ar"; op: MediaCmpOp; num: number; den: number };

export type MediaPred =
  | MediaPredAtom
  | { kind: "not"; inner: MediaPred }
  | { kind: "and"; items: MediaPred[] }
  | { kind: "or"; items: MediaPred[] };

function cleanPredNum(x: number): number {
  const r = Math.round(x * 1e4) / 1e4;
  return Object.is(r, -0) ? 0 : r;
}

function fmtPredNum(x: number): string {
  const r = cleanPredNum(x);
  return Number.isInteger(r) ? String(r) : String(r);
}

function flipCmpOp(op: RangeOp): MediaCmpOp {
  if (op === "<") return ">";
  if (op === "<=") return ">=";
  if (op === ">") return "<";
  if (op === ">=") return "<=";
  return "==";
}

function normCmpOp(op: RangeOp): MediaCmpOp {
  return op === "=" ? "==" : op;
}

function negateCmpOp(op: MediaCmpOp): MediaCmpOp | null {
  if (op === "<") return ">=";
  if (op === "<=") return ">";
  if (op === ">") return "<=";
  if (op === ">=") return "<";
  return null;
}

function parseRatioFrac(v: string, env: { width: number; height: number }): { num: number; den: number } | null {
  const s = stripComments(v).trim();
  const frac = /^([\d.]+)\s*\/\s*([\d.]+)$/.exec(s);
  if (frac) {
    const a = Number.parseFloat(frac[1]!);
    const b = Number.parseFloat(frac[2]!);
    if (Number.isFinite(a) && Number.isFinite(b) && a > 0 && b > 0) {
      return { num: cleanPredNum(a), den: cleanPredNum(b) };
    }
    return null;
  }
  const ev = evalMediaExpr(s, env);
  if (ev && ev.dim === 0 && ev.v > 0) return { num: cleanPredNum(ev.v), den: 1 };
  return null;
}

function predRank(p: MediaPred): number {
  if (p.kind === "o") return 0;
  if (p.kind === "h") return 1;
  if (p.kind === "ar") return 2;
  if (p.kind === "not") return 3;
  if (p.kind === "and") return 4;
  return 5;
}

/** Serialize a symbolic media predicate into a canonical colon-free, space-free token
 *  (e.g. `o=landscape&h>=760`, `o=portrait&h<=920`, `h<=680`, `ar>=16/9`). */
export function serializeMediaPred(p: MediaPred): string {
  switch (p.kind) {
    case "o":
      return `o=${p.val}`;
    case "h":
      return `h${p.op}${fmtPredNum(p.val)}`;
    case "ar":
      return p.den === 1 ? `ar${p.op}${fmtPredNum(p.num)}` : `ar${p.op}${fmtPredNum(p.num)}/${fmtPredNum(p.den)}`;
    case "not": {
      const s = serializeMediaPred(p.inner);
      return p.inner.kind === "and" || p.inner.kind === "or" || p.inner.kind === "not" ? `!(${s})` : `!(${s})`;
    }
    case "and":
      return p.items.map((it) => (it.kind === "or" ? `(${serializeMediaPred(it)})` : serializeMediaPred(it))).join("&");
    case "or":
      return p.items.map((it) => serializeMediaPred(it)).join("|");
  }
}

function predNot(x: boolean | MediaPred): boolean | MediaPred {
  if (typeof x === "boolean") return !x;
  if (x.kind === "not") return x.inner;
  if (x.kind === "o") return { kind: "o", val: x.val === "portrait" ? "landscape" : "portrait" };
  if (x.kind === "h") {
    const neg = negateCmpOp(x.op);
    if (neg) return { kind: "h", op: neg, val: x.val };
  }
  if (x.kind === "ar") {
    const neg = negateCmpOp(x.op);
    if (neg) return { kind: "ar", op: neg, num: x.num, den: x.den };
  }
  return { kind: "not", inner: x };
}

function predAnd(xs: (boolean | MediaPred)[]): boolean | MediaPred {
  const flat: MediaPred[] = [];
  for (const x of xs) {
    if (x === false) return false;
    if (x === true) continue;
    if (x.kind === "and") flat.push(...x.items);
    else flat.push(x);
  }
  if (!flat.length) return true;
  const byKey = new Map<string, MediaPred>();
  for (const item of flat) byKey.set(serializeMediaPred(item), item);
  const uniq = [...byKey.values()].sort(
    (a, b) => predRank(a) - predRank(b) || serializeMediaPred(a).localeCompare(serializeMediaPred(b)),
  );
  if (uniq.length === 1) return uniq[0]!;
  return { kind: "and", items: uniq };
}

function predOr(xs: (boolean | MediaPred)[]): boolean | MediaPred {
  const flat: MediaPred[] = [];
  for (const x of xs) {
    if (x === true) return true;
    if (x === false) continue;
    if (x.kind === "or") flat.push(...x.items);
    else flat.push(x);
  }
  if (!flat.length) return false;
  const byKey = new Map<string, MediaPred>();
  for (const item of flat) byKey.set(serializeMediaPred(item), item);
  const uniq = [...byKey.values()].sort(
    (a, b) => predRank(a) - predRank(b) || serializeMediaPred(a).localeCompare(serializeMediaPred(b)),
  );
  if (uniq.length === 1) return uniq[0]!;
  return { kind: "or", items: uniq };
}

/** Combine two symbolic media predicates into a simplified canonical conjunction. */
export function combineMediaPreds(a: MediaPred, b: MediaPred): boolean | MediaPred {
  const combined = predAnd([a, b]);
  if (typeof combined === "boolean") return combined;
  if (!isMediaPredSatisfiable(combined, [a, b])) return false;
  // Drop any conjunct already implied by the remaining conjuncts (e.g. `h<=680 & h<=920` -> `h<=680`).
  if (combined.kind === "and" && combined.items.length > 1) {
    const kept = [...combined.items];
    for (let i = kept.length - 1; i >= 0; i--) {
      if (kept.length <= 1) break;
      const others = kept.filter((_, idx) => idx !== i);
      const rest = others.length === 1 ? others[0]! : ({ kind: "and", items: others } as MediaPred);
      if (mediaPredImplies(rest, kept[i]!, [a, b])) kept.splice(i, 1);
    }
    return kept.length === 1 ? kept[0]! : { kind: "and", items: kept };
  }
  return combined;
}

function evalSymbolicFeature(f: string, env: Env, msgs?: Messages, at = ""): boolean | MediaPred {
  const staticEnv = { width: env.width, height: NaN };
  const range = parseRangeFeature(f);
  if (range) {
    if (range.name === "height") {
      const atoms: MediaPred[] = [];
      if (range.left !== undefined) {
        const a = px(range.left, staticEnv);
        if (a === null) return false;
        atoms.push({ kind: "h", op: flipCmpOp(range.op1!), val: cleanPredNum(a) });
      }
      if (range.right !== undefined) {
        const b = px(range.right, staticEnv);
        if (b === null) return false;
        atoms.push({ kind: "h", op: normCmpOp(range.op2!), val: cleanPredNum(b) });
      }
      return predAnd(atoms);
    }
    if (range.name === "aspect-ratio") {
      const atoms: MediaPred[] = [];
      if (range.left !== undefined) {
        const a = parseRatioFrac(range.left, staticEnv);
        if (a === null) return false;
        atoms.push({ kind: "ar", op: flipCmpOp(range.op1!), num: a.num, den: a.den });
      }
      if (range.right !== undefined) {
        const b = parseRatioFrac(range.right, staticEnv);
        if (b === null) return false;
        atoms.push({ kind: "ar", op: normCmpOp(range.op2!), num: b.num, den: b.den });
      }
      return predAnd(atoms);
    }
    return feature(f, env, msgs, at);
  }
  const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
  if (!m) { msgs?.add(at, "media feature not read: (" + f + ")"); return false; }
  const name = m[1]!, v = (m[2] ?? "").trim();
  const hDim = /^(min-|max-)?(device-)?height$/.exec(name);
  if (hDim) {
    if (!v) return true;
    const n = px(v, staticEnv);
    if (n === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    const op: MediaCmpOp = hDim[1] === "min-" ? ">=" : hDim[1] === "max-" ? "<=" : "==";
    return { kind: "h", op, val: cleanPredNum(n) };
  }
  const ar = /^(min-|max-)?(device-)?aspect-ratio$/.exec(name);
  if (ar) {
    if (!v) return true;
    const r = parseRatioFrac(v, staticEnv);
    if (r === null) { msgs?.add(at, "media value not read: (" + f + ")"); return false; }
    const op: MediaCmpOp = ar[1] === "min-" ? ">=" : ar[1] === "max-" ? "<=" : "==";
    return { kind: "ar", op, num: r.num, den: r.den };
  }
  if (name === "orientation") {
    if (!v) return true;
    if (v === "portrait" || v === "landscape") return { kind: "o", val: v };
    return false;
  }
  return feature(f, env, msgs, at);
}

function evalSymbolicCondition(s: string, env: Env, msgs?: Messages, at = ""): boolean | MediaPred {
  s = s.trim();
  if (s.startsWith("not ")) return predNot(evalSymbolicCondition(s.slice(4), env, msgs, at));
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
  const vals = parts.map((p) =>
    /^\s*\(|^\s*not\s|\s(and|or)\s/.test(p) && !/^[a-z-]+\s*:/.test(p.trim())
      ? evalSymbolicCondition(p, env, msgs, at)
      : evalSymbolicFeature(p.trim(), env, msgs, at),
  );
  if (ops.includes("or")) return predOr(vals);
  return predAnd(vals);
}

function evalSymbolicQuery(q: string, env: Env, msgs?: Messages, at = ""): boolean | MediaPred {
  let s = q.toLowerCase().trim();
  let not = false;
  if (s.startsWith("not ")) { not = true; s = s.slice(4).trim(); }
  if (s.startsWith("only ")) s = s.slice(5).trim();
  const m = /^(all|screen|print|speech|tv|projection|handheld)\b\s*(?:and\s+)?/.exec(s);
  let typeOk = true;
  if (m) { typeOk = m[1] === "all" || m[1] === "screen"; s = s.slice(m[0].length); }
  const ok: boolean | MediaPred = !typeOk ? false : s === "" ? true : evalSymbolicCondition(s, env, msgs, at);
  return not ? predNot(ok) : ok;
}

/** Partially evaluate a media query list at fixed `(env.width, env.scheme)` while keeping
 *  height/orientation/aspect-ratio conditions symbolic. */
export function evalSymbolicMedia(q: string, env: Env, msgs?: Messages, at = ""): boolean | MediaPred {
  const cleaned = stripComments(q).trim();
  const list = splitTopComma(cleaned);
  if (!list.length || (list.length === 1 && list[0] === "")) return true;
  const res = predOr(list.map((one) => evalSymbolicQuery(one.trim(), env, msgs, at)));
  if (typeof res === "boolean") return res;
  if (!isMediaPredSatisfiable(res, [res])) return false;
  const neg = predNot(res);
  if (typeof neg !== "boolean" && !isMediaPredSatisfiable(neg, [res])) return true;
  return res;
}

/** Evaluate a symbolic predicate at concrete viewport `(w, h)`. */
export function evalMediaPredAt(p: MediaPred, w: number, h: number): boolean {
  switch (p.kind) {
    case "o":
      return p.val === "portrait" ? h >= w : w > h;
    case "h":
      return p.op === "<" ? h < p.val : p.op === "<=" ? h <= p.val : p.op === ">" ? h > p.val : p.op === ">=" ? h >= p.val : Math.abs(h - p.val) < 1e-6;
    case "ar": {
      if (h <= 0) return false;
      const ar = w / h;
      const target = p.num / p.den;
      return p.op === "<" ? ar < target - 1e-9 : p.op === "<=" ? ar <= target + 1e-6 : p.op === ">" ? ar > target + 1e-9 : p.op === ">=" ? ar >= target - 1e-6 : Math.abs(ar - target) < 1e-6;
    }
    case "not":
      return !evalMediaPredAt(p.inner, w, h);
    case "and":
      return p.items.every((it) => evalMediaPredAt(it, w, h));
    case "or":
      return p.items.some((it) => evalMediaPredAt(it, w, h));
  }
}

function collectPredThresholds(preds: MediaPred[]): { heights: number[]; ratios: number[] } {
  const hs = new Set<number>([100, 600, 844, 1024, 1600]);
  const rs = new Set<number>([1]);
  const walk = (p: MediaPred) => {
    if (p.kind === "h") hs.add(p.val);
    else if (p.kind === "ar") rs.add(p.num / p.den);
    else if (p.kind === "not") walk(p.inner);
    else if (p.kind === "and" || p.kind === "or") for (const it of p.items) walk(it);
  };
  for (const p of preds) walk(p);
  return { heights: [...hs].filter((x) => x > 0).sort((a, b) => a - b), ratios: [...rs].filter((x) => x > 0).sort((a, b) => a - b) };
}

function samplePointsForPreds(preds: MediaPred[], wMin = 0, wMax: number | null = null): { w: number; h: number }[] {
  const { heights, ratios } = collectPredThresholds(preds);
  const hSamples = new Set<number>();
  const hBounds = [0, ...heights, (heights[heights.length - 1] ?? 1000) + 1000];
  for (let i = 0; i < hBounds.length; i++) {
    const cur = hBounds[i]!;
    if (cur > 0) hSamples.add(cur);
    if (i + 1 < hBounds.length) {
      const mid = (cur + hBounds[i + 1]!) / 2;
      if (mid > 0) hSamples.add(mid);
    }
  }
  const loW = Math.max(1, wMin);
  const hiW = wMax !== null ? Math.max(loW, wMax) : Math.max(4000, (heights[heights.length - 1] ?? 1000) * (ratios[ratios.length - 1] ?? 1) + 1000);
  const pts: { w: number; h: number }[] = [];
  for (const h of hSamples) {
    const wCrits = new Set<number>([loW, hiW]);
    for (const r of ratios) {
      const w = h * r;
      if (w >= loW && w <= hiW) wCrits.add(w);
    }
    const sortedW = [...wCrits].sort((a, b) => a - b);
    const wSamples = new Set<number>();
    for (let i = 0; i < sortedW.length; i++) {
      const cur = sortedW[i]!;
      wSamples.add(cur);
      if (i + 1 < sortedW.length) {
        const next = sortedW[i + 1]!;
        if (next - cur > 1e-6) wSamples.add((cur + next) / 2);
      }
    }
    for (const w of wSamples) pts.push({ w, h });
  }
  return pts;
}

/** Whether symbolic predicate `p` can hold at any viewport `(w, h)` within width bounds `[wMin, wMax]`. */
export function isMediaPredSatisfiable(p: MediaPred, contextPreds: MediaPred[] = [p], wMin = 0, wMax: number | null = null): boolean {
  const pts = samplePointsForPreds([...contextPreds, p], wMin, wMax);
  return pts.some(({ w, h }) => evalMediaPredAt(p, w, h));
}

/** Whether `a` logically implies `b` at every viewport `(w, h)` within width bounds `[wMin, wMax]`. */
export function mediaPredImplies(a: MediaPred, b: MediaPred, contextPreds: MediaPred[] = [a, b], wMin = 0, wMax: number | null = null): boolean {
  const pts = samplePointsForPreds([...contextPreds, a, b], wMin, wMax);
  return pts.every(({ w, h }) => !evalMediaPredAt(a, w, h) || evalMediaPredAt(b, w, h));
}

/** Extract distinct canonical runtime `media:...` predicates from media queries at fixed `(width, scheme)`,
 *  preserving stylesheet declaration order (capped at `maxPreds`). */
export function extractMediaPredicates(
  queries: string[],
  env: { width: number; height: number; scheme?: "light" | "dark" },
  maxPreds = 16,
): { key: string; pred: MediaPred }[] {
  const out: { key: string; pred: MediaPred }[] = [];
  const seen = new Set<string>();
  for (const q of queries) {
    if (!hasViewportHeightOrOrientationQuery(q)) continue;
    const sym = evalSymbolicMedia(q, env);
    if (typeof sym === "boolean") continue;
    const key = "media:" + serializeMediaPred(sym);
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ key, pred: sym });
    if (out.length >= maxPreds) break;
  }
  return out;
}

/** (M2) The width ranges a page's media texts make, as the resolver's breakpoints() reads them: each min-width,
 *  max-width or range-syntax width bound an integer boundary b (the predicate changes between b-1 and b); em and rem
 *  count 16px. Fractional boundaries also carry optional exact metadata (`minExact`/`maxExact`/`minExclusive`/`maxExclusive`)
 *  while preserving integer `min`/`max` for legacy Page JSON consumers. */
export type WidthRange = {
  min: number;
  max: number | null;
  at: number;
  base: boolean;
  minExact?: number;
  maxExact?: number | null;
  minExclusive?: boolean;
  maxExclusive?: boolean;
};

type WidthCut = { before: boolean; after: boolean };
type AffineVal = { a: number; b: number; dim: 0 | 1 }; // a * width + b

const MAX_AFFINE_BRANCHES = 64;
const cleanBound = (x: number): number => {
  const r = Math.round(x * 1e6) / 1e6;
  return Object.is(r, -0) ? 0 : r;
};
const isIntBound = (x: number): boolean => Math.abs(x - Math.round(x)) < 1e-6;

function dedupAffine(xs: AffineVal[]): AffineVal[] {
  const out: AffineVal[] = [];
  for (const x of xs) {
    if (!Number.isFinite(x.a) || !Number.isFinite(x.b)) continue;
    if (!out.some((y) => y.dim === x.dim && Math.abs(y.a - x.a) < 1e-11 && Math.abs(y.b - x.b) < 1e-9)) {
      out.push(x);
      if (out.length >= MAX_AFFINE_BRANCHES) break;
    }
  }
  return out;
}

function parseMediaAffineLeaf(tok: string, envHeight: number, side: "lo" | "hi"): AffineVal[] | null {
  const numM = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.exec(tok);
  if (numM) {
    const n = Number.parseFloat(tok);
    return Number.isFinite(n) ? [{ a: 0, b: n, dim: 0 }] : null;
  }
  const lenM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px|em|rem|in|cm|mm|pt|pc|q|(?:s|l|d)?(?:vw|vh|vi|vb|vmin|vmax))$/i.exec(tok);
  if (!lenM) return null;
  const n = Number.parseFloat(lenM[1]!);
  if (!Number.isFinite(n)) return null;
  const u = lenM[2]!.toLowerCase();
  if (u === "px") return [{ a: 0, b: n, dim: 1 }];
  if (u === "em" || u === "rem") return [{ a: 0, b: n * 16, dim: 1 }];
  if (u === "in") return [{ a: 0, b: n * 96, dim: 1 }];
  if (u === "cm") return [{ a: 0, b: (n * 96) / 2.54, dim: 1 }];
  if (u === "mm") return [{ a: 0, b: (n * 96) / 25.4, dim: 1 }];
  if (u === "pt") return [{ a: 0, b: (n * 96) / 72, dim: 1 }];
  if (u === "pc") return [{ a: 0, b: n * 16, dim: 1 }];
  if (u === "q") return [{ a: 0, b: (n * 96) / 101.6, dim: 1 }];
  const base = u.replace(/^[sld]/, "");
  if (base === "vw" || base === "vi") return [{ a: n / 100, b: 0, dim: 1 }];
  if (base === "vh" || base === "vb") return Number.isFinite(envHeight) ? [{ a: 0, b: (n * envHeight) / 100, dim: 1 }] : null;
  if (!Number.isFinite(envHeight)) return null;
  if (base === "vmin") return side === "lo" ? [{ a: n / 100, b: 0, dim: 1 }] : [{ a: 0, b: (n * envHeight) / 100, dim: 1 }];
  if (base === "vmax") return side === "lo" ? [{ a: 0, b: (n * envHeight) / 100, dim: 1 }] : [{ a: n / 100, b: 0, dim: 1 }];
  return null;
}

/** Piecewise-affine symbolic evaluation of CSS media math expressions in viewport width `w`:
 *  returns candidate linear branches `a * w + b` (for `calc`, `min`, `max`, `clamp`, `abs`, `vw`, `vmin`, `vmax`). */
function evalMediaAffine(raw: string, envHeight: number, side: "lo" | "hi"): AffineVal[] | null {
  const s = stripComments(raw).trim();
  if (!s) return null;
  let pos = 0;
  const skipWs = () => { while (pos < s.length && /\s/.test(s[pos]!)) pos++; };
  const combineAddSub = (xs: AffineVal[], ys: AffineVal[], op: "+" | "-"): AffineVal[] | null => {
    const out: AffineVal[] = [];
    for (const a of xs) {
      for (const b of ys) {
        if (a.dim === b.dim) {
          out.push({ a: op === "+" ? a.a + b.a : a.a - b.a, b: op === "+" ? a.b + b.b : a.b - b.b, dim: a.dim });
        } else if (a.dim === 0 && Math.abs(a.a) <= 1e-12 && Math.abs(a.b) <= 1e-12) {
          out.push({ a: op === "+" ? b.a : -b.a, b: op === "+" ? b.b : -b.b, dim: b.dim });
        } else if (b.dim === 0 && Math.abs(b.a) <= 1e-12 && Math.abs(b.b) <= 1e-12) {
          out.push({ a: a.a, b: a.b, dim: a.dim });
        } else {
          return null;
        }
      }
    }
    return out.length ? dedupAffine(out) : null;
  };
  const combineMulDiv = (xs: AffineVal[], ys: AffineVal[], op: "*" | "/"): AffineVal[] | null => {
    const out: AffineVal[] = [];
    for (const a of xs) {
      for (const b of ys) {
        const nextDim = op === "*" ? a.dim + b.dim : a.dim - b.dim;
        if (nextDim !== 0 && nextDim !== 1) return null;
        if (op === "*") {
          if (Math.abs(a.a) <= 1e-12) out.push({ a: a.b * b.a, b: a.b * b.b, dim: nextDim });
          else if (Math.abs(b.a) <= 1e-12) out.push({ a: b.b * a.a, b: b.b * a.b, dim: nextDim });
          else return null; // quadratic in w
        } else {
          if (Math.abs(b.a) > 1e-12 || Math.abs(b.b) <= 1e-12) return null;
          out.push({ a: a.a / b.b, b: a.b / b.b, dim: nextDim });
        }
      }
    }
    return out.length ? dedupAffine(out) : null;
  };
  const parseExpr = (): AffineVal[] | null => {
    let left = parseTerm();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "+" && ch !== "-") break;
      pos++;
      const right = parseTerm();
      if (!right) return null;
      const next = combineAddSub(left, right, ch);
      if (!next) return null;
      left = next;
    }
    return left;
  };
  const parseTerm = (): AffineVal[] | null => {
    let left = parseUnary();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "*" && ch !== "/") break;
      pos++;
      const right = parseUnary();
      if (!right) return null;
      const next = combineMulDiv(left, right, ch);
      if (!next) return null;
      left = next;
    }
    return left;
  };
  const parseMathFn = (fn: "calc" | "min" | "max" | "clamp" | "abs"): AffineVal[] | null => {
    const args: (AffineVal[] | { none: true })[] = [];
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
    if (fn === "abs") {
      if (args.length !== 1 || "none" in args[0]!) return null;
      return dedupAffine(args[0]!.flatMap((x) => [x, { a: -x.a, b: -x.b, dim: x.dim }]));
    }
    if (fn === "clamp") {
      if (args.length !== 3 || "none" in args[1]!) return null;
      const present = args.filter((a): a is AffineVal[] => !("none" in a)).flat();
      const commonDim: 0 | 1 = present.some((a) => a.dim === 1) ? 1 : 0;
      const norm = present.map((a) => (a.dim === commonDim ? a : (Math.abs(a.a) <= 1e-12 && Math.abs(a.b) <= 1e-12 ? { a: 0, b: 0, dim: commonDim } : null)));
      if (norm.some((a) => a === null)) return null;
      return dedupAffine(norm as AffineVal[]);
    }
    if (!args.length || args.some((a) => "none" in a)) return null;
    const flat = (args as AffineVal[][]).flat();
    const commonDim: 0 | 1 = flat.some((a) => a.dim === 1) ? 1 : 0;
    const norm = flat.map((a) => (a.dim === commonDim ? a : (Math.abs(a.a) <= 1e-12 && Math.abs(a.b) <= 1e-12 ? { a: 0, b: 0, dim: commonDim } : null)));
    if (norm.some((a) => a === null)) return null;
    return dedupAffine(norm as AffineVal[]);
  };
  const parseUnary = (): AffineVal[] | null => {
    skipWs();
    if (s[pos] === "+") { pos++; return parseUnary(); }
    if (s[pos] === "-") {
      pos++;
      const inner = parseUnary();
      return inner ? inner.map((x) => ({ a: -x.a, b: -x.b, dim: x.dim })) : null;
    }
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
    return parseMediaAffineLeaf(tok, envHeight, side);
  };
  const res = parseExpr();
  skipWs();
  if (!res || pos !== s.length) return null;
  return res;
}

/** Algebraically extract candidate positive viewport widths where `width = expr(width)` or a piecewise kink occurs. */
function solveWidthExprRoots(expr: string, envHeight: number): number[] {
  const roots = new Set<number>();
  const hasMinMaxVp = /(?:s|l|d)?(?:vmin|vmax)\b/i.test(expr);
  const sides: ("lo" | "hi")[] = hasMinMaxVp ? ["lo", "hi"] : ["lo"];
  if (hasMinMaxVp && envHeight > 0) roots.add(cleanBound(envHeight));
  for (const side of sides) {
    const branches = evalMediaAffine(expr, envHeight, side);
    if (!branches) continue;
    for (const br of branches) {
      if (br.dim !== 1 && Math.abs(br.a) <= 1e-12 && Math.abs(br.b) <= 1e-12) continue;
      if (br.dim !== 1) continue;
      const denom = 1 - br.a;
      if (Math.abs(denom) <= 1e-12) continue;
      const w = br.b / denom;
      if (!Number.isFinite(w) || w <= 0) continue;
      if (hasMinMaxVp) {
        if (side === "lo" && w > envHeight + 1e-6) continue;
        if (side === "hi" && w < envHeight - 1e-6) continue;
      }
      roots.add(cleanBound(w));
    }
  }
  return [...roots].sort((a, b) => a - b);
}

/** Collect exact real-valued cut points (with left/right inclusivity) for all media queries. */
function collectWidthCuts(media: string[], envHeight = 844, deferHeightQueries = false): Map<number, WidthCut> {
  const cuts = new Map<number, WidthCut>();
  const addCut = (rawV: number | null, before: boolean, after: boolean) => {
    if (rawV === null || !Number.isFinite(rawV)) return;
    const v = cleanBound(rawV);
    if (v <= 0) return;
    const prev = cuts.get(v) ?? { before: false, after: false };
    if (before) prev.before = true;
    if (after) prev.after = true;
    cuts.set(v, prev);
  };
  const addOpCut = (v: number | null, op: "min" | "max" | RangeOp, widthOnRight: boolean) => {
    if (v === null || !Number.isFinite(v)) return;
    if (op === "min") { addCut(v, true, false); return; }
    if (op === "max") { addCut(v, false, true); return; }
    if (op === "=") { addCut(v, true, true); return; }
    if (widthOnRight) {
      // `v <op> width`: `v <= width` / `v > width` transition before v; `v < width` / `v >= width` transition after v.
      if (op === "<=" || op === ">") addCut(v, true, false);
      else addCut(v, false, true);
    } else {
      // `width <op> v`: `width >= v` / `width < v` transition before v; `width > v` / `width <= v` transition after v.
      if (op === ">=" || op === "<") addCut(v, true, false);
      else addCut(v, false, true);
    }
  };

  const evalEnv = { width: NaN, height: envHeight };
  const dynamicQueries = new Map<string, Set<number>>();
  const recordDynCandidate = (q: string, w: number) => {
    if (!Number.isFinite(w) || w <= 0) return;
    let set = dynamicQueries.get(q);
    if (!set) { set = new Set(); dynamicQueries.set(q, set); }
    set.add(cleanBound(w));
  };

  const scanParens = (s: string, fullQuery: string) => {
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
            const handleSide = (expr: string, op: RangeOp, widthOnRight: boolean) => {
              const direct = px(expr, evalEnv);
              if (direct !== null) {
                addOpCut(direct, op, widthOnRight);
                return;
              }
              const solved = solveWidthExprRoots(expr, envHeight);
              if (solved.length > 0) {
                for (const w of solved) recordDynCandidate(fullQuery, w);
                return;
              }
              // Fallback for non-affine viewport-width-dependent expressions: seed static numeric sub-bounds for verification.
              const re = /\b(\d+(?:\.\d+)?|\.\d+)(px|em|rem|in|cm|mm|pt|pc|q)\b/gi;
              let m: RegExpExecArray | null;
              while ((m = re.exec(expr))) {
                const v = px(m[0]!, evalEnv);
                if (v !== null) recordDynCandidate(fullQuery, v);
              }
            };
            if (range.left !== undefined) handleSide(range.left, range.op1!, true);
            if (range.right !== undefined) handleSide(range.right, range.op2!, false);
          } else if (range && range.name === "aspect-ratio") {
            if (!deferHeightQueries) {
              const handleAr = (expr: string) => {
                const r = ratio(expr, evalEnv);
                if (r !== null && envHeight > 0) recordDynCandidate(fullQuery, r * envHeight);
              };
              if (range.left !== undefined) handleAr(range.left);
              if (range.right !== undefined) handleAr(range.right);
            }
          } else {
            const mm = /^(min-|max-)?(?:device-)?width\s*:\s*(.+)$/.exec(inner);
            if (mm) {
              const kind = mm[1] === "min-" ? "min" : mm[1] === "max-" ? "max" : "=";
              const expr = mm[2]!.trim();
              const direct = px(expr, evalEnv);
              if (direct !== null) {
                addOpCut(direct, kind, false);
              } else {
                const solved = solveWidthExprRoots(expr, envHeight);
                if (solved.length > 0) {
                  for (const w of solved) recordDynCandidate(fullQuery, w);
                } else {
                  const re = /\b(\d+(?:\.\d+)?|\.\d+)(px|em|rem|in|cm|mm|pt|pc|q)\b/gi;
                  let m: RegExpExecArray | null;
                  while ((m = re.exec(expr))) {
                    const v = px(m[0]!, evalEnv);
                    if (v !== null) recordDynCandidate(fullQuery, v);
                  }
                }
              }
            } else {
              const ar = /^(min-|max-)?(?:device-)?aspect-ratio\s*:\s*(.+)$/.exec(inner);
              if (ar) {
                if (!deferHeightQueries) {
                  const r = ratio(ar[2]!.trim(), evalEnv);
                  if (r !== null && envHeight > 0) recordDynCandidate(fullQuery, r * envHeight);
                }
              } else if (/^orientation\s*:\s*(portrait|landscape)$/.test(inner)) {
                if (!deferHeightQueries && envHeight > 0) recordDynCandidate(fullQuery, envHeight);
              } else if (inner.includes("(")) {
                scanParens(inner, fullQuery);
              }
            }
          }
          start = -1;
        }
      }
    }
  };

  for (const text of media) {
    const cleaned = stripComments(text).toLowerCase();
    const isDynamic = deferHeightQueries
      ? /(?:s|l|d)?(?:vw|vi|vmin|vmax)\b/i.test(cleaned)
      : /(?:s|l|d)?(?:vw|vi|vmin|vmax)\b|\borientation\b|\baspect-ratio\b/i.test(cleaned);
    if (isDynamic && !dynamicQueries.has(cleaned)) dynamicQueries.set(cleaned, new Set());
    scanParens(cleaned, cleaned);
  }

  if (dynamicQueries.size > 0) {
    const probeDynamic = (q: string, cands: Set<number>) => {
      const schemes: ("light" | "dark")[] = hasColorSchemeQuery(q) ? ["light", "dark"] : ["light"];
      for (const scheme of schemes) {
        const evalAt = (w: number): string | boolean => {
          if (!deferHeightQueries) return mediaMatches(q, { width: w, height: envHeight, scheme });
          const sym = evalSymbolicMedia(q, { width: w, height: envHeight, scheme });
          return typeof sym === "boolean" ? sym : "media:" + serializeMediaPred(sym);
        };
        // 1. Verify every algebraically solved candidate width exactly (catches equality roots like `width = calc(50vw + 201px)` -> 402
        //    and fractional crossings like `400.5` without adding false cuts from inactive min/max/clamp branches).
        for (const c of cands) {
          const eps = 1e-4;
          const vL = c > eps ? evalAt(c - eps) : evalAt(c / 2);
          const v0 = evalAt(c);
          const vR = evalAt(c + eps);
          const diffBefore = vL !== v0;
          const diffAfter = v0 !== vR;
          if (diffBefore || diffAfter) addCut(c, diffBefore, diffAfter);
        }
        // 2. Fallback scan across [1, 2000] for non-affine width-dependent queries.
        const samples: number[] = [];
        for (let w = 1; w <= 2000; w += 4) samples.push(w);
        for (const c of cands) {
          if (c > 1 && c <= 2000) samples.push(Math.max(1, Math.floor(c) - 1), Math.floor(c), Math.ceil(c), Math.ceil(c) + 1);
        }
        for (const b of cuts.keys()) {
          if (b > 1 && b <= 2000) samples.push(Math.max(1, Math.floor(b) - 1), Math.floor(b), Math.ceil(b), Math.ceil(b) + 1);
        }
        const sortedSamples = [...new Set(samples)].filter((w) => w >= 1).sort((a, b) => a - b);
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
            // Refine inside (lo, hi) if the actual crossing isn't at an integer already solved.
            const alreadyIn = [...cuts.keys()].some((k) => k >= lo - 1e-6 && k <= hi + 1e-6);
            if (!alreadyIn) {
              let fLo = lo, fHi = hi;
              for (let iter = 0; iter < 24; iter++) {
                const mid = (fLo + fHi) / 2;
                if (evalAt(mid) === prevVal) fLo = mid;
                else fHi = mid;
              }
              const near = Math.abs(fHi - Math.round(fHi)) < 1e-3 ? Math.round(fHi) : cleanBound(fHi);
              const eps = 1e-4;
              const vL = near > eps ? evalAt(near - eps) : evalAt(near / 2);
              const v0 = evalAt(near);
              const vR = evalAt(near + eps);
              if (vL !== v0 || v0 !== vR) addCut(near, vL !== v0, v0 !== vR);
              else addCut(hi, true, false);
            }
          }
          prevW = curW;
          prevVal = curVal;
        }
      }
    };
    for (const [q, cands] of dynamicQueries) probeDynamic(q, cands);
  }
  return cuts;
}

/** Exact (potentially fractional) critical width boundaries for a page's media queries. */
export function exactWidthBounds(media: string[], envHeight = 844, deferHeightQueries = false): number[] {
  const cuts = collectWidthCuts(media, envHeight, deferHeightQueries);
  return [...cuts.keys()].filter((b) => b > 0).sort((a, b) => a - b);
}

/** Integer viewport width boundaries (legacy contract: each boundary b is where integer widths flip between b-1 and b). */
export function widthBounds(media: string[], envHeight = 844, deferHeightQueries = false): number[] {
  const cuts = collectWidthCuts(media, envHeight, deferHeightQueries);
  const bounds = new Set<number>();
  for (const [v, { before, after }] of cuts) {
    if (before) bounds.add(Math.ceil(v - 1e-9));
    if (after) bounds.add(Math.floor(v + 1e-9) + 1);
  }
  return [...bounds].filter((b) => b > 0).sort((a, b) => a - b);
}

/** Test whether viewport width `w` (integer or fractional) lies inside `r`, honoring optional exact fractional bounds. */
export function inWidthRange(
  w: number,
  r: Pick<WidthRange, "min" | "max" | "minExact" | "maxExact" | "minExclusive" | "maxExclusive">,
): boolean {
  const lo = r.minExact ?? r.min;
  const hi = r.maxExact !== undefined ? r.maxExact : r.max;
  const loOk = r.minExclusive ? w > lo + 1e-9 : w >= lo - 1e-9;
  const hiOk = hi === null ? true : r.maxExclusive ? w < hi - 1e-9 : w <= hi + 1e-9;
  return loOk && hiOk;
}

export function widthRanges(media: string[], base: number, widths: number[], extraBounds: number[] = [], envHeight = 844, deferHeightQueries = false): WidthRange[] {
  const cuts = collectWidthCuts(media, envHeight, deferHeightQueries);
  for (const eb of extraBounds) {
    if (!Number.isFinite(eb) || eb <= 0) continue;
    const v = cleanBound(eb);
    const prev = cuts.get(v) ?? { before: false, after: false };
    prev.before = true;
    cuts.set(v, prev);
  }
  const sorted = [...cuts.entries()].sort((a, b) => a[0] - b[0]);

  type RawInterval = { lo: number; loExcl: boolean; hi: number | null; hiExcl: boolean };
  const rawList: RawInterval[] = [];
  let lo = 0;
  let loExcl = false;
  for (const [v, { before, after }] of sorted) {
    if (v <= lo && (loExcl || !before)) continue;
    if (before && after) {
      if (v > lo) rawList.push({ lo, loExcl, hi: v, hiExcl: true });
      rawList.push({ lo: v, loExcl: false, hi: v, hiExcl: false });
      lo = v;
      loExcl = true;
    } else if (before) {
      if (v > lo) rawList.push({ lo, loExcl, hi: v, hiExcl: true });
      lo = v;
      loExcl = false;
    } else if (after) {
      rawList.push({ lo, loExcl, hi: v, hiExcl: false });
      lo = v;
      loExcl = true;
    }
  }
  rawList.push({ lo, loExcl, hi: null, hiExcl: false });

  const allSamples = [base, ...widths];
  const list: WidthRange[] = [];
  for (const iv of rawList) {
    const rawIntMin = iv.lo === 0 && !iv.loExcl ? 0 : iv.loExcl ? Math.floor(iv.lo + 1e-9) + 1 : Math.ceil(iv.lo - 1e-9);
    const intMin = Object.is(rawIntMin, -0) ? 0 : rawIntMin;
    const rawIntMax = iv.hi === null ? null : iv.hiExcl ? Math.ceil(iv.hi - 1e-9) - 1 : Math.floor(iv.hi + 1e-9);
    const intMax = rawIntMax !== null && Object.is(rawIntMax, -0) ? 0 : rawIntMax;
    const hasInt = intMax === null || intMin <= intMax;
    const sampleInside = allSamples.some((w) => {
      const loOk = iv.loExcl ? w > iv.lo + 1e-9 : w >= iv.lo - 1e-9;
      const hiOk = iv.hi === null ? true : iv.hiExcl ? w < iv.hi - 1e-9 : w <= iv.hi + 1e-9;
      return loOk && hiOk;
    });
    // Skip purely open sub-pixel gaps (e.g. `(1023.98, 1024)` between Bootstrap's `max-width: 1023.98px` and `min-width: 1024px`)
    // that contain no integer width and no requested sample width, while keeping closed fractional windows like `[768.5, 768.5]`.
    if (!hasInt && iv.loExcl && iv.hiExcl && !sampleInside) continue;

    const r: WidthRange = { min: intMin, max: intMax, at: 0, base: false };
    const exactMinNeeded = iv.lo > 0 && (!isIntBound(iv.lo) || (iv.loExcl && !hasInt));
    const exactMaxNeeded = iv.hi !== null && (!isIntBound(iv.hi) || (iv.hiExcl && !hasInt));
    if (exactMinNeeded) {
      r.minExact = iv.lo;
      if (iv.loExcl) r.minExclusive = true;
    }
    if (exactMaxNeeded) {
      r.maxExact = iv.hi;
      if (iv.hiExcl) r.maxExclusive = true;
    }
    r.base = inWidthRange(base, r);
    const hit = widths.find((w) => inWidthRange(w, r));
    if (r.base) {
      r.at = base;
    } else if (hit !== undefined) {
      r.at = hit;
    } else if (iv.lo === 0 && iv.hi !== null) {
      r.at = hasInt ? intMax! : cleanBound(iv.hi / 2);
    } else if (!iv.loExcl) {
      r.at = iv.lo;
    } else if (iv.hi !== null) {
      r.at = hasInt ? intMin : cleanBound((iv.lo + iv.hi) / 2);
    } else {
      r.at = intMin;
    }
    list.push(r);
  }
  return list;
}
