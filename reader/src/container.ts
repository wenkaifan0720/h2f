// CSS Containment Module Level 3: @container size queries (parse, evaluate, and
// top-down box-model container inline/block size estimation).
import type { Messages } from "./messages.ts";
import type { Style } from "./computed.ts";
import { type Element, attr, elementChildren, isElement, isText } from "./parse.ts";

export type ContainerExpr =
  | { k: "not"; a: ContainerExpr }
  | { k: "and"; xs: ContainerExpr[] }
  | { k: "or"; xs: ContainerExpr[] }
  | { k: "feature"; raw: string };

export type ContainerQuery = {
  name: string | null;
  expr: ContainerExpr | null;
  raw: string;
  unsupported?: string;
};

export type QueryContainer = {
  names: string[];
  type: "inline-size" | "size";
  inlineSize: number | null;
  blockSize: number | null;
  fontSize: number;
};

const CONTAINER_KEYWORDS = new Set(["and", "or", "not", "none", "style", "scroll-state"]);

/** Parse `@container [name] <condition>` into a structured size-query AST. */
export function parseContainerQuery(params: string, msgs?: Messages, at = ""): ContainerQuery {
  const raw = params.trim();
  let rest = raw;
  let name: string | null = null;
  // Optional <container-name> before the condition.
  const nm = /^([A-Za-z_-][\w-]*)\s+/.exec(rest);
  if (nm && !CONTAINER_KEYWORDS.has(nm[1]!.toLowerCase())) {
    name = nm[1]!;
    rest = rest.slice(nm[0].length).trim();
  }
  if (!rest) {
    msgs?.add(at, "@container condition missing: " + raw);
    return { name, expr: null, raw, unsupported: "empty condition" };
  }
  if (/\b(?:style|scroll-state)\s*\(/i.test(rest)) {
    msgs?.add(at, "@container non-size query not read: " + raw);
    return { name, expr: null, raw, unsupported: "non-size query" };
  }
  const expr = parseCond(rest, msgs, at);
  return { name, expr, raw };
}

function parseCond(s0: string, msgs?: Messages, at = ""): ContainerExpr | null {
  const s = s0.trim();
  if (/^not\s+/i.test(s)) {
    const inner = parseCond(s.slice(4), msgs, at);
    return inner ? { k: "not", a: inner } : null;
  }
  const parts: string[] = [];
  const ops: string[] = [];
  let d = 0;
  let start = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") {
      if (d === 0) start = i;
      d++;
    } else if (c === ")") {
      d--;
      if (d === 0) parts.push(s.slice(start + 1, i));
    } else if (d === 0) {
      const o = /^\s*(and|or)\s+/i.exec(s.slice(i));
      if (o) {
        ops.push(o[1]!.toLowerCase());
        i += o[0].length - 1;
      }
    }
  }
  if (!parts.length) {
    msgs?.add(at, "@container condition not read: " + s);
    return null;
  }
  const parsed: ContainerExpr[] = [];
  for (const p of parts) {
    const t = p.trim();
    const nested = /^\s*\(|^\s*not\s|\s(?:and|or)\s/i.test(t) && !/^[a-z-]+\s*:/i.test(t);
    if (nested) {
      const sub = parseCond(t, msgs, at);
      if (!sub) return null;
      parsed.push(sub);
    } else {
      parsed.push({ k: "feature", raw: t });
    }
  }
  if (parsed.length === 1) return parsed[0]!;
  return ops.includes("or") ? { k: "or", xs: parsed } : { k: "and", xs: parsed };
}

/** CSS Containment 3 §4 & CSS Values 4 §6.1.2: select axis-eligible ancestor query containers.
 *  Inline-axis units (`cqw`/`cqi`) use the nearest `inline-size` or `size` container;
 *  block-axis units (`cqh`/`cqb`) require a `size` container with a definite block size,
 *  falling back to viewport dimensions when no eligible container exists. */
export function resolveContainerUnits(
  stack: readonly QueryContainer[],
  vw: number,
  vh: number,
): { w: number; h: number } {
  let w = vw;
  let h = vh;
  let foundW = false;
  let foundH = false;
  for (let i = stack.length - 1; i >= 0; i--) {
    const c = stack[i]!;
    if (!foundW && c.inlineSize !== null) {
      w = c.inlineSize;
      foundW = true;
    }
    if (!foundH && c.type === "size" && c.blockSize !== null) {
      h = c.blockSize;
      foundH = true;
    }
    if (foundW && foundH) break;
  }
  return { w, h };
}

type CqCalcVal = { v: number; dim: 0 | 1 };

function parseQueryLeaf(
  tok: string,
  pctBase: number | null,
  fontSize: number,
  rootFontSize: number,
  vw: number,
  vh: number,
  cq?: { w: number; h: number },
): CqCalcVal | null {
  const numM = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.exec(tok);
  if (numM) {
    const n = parseFloat(tok);
    return Number.isFinite(n) ? { v: n, dim: 0 } : null;
  }
  if (tok.endsWith("%")) {
    if (pctBase === null) return null;
    const n = parseFloat(tok.slice(0, -1));
    return Number.isFinite(n) ? { v: (n * pctBase) / 100, dim: 1 } : null;
  }
  const m = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px|em|rem|ch|pt|pc|in|cm|mm|q|(?:s|l|d)?(?:vw|vh|vi|vb|vmin|vmax)|cqw|cqh|cqi|cqb|cqmin|cqmax)$/i.exec(tok);
  if (!m) return null;
  const n = parseFloat(m[1]!);
  if (!Number.isFinite(n)) return null;
  const u = m[2]!.toLowerCase();
  switch (u) {
    case "px": return { v: n, dim: 1 };
    case "em": return { v: n * fontSize, dim: 1 };
    case "rem": return { v: n * rootFontSize, dim: 1 };
    case "ch": return { v: n * fontSize * 0.5, dim: 1 };
    case "pt": return { v: (n * 96) / 72, dim: 1 };
    case "pc": return { v: (n * 96) / 6, dim: 1 };
    case "in": return { v: n * 96, dim: 1 };
    case "cm": return { v: (n * 96) / 2.54, dim: 1 };
    case "mm": return { v: (n * 96) / 25.4, dim: 1 };
    case "q": return { v: (n * 96) / 101.6, dim: 1 };
    case "cqw": case "cqi": return { v: (n * (cq?.w ?? vw)) / 100, dim: 1 };
    case "cqh": case "cqb": return { v: (n * (cq?.h ?? vh)) / 100, dim: 1 };
    case "cqmin": return { v: (n * Math.min(cq?.w ?? vw, cq?.h ?? vh)) / 100, dim: 1 };
    case "cqmax": return { v: (n * Math.max(cq?.w ?? vw, cq?.h ?? vh)) / 100, dim: 1 };
    default: {
      const base = u.replace(/^[sld]/, "");
      if (base === "vw" || base === "vi") return { v: (n * vw) / 100, dim: 1 };
      if (base === "vh" || base === "vb") return { v: (n * vh) / 100, dim: 1 };
      if (base === "vmin") return { v: (n * Math.min(vw, vh)) / 100, dim: 1 };
      if (base === "vmax") return { v: (n * Math.max(vw, vh)) / 100, dim: 1 };
      return null;
    }
  }
}

function evalContainerExpr(
  raw: string,
  pctBase: number | null,
  fontSize: number,
  rootFontSize: number,
  vw: number,
  vh: number,
  cq?: { w: number; h: number },
): CqCalcVal | null {
  const s = raw.replace(/\/\*[\s\S]*?\*\//g, " ").trim();
  if (!s) return null;
  let pos = 0;
  const skipWs = () => { while (pos < s.length && /\s/.test(s[pos]!)) pos++; };
  const addSub = (a: CqCalcVal, b: CqCalcVal, op: "+" | "-"): CqCalcVal | null => {
    if (a.dim === b.dim) return { v: op === "+" ? a.v + b.v : a.v - b.v, dim: a.dim };
    if (a.dim === 0 && Math.abs(a.v) <= 1e-12) return { v: op === "+" ? b.v : -b.v, dim: b.dim };
    if (b.dim === 0 && Math.abs(b.v) <= 1e-12) return { v: a.v, dim: a.dim };
    return null;
  };
  const parseExpr = (): CqCalcVal | null => {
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
  const parseTerm = (): CqCalcVal | null => {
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
  const parseMathFn = (fn: "calc" | "min" | "max" | "clamp" | "abs"): CqCalcVal | null => {
    const args: (CqCalcVal | { none: true })[] = [];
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
      const present = args.filter((a): a is CqCalcVal => !("none" in a));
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
    const vals = args as CqCalcVal[];
    const commonDim: 0 | 1 = vals.some((a) => a.dim === 1) ? 1 : 0;
    for (const a of vals) {
      if (a.dim !== commonDim && !(a.dim === 0 && Math.abs(a.v) <= 1e-12)) return null;
    }
    if (fn === "min") return { v: Math.min(...vals.map((a) => a.v)), dim: commonDim };
    return { v: Math.max(...vals.map((a) => a.v)), dim: commonDim };
  };
  const parseUnary = (): CqCalcVal | null => {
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
    return parseQueryLeaf(tok, pctBase, fontSize, rootFontSize, vw, vh, cq);
  };
  const res = parseExpr();
  skipWs();
  if (!res || pos !== s.length || !Number.isFinite(res.v)) return null;
  return res;
}

function resolveQueryPx(v: string, fontSize: number, rootFontSize: number, vw: number, vh: number, cq?: { w: number; h: number }): number | null {
  const res = evalContainerExpr(v, null, fontSize, rootFontSize, vw, vh, cq);
  if (!res) return null;
  if (res.dim === 1) return res.v;
  return Math.abs(res.v) <= 1e-12 ? 0 : null;
}

function parseRatio(v: string, fontSize = 16, rootFontSize = 16, vw = 390, vh = 844): number | null {
  const s = v.replace(/\/\*[\s\S]*?\*\//g, " ").trim();
  const m = /^([\d.]+)\s*(?:\/\s*([\d.]+))?$/.exec(s);
  if (m) {
    const a = parseFloat(m[1]!);
    const b = m[2] ? parseFloat(m[2]) : 1;
    return Number.isFinite(a) && Number.isFinite(b) && b > 0 ? a / b : null;
  }
  const ev = evalContainerExpr(s, null, fontSize, rootFontSize, vw, vh);
  return ev && ev.dim === 0 && ev.v > 0 ? ev.v : null;
}

function cmp(a: number, op: string, b: number): boolean {
  return op === "<" ? a < b : op === "<=" ? a <= b : op === ">" ? a > b : op === ">=" ? a >= b : Math.abs(a - b) < 1e-6;
}

type CqRangeOp = "<=" | ">=" | "<" | ">" | "=";
function parseContainerRangeFeature(f: string): {
  left?: string;
  op1?: CqRangeOp;
  name: "width" | "inline-size" | "height" | "block-size" | "aspect-ratio";
  op2?: CqRangeOp;
  right?: string;
} | null {
  const ops: { pos: number; len: number; op: CqRangeOp }[] = [];
  let depth = 0;
  for (let i = 0; i < f.length; i++) {
    const c = f[i]!;
    if (c === "(") depth++;
    else if (c === ")") depth = Math.max(0, depth - 1);
    else if (depth === 0) {
      if ((c === "<" || c === ">") && f[i + 1] === "=") {
        ops.push({ pos: i, len: 2, op: (c + "=") as CqRangeOp });
        i++;
      } else if (c === "<" || c === ">" || c === "=") {
        ops.push({ pos: i, len: 1, op: c as CqRangeOp });
      }
    }
  }
  const isName = (s: string): s is "width" | "inline-size" | "height" | "block-size" | "aspect-ratio" =>
    s === "width" || s === "inline-size" || s === "height" || s === "block-size" || s === "aspect-ratio";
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

function evalFeature(raw: string, c: QueryContainer, rootFontSize: number, vw: number, vh: number): boolean | null {
  const f = raw.replace(/\/\*[\s\S]*?\*\//g, " ").toLowerCase().trim();
  const dimVal = (name: string): number | null => {
    if (name === "width" || name === "inline-size") return c.inlineSize;
    if (name === "height" || name === "block-size") return c.type === "size" ? c.blockSize : null;
    if (name === "aspect-ratio") return c.type === "size" && c.inlineSize !== null && c.blockSize && c.blockSize > 0 ? c.inlineSize / c.blockSize : null;
    return null;
  };
  // Range syntax: `width >= 600px`, `width < calc(20rem + 140px)`, `400px <= inline-size <= 800px`
  const r = parseContainerRangeFeature(f);
  if (r) {
    const val = dimVal(r.name);
    if (val === null) return null;
    const toNum = (tok: string) =>
      r.name === "aspect-ratio"
        ? parseRatio(tok, c.fontSize, rootFontSize, vw, vh)
        : resolveQueryPx(tok, c.fontSize, rootFontSize, vw, vh);
    let ok = true;
    if (r.left !== undefined) {
      const a = toNum(r.left);
      if (a === null) return null;
      ok = ok && cmp(a, r.op1!, val);
    }
    if (r.right !== undefined) {
      const b = toNum(r.right);
      if (b === null) return null;
      ok = ok && cmp(val, r.op2!, b);
    }
    return ok;
  }
  const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
  if (!m) return null;
  const prop = m[1]!;
  const v = (m[2] ?? "").trim();
  const dim = /^(min-|max-)?(width|inline-size|height|block-size)$/.exec(prop);
  if (dim) {
    const val = dimVal(dim[2]!);
    if (val === null) return null;
    if (!v) return val > 0;
    const n = resolveQueryPx(v, c.fontSize, rootFontSize, vw, vh);
    if (n === null) return null;
    return dim[1] === "min-" ? val >= n - 1e-6 : dim[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  const ar = /^(min-|max-)?aspect-ratio$/.exec(prop);
  if (ar) {
    const val = dimVal("aspect-ratio");
    if (val === null) return null;
    if (!v) return val > 0;
    const n = parseRatio(v, c.fontSize, rootFontSize, vw, vh);
    if (n === null) return null;
    return ar[1] === "min-" ? val >= n - 1e-6 : ar[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  if (prop === "orientation") {
    if (c.type !== "size" || c.inlineSize === null || c.blockSize === null) return null;
    return v === (c.blockSize >= c.inlineSize ? "portrait" : "landscape");
  }
  return null;
}

/** CSS Containment 3 / Media Queries 4 three-valued Kleene evaluation (`null` = unknown). */
function evalExpr(e: ContainerExpr, c: QueryContainer, rootFontSize: number, vw: number, vh: number): boolean | null {
  switch (e.k) {
    case "not": {
      const v = evalExpr(e.a, c, rootFontSize, vw, vh);
      return v === null ? null : !v;
    }
    case "and": {
      let hasUnknown = false;
      for (const x of e.xs) {
        const v = evalExpr(x, c, rootFontSize, vw, vh);
        if (v === false) return false;
        if (v === null) hasUnknown = true;
      }
      return hasUnknown ? null : true;
    }
    case "or": {
      let hasUnknown = false;
      for (const x of e.xs) {
        const v = evalExpr(x, c, rootFontSize, vw, vh);
        if (v === true) return true;
        if (v === null) hasUnknown = true;
      }
      return hasUnknown ? null : false;
    }
    case "feature": return evalFeature(e.raw, c, rootFontSize, vw, vh);
  }
}

/** Evaluate all enclosing `@container` queries on a rule against the element's ancestor containers. */
export function containerQueriesMatch(
  queries: ContainerQuery[],
  stack: QueryContainer[],
  rootFontSize: number,
  vw: number,
  vh: number,
): boolean {
  for (const q of queries) {
    if (!q.expr) return false;
    // CSS Containment 3 §4: find the nearest ancestor query container whose name matches (or any if unnamed).
    let found: QueryContainer | null = null;
    for (let i = stack.length - 1; i >= 0; i--) {
      const c = stack[i]!;
      if (q.name === null || c.names.includes(q.name)) {
        found = c;
        break;
      }
    }
    if (!found) return false;
    if (evalExpr(q.expr, found, rootFontSize, vw, vh) !== true) return false;
  }
  return true;
}

/** Signed threshold residuals `actual - threshold` for every `@container` comparison applicable to container `c` at `(vw, vh)`.
 *  Sign changes between two viewport samples pinpoint narrow container windows (e.g. `50vw` container with `201px <= width <= 202px`)
 *  via linear back-projection even when the left and right endpoint query signatures are identical. */
export function containerQueryResiduals(
  queries: readonly ContainerQuery[],
  c: QueryContainer,
  rootFontSize: number,
  vw: number,
  vh: number,
): { key: string; residual: number }[] {
  const out: { key: string; residual: number }[] = [];
  const seen = new Set<string>();
  const push = (key: string, residual: number) => {
    if (!Number.isFinite(residual) || seen.has(key)) return;
    seen.add(key);
    out.push({ key, residual });
  };
  const visitExpr = (e: ContainerExpr, prefix: string) => {
    if (e.k === "not") { visitExpr(e.a, prefix + "!"); return; }
    if (e.k === "and" || e.k === "or") {
      e.xs.forEach((x, idx) => visitExpr(x, `${prefix}.${idx}`));
      return;
    }
    const f = e.raw.replace(/\/\*[\s\S]*?\*\//g, " ").toLowerCase().trim();
    const dimVal = (name: string): number | null => {
      if (name === "width" || name === "inline-size") return c.inlineSize;
      if (name === "height" || name === "block-size") return c.type === "size" ? c.blockSize : null;
      if (name === "aspect-ratio") return c.type === "size" && c.inlineSize !== null && c.blockSize && c.blockSize > 0 ? c.inlineSize / c.blockSize : null;
      return null;
    };
    const r = parseContainerRangeFeature(f);
    if (r) {
      const val = dimVal(r.name);
      if (val === null) return;
      const toNum = (tok: string) =>
        r.name === "aspect-ratio"
          ? parseRatio(tok, c.fontSize, rootFontSize, vw, vh)
          : resolveQueryPx(tok, c.fontSize, rootFontSize, vw, vh);
      if (r.left !== undefined) {
        const a = toNum(r.left);
        if (a !== null) push(`${prefix}:L:${r.name}:${r.left}`, val - a);
      }
      if (r.right !== undefined) {
        const b = toNum(r.right);
        if (b !== null) push(`${prefix}:R:${r.name}:${r.right}`, val - b);
      }
      return;
    }
    const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
    if (!m) return;
    const prop = m[1]!;
    const v = (m[2] ?? "").trim();
    const dim = /^(min-|max-)?(width|inline-size|height|block-size)$/.exec(prop);
    if (dim && v) {
      const val = dimVal(dim[2]!);
      const t = resolveQueryPx(v, c.fontSize, rootFontSize, vw, vh);
      if (val !== null && t !== null) push(`${prefix}:${prop}:${v}`, val - t);
      return;
    }
    const ar = /^(min-|max-)?aspect-ratio$/.exec(prop);
    if (ar && v) {
      const val = dimVal("aspect-ratio");
      const t = parseRatio(v, c.fontSize, rootFontSize, vw, vh);
      if (val !== null && t !== null) push(`${prefix}:${prop}:${v}`, val - t);
      return;
    }
    if (prop === "orientation" && c.type === "size" && c.inlineSize !== null && c.blockSize !== null) {
      push(`${prefix}:orientation`, c.inlineSize - c.blockSize);
    }
  };
  queries.forEach((q, qi) => {
    if (!q.expr) return;
    if (q.name !== null && !c.names.includes(q.name)) return;
    visitExpr(q.expr, `${qi}:${q.name ?? ""}`);
  });
  return out;
}

// ---------------------------------------------------------------------------
// Top-down CSS box-model container size estimation (pure static, no browser)
// ---------------------------------------------------------------------------

/** Resolve a CSS length/percentage/calc/min/max/clamp/abs against a reference size `pctBase`. */
function evalLength(raw: string | undefined, pctBase: number, fontSize: number, rootFontSize: number, vw: number, vh: number, cq?: { w: number; h: number }): number | null {
  if (!raw) return null;
  const s = raw.trim().toLowerCase();
  if (!s || s === "auto" || s === "none" || s === "min-content" || s === "max-content" || s === "fit-content") return null;
  if (s === "0") return 0;
  const res = evalContainerExpr(s, pctBase, fontSize, rootFontSize, vw, vh, cq);
  if (!res) return null;
  if (res.dim === 1) return res.v;
  return Math.abs(res.v) <= 1e-12 ? 0 : null;
}

function splitTopComma(s: string): string[] {
  const out: string[] = [];
  let d = 0;
  let at = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") d++;
    else if (c === ")") d--;
    else if (c === "," && d === 0) {
      out.push(s.slice(at, i).trim());
      at = i + 1;
    }
  }
  out.push(s.slice(at).trim());
  return out;
}

type GridTrack = { min: number; max: number; fr: number; intrinsic: "none" | "auto" | "min-content" | "max-content"; autoFit: boolean };

function splitTracks(s: string): string[] {
  const out: string[] = [];
  let d = 0;
  let cur = "";
  let inBracket = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!;
    if (c === "[") { inBracket = true; continue; }
    if (c === "]") { inBracket = false; continue; }
    if (inBracket) continue;
    if (c === "(") d++;
    else if (c === ")") d--;
    if (/\s/.test(c) && d === 0) {
      if (cur) { out.push(cur); cur = ""; }
    } else {
      cur += c;
    }
  }
  if (cur) out.push(cur);
  return out;
}

function parseTrackToken(tok: string, avail: number, fs: number, rfs: number, vw: number, vh: number, cq?: { w: number; h: number }): GridTrack | null {
  const t = tok.trim().toLowerCase();
  if (!t || t === "none") return null;
  if (t.endsWith("fr")) {
    const fr = parseFloat(t.slice(0, -2));
    return Number.isFinite(fr) ? { min: 0, max: Infinity, fr, intrinsic: "none", autoFit: false } : null;
  }
  if (t === "auto" || t === "min-content" || t === "max-content") {
    return { min: 0, max: Infinity, fr: 0, intrinsic: t, autoFit: false };
  }
  const mm = /^minmax\((.*)\)$/.exec(t);
  if (mm) {
    const parts = splitTopComma(mm[1]!);
    if (parts.length !== 2) return null;
    const lo = evalLength(parts[0], avail, fs, rfs, vw, vh, cq) ?? 0;
    const hiStr = parts[1]!.trim();
    if (hiStr.endsWith("fr")) {
      const fr = parseFloat(hiStr.slice(0, -2));
      return { min: lo, max: Infinity, fr: Number.isFinite(fr) ? fr : 1, intrinsic: "none", autoFit: false };
    }
    if (hiStr === "auto" || hiStr === "min-content" || hiStr === "max-content") {
      return { min: lo, max: Infinity, fr: 0, intrinsic: hiStr, autoFit: false };
    }
    const hi = evalLength(hiStr, avail, fs, rfs, vw, vh, cq);
    if (hi === null) return null;
    return { min: lo, max: Math.max(lo, hi), fr: 0, intrinsic: "none", autoFit: false };
  }
  const len = evalLength(t, avail, fs, rfs, vw, vh, cq);
  return len !== null ? { min: len, max: len, fr: 0, intrinsic: "none", autoFit: false } : null;
}

function expandGridTemplateTracks(
  template: string,
  gap: number,
  avail: number,
  fs: number,
  rfs: number,
  vw: number,
  vh: number,
  cq?: { w: number; h: number },
): GridTrack[] | null {
  const raw = template.trim();
  if (!raw || raw === "none") return null;
  const tokens = splitTracks(raw);
  const tracks: GridTrack[] = [];
  for (const tok of tokens) {
    const rep = /^repeat\((.*)\)$/i.exec(tok);
    if (rep) {
      const parts = splitTopComma(rep[1]!);
      if (parts.length !== 2) return null;
      const cntStr = parts[0]!.trim().toLowerCase();
      const innerToks = splitTracks(parts[1]!);
      const parsedInner = innerToks.map((x) => parseTrackToken(x, avail, fs, rfs, vw, vh, cq));
      if (parsedInner.some((x) => x === null)) return null;
      const inner = parsedInner as GridTrack[];
      if (cntStr === "auto-fit" || cntStr === "auto-fill") {
        const isAutoFit = cntStr === "auto-fit";
        const repMin = inner.reduce((a, b) => a + Math.max(b.min, b.fr === 0 && b.intrinsic === "none" && Number.isFinite(b.max) ? b.max : 0), 0) + Math.max(0, inner.length - 1) * gap;
        const unit = Math.max(1, repMin);
        const count = Math.min(200, Math.max(1, Math.floor((avail + gap) / (unit + gap))));
        for (let k = 0; k < count && tracks.length < 200; k++) tracks.push(...inner.map((x) => ({ ...x, autoFit: isAutoFit })));
      } else {
        const count = parseInt(cntStr, 10);
        if (!Number.isFinite(count) || count <= 0 || count > 200) return null;
        for (let k = 0; k < count && tracks.length < 200; k++) tracks.push(...inner.map((x) => ({ ...x })));
      }
    } else {
      if (tracks.length >= 200) break;
      const tr = parseTrackToken(tok, avail, fs, rfs, vw, vh, cq);
      if (!tr) return null;
      tracks.push(tr);
    }
  }
  return tracks.length ? tracks : null;
}

/** CSS Grid §11 track-sizing solver supporting intrinsic tracks, `auto-fit` collapse,
 *  `minmax(min, max)` maximization, iterative `fr` min-freezing, and `<1fr` flex sums. */
function sizeGridTracks(
  tracks: GridTrack[],
  gap: number,
  avail: number,
  occupied?: boolean[],
  intrinsicSizes?: { min: number; max: number }[],
): number[] {
  const n = tracks.length;
  const active = tracks.map((tr, i) => !(tr.autoFit && occupied && !occupied[i]));
  const activeIdx: number[] = [];
  for (let i = 0; i < n; i++) if (active[i]) activeIdx.push(i);
  if (!activeIdx.length) return new Array(n).fill(0);
  const totalGap = Math.max(0, activeIdx.length - 1) * gap;

  const base = new Array<number>(n).fill(0);
  const limit = new Array<number>(n).fill(0);
  for (const i of activeIdx) {
    const tr = tracks[i]!;
    if (tr.fr > 0) {
      base[i] = tr.min;
      limit[i] = tr.max;
    } else if (tr.intrinsic !== "none") {
      const intr = intrinsicSizes?.[i];
      const val = intr ? (tr.intrinsic === "min-content" ? intr.min : intr.max) : 0;
      base[i] = Math.max(tr.min, val);
      limit[i] = tr.intrinsic === "auto" ? Infinity : base[i]!;
    } else {
      base[i] = tr.min;
      limit[i] = tr.max;
    }
  }

  // Step 1 (CSS Grid §11.6): Maximize non-flexible tracks with finite growth limits (e.g. `minmax(90px, 240px)`).
  const growable = activeIdx.filter((i) => tracks[i]!.fr === 0 && Number.isFinite(limit[i]!) && limit[i]! > base[i]! + 1e-6);
  if (growable.length > 0) {
    const fixedDone = new Set<number>();
    for (let iter = 0; iter <= growable.length; iter++) {
      const rem = growable.filter((i) => !fixedDone.has(i));
      if (!rem.length) break;
      const used = activeIdx.reduce((acc, i) => acc + base[i]!, 0);
      const free = Math.max(0, avail - totalGap - used);
      if (free <= 1e-6) break;
      const share = free / rem.length;
      let frozeAny = false;
      for (const i of rem) {
        if (base[i]! + share >= limit[i]! - 1e-6) {
          base[i] = limit[i]!;
          fixedDone.add(i);
          frozeAny = true;
        }
      }
      if (!frozeAny) {
        for (const i of rem) base[i] = base[i]! + share;
        break;
      }
    }
  }

  // Step 2 (CSS Grid §11.7.1): Expand flexible (`fr`) tracks with iterative min-freezing and `max(1, frSum)` divisor.
  const frTracks = activeIdx.filter((i) => tracks[i]!.fr > 0);
  if (frTracks.length > 0) {
    const fixedNonFr = activeIdx.reduce((acc, i) => acc + (tracks[i]!.fr > 0 ? 0 : base[i]!), 0);
    const frozen = new Set<number>();
    for (let iter = 0; iter <= frTracks.length + 1; iter++) {
      const unfrozen = frTracks.filter((i) => !frozen.has(i));
      if (!unfrozen.length) break;
      const frozenSum = [...frozen].reduce((acc, i) => acc + base[i]!, 0);
      const freeSpace = Math.max(0, avail - totalGap - fixedNonFr - frozenSum);
      const frSum = unfrozen.reduce((acc, i) => acc + tracks[i]!.fr, 0);
      const unit = freeSpace / Math.max(1, frSum);
      let frozeAny = false;
      for (const i of unfrozen) {
        const share = unit * tracks[i]!.fr;
        if (share < base[i]! - 1e-6) {
          frozen.add(i);
          frozeAny = true;
        }
      }
      if (!frozeAny) {
        for (const i of unfrozen) {
          base[i] = Math.min(limit[i]!, Math.max(base[i]!, unit * tracks[i]!.fr));
        }
        break;
      }
    }
  } else {
    // Step 3 (CSS Grid §11.8): Stretch `auto` tracks evenly when no `fr` tracks exist.
    const autoTracks = activeIdx.filter((i) => tracks[i]!.intrinsic === "auto");
    if (autoTracks.length > 0) {
      const used = activeIdx.reduce((acc, i) => acc + base[i]!, 0);
      const free = Math.max(0, avail - totalGap - used);
      if (free > 1e-6) {
        const add = free / autoTracks.length;
        for (const i of autoTracks) base[i] = base[i]! + add;
      }
    }
  }

  return base;
}

/** Resolve grid column track widths in px for a grid container of content width `avail`. */
export function resolveGridColumns(
  template: string,
  gap: number,
  avail: number,
  fs: number,
  rfs: number,
  vw: number,
  vh: number,
  cq?: { w: number; h: number },
): number[] | null {
  const tracks = expandGridTemplateTracks(template, gap, avail, fs, rfs, vw, vh, cq);
  if (!tracks) return null;
  return sizeGridTracks(tracks, gap, avail);
}

function parseGridLineInt(raw: string): number | null {
  if (!/^-?\d+$/.test(raw)) return null;
  const n = parseInt(raw, 10);
  // CSS Grid §8.3: line 0 is invalid and treated as auto; bound extremes so arithmetic stays finite.
  if (!Number.isSafeInteger(n) || n === 0) return null;
  return n;
}

function parseGridSpan(startRaw: string, endRaw: string, numCols: number, cursor: number): { col: number; span: number; explicit: boolean } {
  const s = startRaw.trim().toLowerCase();
  const e = endRaw.trim().toLowerCase();
  const sInt = parseGridLineInt(s);
  const eInt = parseGridLineInt(e);
  const sSpan = /^span\s+(\d+)$/.exec(s);
  const eSpan = /^span\s+(\d+)$/.exec(e);
  const resolveLine = (n: number) => (n > 0 ? n - 1 : numCols + n + 1);
  if (sInt !== null && eInt !== null) {
    const a = resolveLine(sInt);
    const b = resolveLine(eInt);
    if (a === b) return { col: a, span: 1, explicit: true };
    const lo = Math.min(a, b);
    const hi = Math.max(a, b);
    return { col: lo, span: Math.max(1, hi - lo), explicit: true };
  }
  if (sInt !== null && eSpan) {
    const sp = Math.max(1, parseInt(eSpan[1]!, 10));
    return { col: resolveLine(sInt), span: sp, explicit: true };
  }
  if (sSpan && eInt !== null) {
    const sp = Math.max(1, parseInt(sSpan[1]!, 10));
    const hi = resolveLine(eInt);
    return { col: hi - sp, span: sp, explicit: true };
  }
  if (sInt !== null) {
    return { col: resolveLine(sInt), span: 1, explicit: true };
  }
  if (eInt !== null) {
    return { col: resolveLine(eInt) - 1, span: 1, explicit: true };
  }
  if (sSpan || eSpan) {
    const sp = Math.max(1, parseInt((sSpan ?? eSpan)![1]!, 10));
    const col = numCols > 0 && cursor + sp <= numCols ? cursor : 0;
    return { col, span: sp, explicit: false };
  }
  return { col: numCols > 0 ? cursor % numCols : 0, span: 1, explicit: false };
}

/** Parse `grid-auto-columns` into definite fixed track widths (px), or `null` if any track is intrinsic/flexible/unbounded. */
function parseFixedAutoTrackWidths(
  raw: string,
  avail: number,
  fs: number,
  rfs: number,
  vw: number,
  vh: number,
  cq?: { w: number; h: number },
): number[] | null {
  const trimmed = raw.trim();
  if (!trimmed || trimmed.toLowerCase() === "auto") return null;
  const tokens = splitTracks(trimmed);
  if (!tokens.length || tokens.length > 200) return null;
  const widths: number[] = [];
  for (const tok of tokens) {
    const tr = parseTrackToken(tok, avail, fs, rfs, vw, vh, cq);
    if (!tr || tr.fr > 0 || tr.intrinsic !== "none" || !Number.isFinite(tr.min) || Math.abs(tr.max - tr.min) > 1e-6) {
      return null;
    }
    widths.push(Math.max(0, tr.min));
  }
  return widths.length ? widths : null;
}

/** O(widths.length) sum of `count` consecutive cyclic entries starting at signed index `start`. */
function sumCyclicWidths(widths: readonly number[], start: number, count: number): number {
  if (count <= 0 || widths.length === 0) return 0;
  const m = widths.length;
  const full = Math.floor(count / m);
  const rem = count % m;
  let sum = 0;
  if (full > 0) {
    let cycle = 0;
    for (let k = 0; k < m; k++) cycle += widths[k]!;
    sum += full * cycle;
  }
  const base = ((start % m) + m) % m;
  for (let k = 0; k < rem; k++) sum += widths[(base + k) % m]!;
  return sum;
}

export type BoxEst = {
  contentW: number;
  /** True when the element's inline size depends on an unresolvable track (e.g. `auto` implicit grid column). */
  contentWUnknown?: boolean;
  contentH: number | null;
  containers: QueryContainer[];
  /** Containing block width/height for absolutely positioned descendants (nearest positioned ancestor's padding box). */
  cbW?: number;
  cbWUnknown?: boolean;
  cbH?: number | null;
  /** For grid containers: precomputed child -> allocated cell width (`null` = genuinely unknown implicit track). */
  gridChildW?: Map<Element, number | null>;
  /** For flex-row containers: precomputed child -> resolved border-box width map (CSS Flexbox §9.7). */
  flexChildW?: Map<Element, number>;
};

type FlexRowItem = {
  kid: Element;
  basisBorder: number;
  basisInner: number;
  marginH: number;
  grow: number;
  shrink: number;
  minBorder: number;
  maxBorder: number;
  hypBorder: number;
  definite: boolean;
};

/** CSS Flexbox §9.3 / §9.7 single- & multi-line row width solver returning border-box width per child. */
function solveFlexRowWidths(items: FlexRowItem[], parentW: number, gap: number, wraps: boolean): Map<Element, number> {
  const out = new Map<Element, number>();
  if (!items.length || !items.every((it) => it.definite || it.grow > 0)) return out;
  const lines: FlexRowItem[][] = [];
  if (wraps) {
    let cur: FlexRowItem[] = [];
    let curOuter = 0;
    for (const it of items) {
      const outer = it.hypBorder + it.marginH;
      if (cur.length > 0 && curOuter + gap + outer > parentW + 0.01) {
        lines.push(cur);
        cur = [it];
        curOuter = outer;
      } else {
        curOuter += (cur.length > 0 ? gap : 0) + outer;
        cur.push(it);
      }
    }
    if (cur.length) lines.push(cur);
  } else {
    lines.push(items);
  }

  for (const line of lines) {
    const totalGap = Math.max(0, line.length - 1) * gap;
    const hypTotal = totalGap + line.reduce((acc, it) => acc + it.hypBorder + it.marginH, 0);
    const growing = hypTotal < parentW;
    const frozen = line.map((it) => (growing ? it.grow <= 0 : it.shrink <= 0));
    const target = line.map((it, idx) => (frozen[idx] ? it.hypBorder : it.basisBorder));
    for (let idx = 0; idx < line.length; idx++) {
      if (frozen[idx]) continue;
      const it = line[idx]!;
      if ((growing && it.basisBorder > it.hypBorder) || (!growing && it.basisBorder < it.hypBorder)) {
        target[idx] = it.hypBorder;
        frozen[idx] = true;
      }
    }
    const initialFree = parentW - totalGap - line.reduce((acc, it, idx) => acc + (frozen[idx] ? target[idx]! : it.basisBorder) + it.marginH, 0);
    for (let iter = 0; iter <= line.length + 1; iter++) {
      if (frozen.every(Boolean)) break;
      let remFree = parentW - totalGap - line.reduce((acc, it, idx) => acc + (frozen[idx] ? target[idx]! : it.basisBorder) + it.marginH, 0);
      const sumFlex = line.reduce((acc, it, idx) => acc + (frozen[idx] ? 0 : growing ? it.grow : it.shrink), 0);
      if (sumFlex < 1) {
        const cap = initialFree * sumFlex;
        if (Math.abs(cap) < Math.abs(remFree)) remFree = cap;
      }
      if (remFree !== 0) {
        if (growing) {
          if (sumFlex > 0) {
            for (let idx = 0; idx < line.length; idx++) {
              if (!frozen[idx]) target[idx] = line[idx]!.basisBorder + (remFree * line[idx]!.grow) / sumFlex;
            }
          }
        } else {
          const scaledSum = line.reduce((acc, it, idx) => acc + (frozen[idx] ? 0 : it.shrink * Math.max(0, it.basisInner)), 0);
          if (scaledSum > 0) {
            for (let idx = 0; idx < line.length; idx++) {
              if (!frozen[idx]) {
                const w = line[idx]!.shrink * Math.max(0, line[idx]!.basisInner);
                target[idx] = line[idx]!.basisBorder + (remFree * w) / scaledSum;
              }
            }
          } else if (sumFlex > 0) {
            for (let idx = 0; idx < line.length; idx++) {
              if (!frozen[idx]) target[idx] = line[idx]!.basisBorder + (remFree * line[idx]!.shrink) / sumFlex;
            }
          }
        }
      } else {
        for (let idx = 0; idx < line.length; idx++) {
          if (!frozen[idx]) target[idx] = line[idx]!.basisBorder;
        }
      }
      let totalViolation = 0;
      const clamped: number[] = [];
      for (let idx = 0; idx < line.length; idx++) {
        if (frozen[idx]) { clamped.push(target[idx]!); continue; }
        const it = line[idx]!;
        const c = Math.max(it.minBorder, Math.min(it.maxBorder, Math.max(0, target[idx]!)));
        totalViolation += c - target[idx]!;
        clamped.push(c);
      }
      if (Math.abs(totalViolation) <= 1e-6) {
        for (let idx = 0; idx < line.length; idx++) {
          if (!frozen[idx]) { target[idx] = clamped[idx]!; frozen[idx] = true; }
        }
        break;
      }
      for (let idx = 0; idx < line.length; idx++) {
        if (frozen[idx]) continue;
        const diff = clamped[idx]! - target[idx]!;
        if ((totalViolation > 0 && diff > 1e-6) || (totalViolation < 0 && diff < -1e-6)) {
          target[idx] = clamped[idx]!;
          frozen[idx] = true;
        }
      }
    }
    for (let idx = 0; idx < line.length; idx++) {
      out.set(line[idx]!.kid, Math.max(0, target[idx]!));
    }
  }
  return out;
}

/** Estimate intrinsic border-box `(minContentW, maxContentW)` and pure content `(contentMinW)`
 *  for auto-sized grid tracks, auto flex bases, and CSS Flexbox §4.5 automatic minimum widths. */
function estimateIntrinsicWidth(
  el: Element,
  cs: Style,
  styleOf: (node: Element) => Style,
  rootFontSize: number,
  vw: number,
  vh: number,
  cq: { w: number; h: number },
  depth = 0,
): { min: number; max: number; contentMin: number; definite: boolean } {
  const disp = cs.get("display").trim().toLowerCase();
  if (disp === "none") return { min: 0, max: 0, contentMin: 0, definite: true };
  const fs = cs.fontSize() || 16;
  const borderBox = cs.get("box-sizing") === "border-box";
  const bl = /^(?:none|hidden)$/i.test(cs.get("border-left-style")) ? 0 : (resolveQueryPx(cs.get("border-left-width"), fs, rootFontSize, vw, vh, cq) ?? 0);
  const br = /^(?:none|hidden)$/i.test(cs.get("border-right-style")) ? 0 : (resolveQueryPx(cs.get("border-right-width"), fs, rootFontSize, vw, vh, cq) ?? 0);
  const pl = resolveQueryPx(cs.get("padding-left"), fs, rootFontSize, vw, vh, cq) ?? 0;
  const pr = resolveQueryPx(cs.get("padding-right"), fs, rootFontSize, vw, vh, cq) ?? 0;
  const pb = Math.max(0, bl) + Math.max(0, br) + Math.max(0, pl) + Math.max(0, pr);

  const ctype = cs.get("container-type").trim().toLowerCase();
  const inlineContained = ctype.includes("inline-size") || /\bsize\b/.test(ctype.replace(/inline-size/g, ""));

  let contentMin = 0;
  let contentMax = 0;
  let definite = true;

  if (!inlineContained && depth < 8) {
    const tag = el.name.toLowerCase();
    if (tag === "svg" || tag === "img") {
      const aw = attr(el, "width")?.trim();
      const awPx = aw && !aw.endsWith("%") ? (resolveQueryPx(/^-?[\d.]+$/.test(aw) ? aw + "px" : aw, fs, rootFontSize, vw, vh, cq) ?? 0) : 0;
      contentMin = awPx;
      contentMax = awPx;
    } else {
      const isRowFlex = (disp === "flex" || disp === "inline-flex") && !cs.get("flex-direction").startsWith("column");
      const wraps = isRowFlex && /^(?:wrap|wrap-reverse)$/i.test(cs.get("flex-wrap").trim());
      const colGap = isRowFlex ? (resolveQueryPx(cs.get("column-gap"), fs, rootFontSize, vw, vh, cq) ?? 0) : 0;
      let rowCount = 0;
      let rowMinSum = 0;
      let rowMaxSum = 0;
      let maxChildMin = 0;
      let maxChildMax = 0;
      for (const node of el.children) {
        if (isText(node)) {
          const txt = node.data.replace(/\s+/g, " ").trim();
          if (!txt) continue;
          const words = txt.split(" ");
          const longest = words.reduce((m, w) => Math.max(m, w.length), 0);
          const tMin = longest * fs * 0.55;
          const tMax = txt.length * fs * 0.55;
          if (isRowFlex) {
            rowCount++;
            rowMinSum += tMin;
            rowMaxSum += tMax;
          }
          maxChildMin = Math.max(maxChildMin, tMin);
          maxChildMax = Math.max(maxChildMax, tMax);
        } else if (isElement(node)) {
          const kcs = styleOf(node);
          const kd = kcs.get("display").trim().toLowerCase();
          const kp = kcs.get("position").trim().toLowerCase();
          if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
          const kfs = kcs.fontSize() || 16;
          const kMl = resolveQueryPx(kcs.get("margin-left"), kfs, rootFontSize, vw, vh, cq) ?? 0;
          const kMr = resolveQueryPx(kcs.get("margin-right"), kfs, rootFontSize, vw, vh, cq) ?? 0;
          const kMarg = kMl + kMr;
          const childEst = estimateIntrinsicWidth(node, kcs, styleOf, rootFontSize, vw, vh, cq, depth + 1);
          if (!childEst.definite) definite = false;
          const cMin = Math.max(0, childEst.min + kMarg);
          const cMax = Math.max(0, childEst.max + kMarg);
          if (isRowFlex) {
            rowCount++;
            rowMinSum += cMin;
            rowMaxSum += cMax;
          }
          maxChildMin = Math.max(maxChildMin, cMin);
          maxChildMax = Math.max(maxChildMax, cMax);
        }
      }
      if (isRowFlex) {
        const gaps = Math.max(0, rowCount - 1) * Math.max(0, colGap);
        contentMin = wraps ? maxChildMin : rowMinSum + gaps;
        contentMax = rowMaxSum + gaps;
      } else {
        contentMin = maxChildMin;
        contentMax = maxChildMax;
      }
    }
  }

  const rawW = cs.get("width").trim();
  const isPctW = rawW.includes("%");
  const wPx = isPctW ? null : resolveQueryPx(rawW, fs, rootFontSize, vw, vh, cq);
  if (isPctW) definite = false;
  const rawMinW = cs.get("min-width").trim();
  const minPx = rawMinW.includes("%") ? null : resolveQueryPx(rawMinW, fs, rootFontSize, vw, vh, cq);
  const rawMaxW = cs.get("max-width").trim();
  const maxPx = rawMaxW.includes("%") ? null : resolveQueryPx(rawMaxW, fs, rootFontSize, vw, vh, cq);

  let minBorder = wPx !== null ? (borderBox ? Math.max(wPx, pb) : wPx + pb) : contentMin + pb;
  let maxBorder = wPx !== null ? (borderBox ? Math.max(wPx, pb) : wPx + pb) : contentMax + pb;
  if (maxPx !== null) {
    const cap = borderBox ? Math.max(maxPx, pb) : maxPx + pb;
    minBorder = Math.min(minBorder, cap);
    maxBorder = Math.min(maxBorder, cap);
  }
  if (minPx !== null) {
    const floor = borderBox ? Math.max(minPx, pb) : minPx + pb;
    minBorder = Math.max(minBorder, floor);
    maxBorder = Math.max(maxBorder, floor);
  }
  return { min: minBorder, max: maxBorder, contentMin: contentMin + pb, definite };
}

/** Compute an element's estimated content width and active `@container` stack top-down. */
export function estimateBox(
  el: Element,
  cs: Style,
  parent: Element | null,
  parentBox: BoxEst | null,
  parentCs: Style | null,
  siblingStyle: (sib: Element) => Style,
  rootFontSize: number,
  vw: number,
  vh: number,
): BoxEst {
  const fs = cs.fontSize() || 16;
  const parentW = parentBox ? parentBox.contentW : vw;
  const parentH = parentBox?.contentH ?? vh;
  const cq = resolveContainerUnits(parentBox?.containers ?? [], vw, vh);

  // Determine the containing block inline width available to `el`.
  let availW = parentW;
  let availWUnknown = false;
  let flexAllocatedW: number | undefined;
  const pos = cs.get("position");
  const styleOf = (node: Element) => (node === el ? cs : siblingStyle(node));
  if (pos === "fixed") {
    availW = vw;
  } else if (pos === "absolute") {
    availW = parentBox?.cbW ?? vw;
    availWUnknown = parentBox?.cbWUnknown ?? false;
  } else if (parent && parentBox && parentCs) {
    availWUnknown = parentBox.contentWUnknown ?? false;
    const pDisp = parentCs.get("display");
    if (pDisp === "grid" || pDisp === "inline-grid") {
      if (!parentBox.gridChildW) {
        const map = new Map<Element, number | null>();
        parentBox.gridChildW = map;
        const pFs = parentCs.fontSize() || 16;
        const gap = evalLength(parentCs.get("column-gap"), parentW, pFs, rootFontSize, vw, vh, cq) ?? 0;
        const tracks = expandGridTemplateTracks(parentCs.get("grid-template-columns"), gap, parentW, pFs, rootFontSize, vw, vh, cq);
        const autoWidths = parseFixedAutoTrackWidths(parentCs.get("grid-auto-columns"), parentW, pFs, rootFontSize, vw, vh, cq);
        if (tracks && tracks.length) {
          const occupied = new Array<boolean>(tracks.length).fill(false);
          const intrSizes = tracks.map(() => ({ min: 0, max: 0 }));
          const placements: { kid: Element; col: number; span: number }[] = [];
          let cursor = 0;
          for (const kid of elementChildren(parent)) {
            const kcs = styleOf(kid);
            const kd = kcs.get("display");
            const kp = kcs.get("position");
            if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
            const placed = parseGridSpan(kcs.get("grid-column-start"), kcs.get("grid-column-end"), tracks.length, cursor);
            placements.push({ kid, col: placed.col, span: placed.span });
            const expLo = Math.max(0, placed.col);
            const expHi = Math.min(tracks.length, placed.col + placed.span);
            for (let i = expLo; i < expHi; i++) occupied[i] = true;
            if (placed.span === 1 && placed.col >= 0 && placed.col < tracks.length && tracks[placed.col]!.intrinsic !== "none") {
              const kFs = kcs.fontSize() || 16;
              const kMl = evalLength(kcs.get("margin-left"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
              const kMr = evalLength(kcs.get("margin-right"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
              const est = estimateIntrinsicWidth(kid, kcs, styleOf, rootFontSize, vw, vh, cq);
              intrSizes[placed.col]!.min = Math.max(intrSizes[placed.col]!.min, est.min + kMl + kMr);
              intrSizes[placed.col]!.max = Math.max(intrSizes[placed.col]!.max, est.max + kMl + kMr);
            }
            const nextEnd = placed.col + placed.span;
            cursor = nextEnd >= 0 && nextEnd < tracks.length ? nextEnd : 0;
          }
          const cols = sizeGridTracks(tracks, gap, parentW, occupied, intrSizes);
          for (const placed of placements) {
            const expLo = Math.max(0, placed.col);
            const expHi = Math.min(cols.length, placed.col + placed.span);
            const preCount = Math.max(0, Math.min(placed.col + placed.span, 0) - placed.col);
            const postCount = Math.max(0, placed.col + placed.span - Math.max(placed.col, cols.length));
            const implicitCount = preCount + postCount;
            if (implicitCount > 0 && !autoWidths) {
              map.set(placed.kid, null);
              continue;
            }
            let w = 0;
            let activeSpan = 0;
            for (let i = expLo; i < expHi; i++) {
              if (cols[i]! > 0 || !(tracks[i]!.autoFit && !occupied[i])) {
                w += cols[i]!;
                activeSpan++;
              }
            }
            if (preCount > 0) w += sumCyclicWidths(autoWidths!, placed.col, preCount);
            if (postCount > 0) w += sumCyclicWidths(autoWidths!, Math.max(placed.col, cols.length) - cols.length, postCount);
            const totalSpan = activeSpan + implicitCount;
            w += Math.max(0, totalSpan - 1) * gap;
            if (totalSpan > 0) map.set(placed.kid, w);
          }
        } else if (autoWidths) {
          for (const kid of elementChildren(parent)) {
            const kcs = styleOf(kid);
            const kd = kcs.get("display");
            const kp = kcs.get("position");
            if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
            const placed = parseGridSpan(kcs.get("grid-column-start"), kcs.get("grid-column-end"), 0, 0);
            const w = sumCyclicWidths(autoWidths, placed.col, placed.span) + Math.max(0, placed.span - 1) * gap;
            map.set(kid, w);
          }
        } else {
          for (const kid of elementChildren(parent)) {
            const kcs = styleOf(kid);
            const kd = kcs.get("display");
            const kp = kcs.get("position");
            if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
            const placed = parseGridSpan(kcs.get("grid-column-start"), kcs.get("grid-column-end"), 1, 0);
            if (placed.explicit && (placed.col !== 0 || placed.span > 1)) map.set(kid, null);
          }
        }
      }
      const cellW = parentBox.gridChildW.get(el);
      if (cellW === null) {
        availWUnknown = true;
      } else if (cellW !== undefined) {
        availW = cellW;
        availWUnknown = false;
      }
    } else if ((pDisp === "flex" || pDisp === "inline-flex") && !parentCs.get("flex-direction").startsWith("column")) {
      if (!parentBox.flexChildW) {
        parentBox.flexChildW = new Map();
        const pFs = parentCs.fontSize() || 16;
        const gap = evalLength(parentCs.get("column-gap"), parentW, pFs, rootFontSize, vw, vh, cq) ?? 0;
        const wraps = /^(?:wrap|wrap-reverse)$/i.test(parentCs.get("flex-wrap").trim());
        const items: FlexRowItem[] = [];
        for (const kid of elementChildren(parent)) {
          const kcs = styleOf(kid);
          const kd = kcs.get("display");
          const kp = kcs.get("position");
          if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
          const kFs = kcs.fontSize() || 16;
          const kBorderBox = kcs.get("box-sizing") === "border-box";
          const kBl = /^(?:none|hidden)$/i.test(kcs.get("border-left-style")) ? 0 : (evalLength(kcs.get("border-left-width"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0);
          const kBr = /^(?:none|hidden)$/i.test(kcs.get("border-right-style")) ? 0 : (evalLength(kcs.get("border-right-width"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0);
          const kPl = evalLength(kcs.get("padding-left"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
          const kPr = evalLength(kcs.get("padding-right"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
          const kPb = kBl + kBr + kPl + kPr;
          const kMl = evalLength(kcs.get("margin-left"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
          const kMr = evalLength(kcs.get("margin-right"), parentW, kFs, rootFontSize, vw, vh, cq) ?? 0;
          const fb = kcs.get("flex-basis").trim();
          const bLen = fb && fb !== "auto" && fb !== "content"
            ? evalLength(fb, parentW, kFs, rootFontSize, vw, vh, cq)
            : evalLength(kcs.get("width"), parentW, kFs, rootFontSize, vw, vh, cq);
          const intr = estimateIntrinsicWidth(kid, kcs, styleOf, rootFontSize, vw, vh, cq);
          const basisBorder = bLen !== null ? (kBorderBox ? bLen : bLen + kPb) : intr.max;
          const basisInner = bLen !== null ? (kBorderBox ? Math.max(0, bLen - kPb) : bLen) : Math.max(0, intr.max - kPb);
          const growRaw = parseFloat(kcs.get("flex-grow"));
          const shrinkRaw = parseFloat(kcs.get("flex-shrink"));
          const grow = Number.isFinite(growRaw) ? Math.max(0, growRaw) : 0;
          const shrink = Number.isFinite(shrinkRaw) ? Math.max(0, shrinkRaw) : 1;
          const kMinWin = kcs.winners.get("min-width");
          const kMinStr = kMinWin ? kcs.get("min-width").trim().toLowerCase() : "auto";
          const kMinRaw = kMinStr === "auto" ? null : evalLength(kMinStr, parentW, kFs, rootFontSize, vw, vh, cq);
          const kMaxRaw = evalLength(kcs.get("max-width"), parentW, kFs, rootFontSize, vw, vh, cq);
          const kCtype = kcs.get("container-type").trim().toLowerCase();
          const kContained = kCtype.includes("inline-size") || /\bsize\b/.test(kCtype.replace(/inline-size/g, ""));
          const kOvX = kcs.get("overflow-x").trim().toLowerCase();
          const kAutoMinEligible = kMinStr === "auto" && kMinRaw === null && kOvX === "visible" && !kContained;
          const kSpecW = evalLength(kcs.get("width"), parentW, kFs, rootFontSize, vw, vh, cq);
          const kSpecBorder = kSpecW !== null ? (kBorderBox ? Math.max(kSpecW, kPb) : kSpecW + kPb) : Infinity;
          const autoMinBorder = kAutoMinEligible ? Math.max(kPb, Math.min(kSpecBorder, intr.contentMin)) : kPb;
          const minBorder = kMinRaw !== null ? Math.max(kPb, kBorderBox ? kMinRaw : kMinRaw + kPb) : autoMinBorder;
          const maxBorder = kMaxRaw !== null ? Math.max(minBorder, kBorderBox ? kMaxRaw : kMaxRaw + kPb) : Infinity;
          const hypBorder = Math.max(minBorder, Math.min(maxBorder, basisBorder));
          items.push({ kid, basisBorder, basisInner, marginH: kMl + kMr, grow, shrink, minBorder, maxBorder, hypBorder, definite: bLen !== null || intr.definite });
        }
        parentBox.flexChildW = solveFlexRowWidths(items, parentW, gap, wraps);
      }
      flexAllocatedW = parentBox.flexChildW.get(el);
    }
  }

  const ml = evalLength(cs.get("margin-left"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  const mr = evalLength(cs.get("margin-right"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  const bl = /^(?:none|hidden)$/i.test(cs.get("border-left-style")) ? 0 : (evalLength(cs.get("border-left-width"), availW, fs, rootFontSize, vw, vh, cq) ?? 0);
  const br = /^(?:none|hidden)$/i.test(cs.get("border-right-style")) ? 0 : (evalLength(cs.get("border-right-width"), availW, fs, rootFontSize, vw, vh, cq) ?? 0);
  const pl = evalLength(cs.get("padding-left"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  const pr = evalLength(cs.get("padding-right"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  const padBorderH = bl + br + pl + pr;
  const borderBox = cs.get("box-sizing") === "border-box";
  const ctype = cs.get("container-type").trim().toLowerCase();
  const isInline = ctype.includes("inline-size");
  const isSize = /\bsize\b/.test(ctype.replace(/inline-size/g, ""));

  let borderW: number;
  let contentWUnknown = availWUnknown;
  if (flexAllocatedW !== undefined) {
    // Flex-row used main size (CSS Flexbox §9.7) already incorporates flex-basis, width, min/max, and margins.
    borderW = flexAllocatedW;
  } else {
    const rawW = cs.get("width").trim();
    const w = evalLength(rawW, availW, fs, rootFontSize, vw, vh, cq);
    if (w !== null) {
      borderW = borderBox ? w : w + padBorderH;
      if (!rawW.includes("%") && !cs.get("padding-left").includes("%") && !cs.get("padding-right").includes("%")) {
        contentWUnknown = false;
      }
    } else if (pos === "absolute" || pos === "fixed") {
      const leftPx = evalLength(cs.get("left"), availW, fs, rootFontSize, vw, vh, cq);
      const rightPx = evalLength(cs.get("right"), availW, fs, rootFontSize, vw, vh, cq);
      if (leftPx !== null && rightPx !== null) {
        borderW = Math.max(0, availW - leftPx - rightPx - ml - mr);
      } else if (isInline || isSize) {
        // CSS Containment 3 §3.1: shrink-to-fit inline-size container has zero intrinsic content width.
        borderW = padBorderH;
        contentWUnknown = false;
      } else {
        borderW = Math.max(0, availW - ml - mr);
      }
    } else {
      borderW = Math.max(0, availW - ml - mr);
    }
    const maxW = evalLength(cs.get("max-width"), availW, fs, rootFontSize, vw, vh, cq);
    if (maxW !== null) {
      const cap = borderBox ? maxW : maxW + padBorderH;
      borderW = Math.min(borderW, cap);
    }
    const minW = evalLength(cs.get("min-width"), availW, fs, rootFontSize, vw, vh, cq);
    if (minW !== null) {
      const floor = borderBox ? minW : minW + padBorderH;
      borderW = Math.max(borderW, floor);
    }
  }
  const contentW = Math.max(0, borderW - padBorderH);

  // Block size (only definite when explicitly specified or opposing top+bottom on abs/fixed).
  let contentH: number | null = null;
  const hRef = pos === "fixed" ? vh : pos === "absolute" ? (parentBox?.cbH ?? vh) : parentH;
  const bt = /^(?:none|hidden)$/i.test(cs.get("border-top-style")) ? 0 : (evalLength(cs.get("border-top-width"), availW, fs, rootFontSize, vw, vh, cq) ?? 0);
  const bb = /^(?:none|hidden)$/i.test(cs.get("border-bottom-style")) ? 0 : (evalLength(cs.get("border-bottom-width"), availW, fs, rootFontSize, vw, vh, cq) ?? 0);
  const pt = evalLength(cs.get("padding-top"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  const pb = evalLength(cs.get("padding-bottom"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
  let borderH: number | null = null;
  const h = evalLength(cs.get("height"), hRef, fs, rootFontSize, vw, vh, cq);
  if (h !== null) {
    borderH = borderBox ? h : h + bt + bb + pt + pb;
  } else if (pos === "absolute" || pos === "fixed") {
    const topPx = evalLength(cs.get("top"), hRef, fs, rootFontSize, vw, vh, cq);
    const botPx = evalLength(cs.get("bottom"), hRef, fs, rootFontSize, vw, vh, cq);
    if (topPx !== null && botPx !== null) {
      const mt = evalLength(cs.get("margin-top"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
      const mb = evalLength(cs.get("margin-bottom"), availW, fs, rootFontSize, vw, vh, cq) ?? 0;
      borderH = Math.max(0, hRef - topPx - botPx - mt - mb);
    }
  }
  if (borderH !== null) {
    const maxH = evalLength(cs.get("max-height"), hRef, fs, rootFontSize, vw, vh, cq);
    if (maxH !== null) borderH = Math.min(borderH, borderBox ? maxH : maxH + bt + bb + pt + pb);
    const minH = evalLength(cs.get("min-height"), hRef, fs, rootFontSize, vw, vh, cq);
    if (minH !== null) borderH = Math.max(borderH, borderBox ? minH : minH + bt + bb + pt + pb);
    contentH = Math.max(0, borderH - bt - bb - pt - pb);
  }

  const isPositioned = pos !== "static" && pos !== "";
  const cbW = isPositioned ? Math.max(0, borderW - bl - br) : (parentBox?.cbW ?? vw);
  const cbWUnknown = isPositioned ? contentWUnknown : (parentBox?.cbWUnknown ?? false);
  const cbH = isPositioned ? (borderH !== null ? Math.max(0, borderH - bt - bb) : null) : (parentBox?.cbH ?? vh);

  const baseStack = parentBox ? parentBox.containers : [];
  let containers = baseStack;
  if (isInline || isSize) {
    const rawName = cs.get("container-name").trim();
    const names = rawName && rawName !== "none" ? rawName.split(/\s+/).filter(Boolean) : [];
    containers = [
      ...baseStack,
      {
        names,
        type: isSize ? "size" : "inline-size",
        inlineSize: contentWUnknown ? null : contentW,
        blockSize: isSize ? contentH : null,
        fontSize: fs,
      },
    ];
  }
  return { contentW, contentWUnknown, contentH, containers, cbW, cbWUnknown, cbH };
}
