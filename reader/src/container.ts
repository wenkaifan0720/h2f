// CSS Containment Module Level 3: @container size queries (parse, evaluate, and
// top-down box-model container inline/block size estimation).
import type { Messages } from "./messages.ts";
import type { Style } from "./computed.ts";
import { type Element, elementChildren } from "./parse.ts";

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
  inlineSize: number;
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

function resolveQueryPx(v: string, fontSize: number, rootFontSize: number, vw: number, vh: number): number | null {
  const m = /^(-?[\d.]+)(px|em|rem|vw|vh|ch|pt|pc|in|cm|mm)?$/i.exec(v.trim());
  if (!m) return null;
  const n = parseFloat(m[1]!);
  if (!Number.isFinite(n)) return null;
  switch ((m[2] ?? "px").toLowerCase()) {
    case "px": return n;
    case "em": return n * fontSize;
    case "rem": return n * rootFontSize;
    case "vw": return (n * vw) / 100;
    case "vh": return (n * vh) / 100;
    case "ch": return n * fontSize * 0.5;
    case "pt": return (n * 96) / 72;
    case "pc": return (n * 96) / 6;
    case "in": return n * 96;
    case "cm": return (n * 96) / 2.54;
    case "mm": return (n * 96) / 25.4;
    default: return null;
  }
}

function parseRatio(v: string): number | null {
  const m = /^([\d.]+)\s*(?:\/\s*([\d.]+))?$/.exec(v.trim());
  if (!m) return null;
  const a = parseFloat(m[1]!);
  const b = m[2] ? parseFloat(m[2]) : 1;
  return Number.isFinite(a) && Number.isFinite(b) && b > 0 ? a / b : null;
}

function cmp(a: number, op: string, b: number): boolean {
  return op === "<" ? a < b : op === "<=" ? a <= b : op === ">" ? a > b : op === ">=" ? a >= b : Math.abs(a - b) < 1e-6;
}

function evalFeature(raw: string, c: QueryContainer, rootFontSize: number, vw: number, vh: number): boolean {
  const f = raw.toLowerCase().trim();
  const dimVal = (name: string): number | null => {
    if (name === "width" || name === "inline-size") return c.inlineSize;
    if (name === "height" || name === "block-size") return c.type === "size" ? c.blockSize : null;
    if (name === "aspect-ratio") return c.type === "size" && c.blockSize && c.blockSize > 0 ? c.inlineSize / c.blockSize : null;
    return null;
  };
  // Range syntax: `width >= 600px`, `400px <= inline-size <= 800px`
  const r = /^(?:([\d.]+(?:px|em|rem|vw|vh|ch|pt|pc|in|cm|mm|\/[\d.]+)?)\s*(<=|<|>=|>)\s*)?(width|inline-size|height|block-size|aspect-ratio)\s*(?:(<=|<|>=|>|=)\s*([\d.]+(?:px|em|rem|vw|vh|ch|pt|pc|in|cm|mm|\/[\d.]+)?))?$/.exec(f);
  if (r && (r[1] || r[5])) {
    const feat = r[3]!;
    const val = dimVal(feat);
    if (val === null) return false;
    const toNum = (tok: string) => (feat === "aspect-ratio" ? parseRatio(tok) : resolveQueryPx(tok, c.fontSize, rootFontSize, vw, vh));
    let ok = true;
    if (r[1]) {
      const a = toNum(r[1]);
      if (a === null) return false;
      ok = ok && cmp(a, r[2]!, val);
    }
    if (r[5]) {
      const b = toNum(r[5]);
      if (b === null) return false;
      ok = ok && cmp(val, r[4]!, b);
    }
    return ok;
  }
  const m = /^([a-z-]+)\s*(?::\s*(.+))?$/.exec(f);
  if (!m) return false;
  const prop = m[1]!;
  const v = (m[2] ?? "").trim();
  const dim = /^(min-|max-)?(width|inline-size|height|block-size)$/.exec(prop);
  if (dim) {
    const val = dimVal(dim[2]!);
    if (val === null) return false;
    if (!v) return val > 0;
    const n = resolveQueryPx(v, c.fontSize, rootFontSize, vw, vh);
    if (n === null) return false;
    return dim[1] === "min-" ? val >= n - 1e-6 : dim[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  const ar = /^(min-|max-)?aspect-ratio$/.exec(prop);
  if (ar) {
    const val = dimVal("aspect-ratio");
    if (val === null) return false;
    if (!v) return val > 0;
    const n = parseRatio(v);
    if (n === null) return false;
    return ar[1] === "min-" ? val >= n - 1e-6 : ar[1] === "max-" ? val <= n + 1e-6 : Math.abs(val - n) < 1e-6;
  }
  if (prop === "orientation") {
    if (c.type !== "size" || c.blockSize === null) return false;
    return v === (c.blockSize >= c.inlineSize ? "portrait" : "landscape");
  }
  return false;
}

function evalExpr(e: ContainerExpr, c: QueryContainer, rootFontSize: number, vw: number, vh: number): boolean {
  switch (e.k) {
    case "not": return !evalExpr(e.a, c, rootFontSize, vw, vh);
    case "and": return e.xs.every((x) => evalExpr(x, c, rootFontSize, vw, vh));
    case "or": return e.xs.some((x) => evalExpr(x, c, rootFontSize, vw, vh));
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
    if (!evalExpr(q.expr, found, rootFontSize, vw, vh)) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Top-down CSS box-model container size estimation (pure static, no browser)
// ---------------------------------------------------------------------------

/** Resolve a CSS length/percentage/calc/min/max/clamp against a reference size `pctBase`. */
function evalLength(raw: string | undefined, pctBase: number, fontSize: number, rootFontSize: number, vw: number, vh: number): number | null {
  if (!raw) return null;
  const s = raw.trim().toLowerCase();
  if (!s || s === "auto" || s === "none" || s === "min-content" || s === "max-content" || s === "fit-content") return null;
  if (s === "0") return 0;
  if (s.endsWith("%")) {
    const n = parseFloat(s.slice(0, -1));
    return Number.isFinite(n) ? (n * pctBase) / 100 : null;
  }
  const simple = resolveQueryPx(s, fontSize, rootFontSize, vw, vh);
  if (simple !== null) return simple;
  const fn = /^(calc|min|max|clamp)\((.*)\)$/.exec(s);
  if (!fn) return null;
  const kind = fn[1]!;
  const inner = fn[2]!;
  if (kind === "calc") return evalCalc(inner, pctBase, fontSize, rootFontSize, vw, vh);
  const args = splitTopComma(inner).map((a) => evalCalc(a, pctBase, fontSize, rootFontSize, vw, vh));
  if (args.some((x) => x === null)) return null;
  const nums = args as number[];
  if (kind === "min") return Math.min(...nums);
  if (kind === "max") return Math.max(...nums);
  if (kind === "clamp" && nums.length === 3) return Math.min(nums[2]!, Math.max(nums[0]!, nums[1]!));
  return null;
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

function evalCalc(expr: string, pctBase: number, fontSize: number, rootFontSize: number, vw: number, vh: number): number | null {
  const s = expr.trim();
  if (!s) return null;
  // Split top-level + and - (with surrounding spaces as CSS calc requires).
  const terms: { sign: number; text: string }[] = [];
  let d = 0;
  let start = 0;
  let sign = 1;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") d++;
    else if (c === ")") d--;
    else if (d === 0 && (c === "+" || c === "-") && i > 0 && /\s/.test(s[i - 1]!) && i + 1 < s.length && /\s/.test(s[i + 1]!)) {
      terms.push({ sign, text: s.slice(start, i).trim() });
      sign = c === "+" ? 1 : -1;
      start = i + 1;
    }
  }
  terms.push({ sign, text: s.slice(start).trim() });
  if (terms.length > 1) {
    let total = 0;
    for (const t of terms) {
      const v = evalCalc(t.text, pctBase, fontSize, rootFontSize, vw, vh);
      if (v === null) return null;
      total += t.sign * v;
    }
    return total;
  }
  // Top-level * and /
  let mulAt = -1;
  let mulOp = "";
  d = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "(") d++;
    else if (c === ")") d--;
    else if (d === 0 && (c === "*" || c === "/")) {
      mulAt = i;
      mulOp = c;
    }
  }
  if (mulAt > 0) {
    const a = evalCalc(s.slice(0, mulAt), pctBase, fontSize, rootFontSize, vw, vh);
    const b = evalCalc(s.slice(mulAt + 1), pctBase, fontSize, rootFontSize, vw, vh);
    if (a === null || b === null) return null;
    if (mulOp === "*") return a * b;
    return b === 0 ? null : a / b;
  }
  if (s.startsWith("(") && s.endsWith(")")) return evalCalc(s.slice(1, -1), pctBase, fontSize, rootFontSize, vw, vh);
  const numOnly = /^-?[\d.]+$/.exec(s);
  if (numOnly) return parseFloat(s);
  return evalLength(s, pctBase, fontSize, rootFontSize, vw, vh);
}

type GridTrack = { min: number; max: number; fr: number };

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

function parseTrackToken(tok: string, avail: number, fs: number, rfs: number, vw: number, vh: number): GridTrack | null {
  const t = tok.trim().toLowerCase();
  if (!t || t === "none") return null;
  if (t.endsWith("fr")) {
    const fr = parseFloat(t.slice(0, -2));
    return Number.isFinite(fr) ? { min: 0, max: Infinity, fr } : null;
  }
  if (t === "auto" || t === "min-content" || t === "max-content") {
    return { min: 0, max: Infinity, fr: 1 };
  }
  const mm = /^minmax\((.*)\)$/.exec(t);
  if (mm) {
    const parts = splitTopComma(mm[1]!);
    if (parts.length !== 2) return null;
    const lo = evalLength(parts[0], avail, fs, rfs, vw, vh) ?? 0;
    const hiStr = parts[1]!.trim();
    if (hiStr.endsWith("fr")) {
      const fr = parseFloat(hiStr.slice(0, -2));
      return { min: lo, max: Infinity, fr: Number.isFinite(fr) ? fr : 1 };
    }
    const hi = evalLength(hiStr, avail, fs, rfs, vw, vh);
    return { min: lo, max: hi ?? Infinity, fr: hi === null ? 1 : 0 };
  }
  const len = evalLength(t, avail, fs, rfs, vw, vh);
  return len !== null ? { min: len, max: len, fr: 0 } : null;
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
): number[] | null {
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
      const parsedInner = innerToks.map((x) => parseTrackToken(x, avail, fs, rfs, vw, vh));
      if (parsedInner.some((x) => x === null)) return null;
      const inner = parsedInner as GridTrack[];
      if (cntStr === "auto-fit" || cntStr === "auto-fill") {
        const repMin = inner.reduce((a, b) => a + Math.max(b.min, b.fr === 0 && Number.isFinite(b.max) ? b.max : 0), 0) + Math.max(0, inner.length - 1) * gap;
        const unit = Math.max(1, repMin);
        const count = Math.max(1, Math.floor((avail + gap) / (unit + gap)));
        for (let k = 0; k < count; k++) tracks.push(...inner.map((x) => ({ ...x })));
      } else {
        const count = parseInt(cntStr, 10);
        if (!Number.isFinite(count) || count <= 0 || count > 200) return null;
        for (let k = 0; k < count; k++) tracks.push(...inner.map((x) => ({ ...x })));
      }
    } else {
      const tr = parseTrackToken(tok, avail, fs, rfs, vw, vh);
      if (!tr) return null;
      tracks.push(tr);
    }
  }
  if (!tracks.length) return null;
  const totalGap = Math.max(0, tracks.length - 1) * gap;
  const fixedSum = tracks.reduce((s, tr) => s + (tr.fr > 0 ? 0 : tr.min), 0);
  const frSum = tracks.reduce((s, tr) => s + tr.fr, 0);
  const free = Math.max(0, avail - totalGap - fixedSum);
  return tracks.map((tr) => {
    if (tr.fr > 0 && frSum > 0) {
      const share = (free * tr.fr) / frSum;
      return Math.min(tr.max, Math.max(tr.min, share));
    }
    return tr.min;
  });
}

function parseGridSpan(startRaw: string, endRaw: string, numCols: number, cursor: number): { col: number; span: number } {
  const s = startRaw.trim().toLowerCase();
  const e = endRaw.trim().toLowerCase();
  const sInt = /^-?\d+$/.test(s) ? parseInt(s, 10) : null;
  const eInt = /^-?\d+$/.test(e) ? parseInt(e, 10) : null;
  const sSpan = /^span\s+(\d+)/.exec(s);
  const eSpan = /^span\s+(\d+)/.exec(e);
  if (sInt !== null && eInt !== null) {
    const a = sInt > 0 ? sInt - 1 : numCols + sInt + 1;
    const b = eInt > 0 ? eInt - 1 : numCols + eInt + 1;
    const lo = Math.max(0, Math.min(a, b));
    const hi = Math.min(numCols, Math.max(a, b));
    return { col: lo, span: Math.max(1, hi - lo) };
  }
  if (sInt !== null && eSpan) {
    const lo = Math.max(0, sInt > 0 ? sInt - 1 : numCols + sInt + 1);
    return { col: lo, span: Math.max(1, Math.min(numCols - lo, parseInt(eSpan[1]!, 10))) };
  }
  if (sSpan) {
    const sp = Math.max(1, Math.min(numCols, parseInt(sSpan[1]!, 10)));
    const col = cursor + sp <= numCols ? cursor : 0;
    return { col, span: sp };
  }
  if (eSpan) {
    const sp = Math.max(1, Math.min(numCols, parseInt(eSpan[1]!, 10)));
    const col = cursor + sp <= numCols ? cursor : 0;
    return { col, span: sp };
  }
  if (sInt !== null) {
    const lo = Math.max(0, sInt > 0 ? sInt - 1 : numCols + sInt + 1);
    return { col: Math.min(numCols - 1, lo), span: 1 };
  }
  return { col: cursor % numCols, span: 1 };
}

export type BoxEst = {
  contentW: number;
  contentH: number | null;
  containers: QueryContainer[];
  /** For grid/flex containers: precomputed child -> allocated cell width map. */
  gridChildW?: Map<Element, number>;
};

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

  // Determine the containing block inline width available to `el`.
  let availW = parentW;
  const pos = cs.get("position");
  if (pos === "fixed") {
    availW = vw;
  } else if (parent && parentBox && parentCs) {
    const pDisp = parentCs.get("display");
    if (pDisp === "grid" || pDisp === "inline-grid") {
      if (!parentBox.gridChildW) {
        const map = new Map<Element, number>();
        parentBox.gridChildW = map;
        const pFs = parentCs.fontSize() || 16;
        const gap = evalLength(parentCs.get("column-gap"), parentW, pFs, rootFontSize, vw, vh) ?? 0;
        const cols = resolveGridColumns(parentCs.get("grid-template-columns"), gap, parentW, pFs, rootFontSize, vw, vh);
        if (cols && cols.length) {
          let cursor = 0;
          for (const kid of elementChildren(parent)) {
            const kcs = kid === el ? cs : siblingStyle(kid);
            const kd = kcs.get("display");
            const kp = kcs.get("position");
            if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
            const placed = parseGridSpan(kcs.get("grid-column-start"), kcs.get("grid-column-end"), cols.length, cursor);
            let w = 0;
            for (let i = placed.col; i < Math.min(cols.length, placed.col + placed.span); i++) w += cols[i]!;
            w += Math.max(0, placed.span - 1) * gap;
            map.set(kid, w);
            cursor = (placed.col + placed.span) % cols.length;
          }
        }
      }
      if (pos !== "absolute") {
        const cellW = parentBox.gridChildW.get(el);
        if (cellW !== undefined) availW = cellW;
      }
    } else if ((pDisp === "flex" || pDisp === "inline-flex") && !parentCs.get("flex-direction").startsWith("column")) {
      if (!parentBox.gridChildW) {
        const map = new Map<Element, number>();
        parentBox.gridChildW = map;
        const pFs = parentCs.fontSize() || 16;
        const gap = evalLength(parentCs.get("column-gap"), parentW, pFs, rootFontSize, vw, vh) ?? 0;
        const items: { kid: Element; basis: number; grow: number; definite: boolean }[] = [];
        for (const kid of elementChildren(parent)) {
          const kcs = kid === el ? cs : siblingStyle(kid);
          const kd = kcs.get("display");
          const kp = kcs.get("position");
          if (kd === "none" || kp === "absolute" || kp === "fixed") continue;
          const kFs = kcs.fontSize() || 16;
          const fb = kcs.get("flex-basis");
          const bLen = fb && fb !== "auto" ? evalLength(fb, parentW, kFs, rootFontSize, vw, vh) : evalLength(kcs.get("width"), parentW, kFs, rootFontSize, vw, vh);
          const grow = Math.max(0, parseFloat(kcs.get("flex-grow")) || 0);
          items.push({ kid, basis: bLen ?? 0, grow, definite: bLen !== null });
        }
        if (items.length && items.every((it) => it.definite || it.grow > 0)) {
          const totalGap = Math.max(0, items.length - 1) * gap;
          const sumBasis = items.reduce((a, b) => a + b.basis, 0);
          const sumGrow = items.reduce((a, b) => a + b.grow, 0);
          const free = Math.max(0, parentW - totalGap - sumBasis);
          for (const it of items) {
            const share = it.basis + (sumGrow > 0 ? (free * it.grow) / sumGrow : 0);
            if (share > 0) map.set(it.kid, share);
          }
        }
      }
      if (pos !== "absolute") {
        const cellW = parentBox.gridChildW.get(el);
        if (cellW !== undefined) availW = cellW;
      }
    }
  }

  const ml = evalLength(cs.get("margin-left"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const mr = evalLength(cs.get("margin-right"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const bl = evalLength(cs.get("border-left-width"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const br = evalLength(cs.get("border-right-width"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const pl = evalLength(cs.get("padding-left"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const pr = evalLength(cs.get("padding-right"), availW, fs, rootFontSize, vw, vh) ?? 0;
  const padBorderH = bl + br + pl + pr;
  const borderBox = cs.get("box-sizing") === "border-box";

  let w = evalLength(cs.get("width"), availW, fs, rootFontSize, vw, vh);
  let borderW: number;
  if (w !== null) {
    borderW = borderBox ? w : w + padBorderH;
  } else {
    borderW = Math.max(0, availW - ml - mr);
  }
  const maxW = evalLength(cs.get("max-width"), availW, fs, rootFontSize, vw, vh);
  if (maxW !== null) {
    const cap = borderBox ? maxW : maxW + padBorderH;
    borderW = Math.min(borderW, cap);
  }
  const minW = evalLength(cs.get("min-width"), availW, fs, rootFontSize, vw, vh);
  if (minW !== null) {
    const floor = borderBox ? minW : minW + padBorderH;
    borderW = Math.max(borderW, floor);
  }
  const contentW = Math.max(0, borderW - padBorderH);

  // Block size (only definite when explicitly specified).
  let contentH: number | null = null;
  const h = evalLength(cs.get("height"), parentH, fs, rootFontSize, vw, vh);
  if (h !== null) {
    const bt = evalLength(cs.get("border-top-width"), availW, fs, rootFontSize, vw, vh) ?? 0;
    const bb = evalLength(cs.get("border-bottom-width"), availW, fs, rootFontSize, vw, vh) ?? 0;
    const pt = evalLength(cs.get("padding-top"), availW, fs, rootFontSize, vw, vh) ?? 0;
    const pb = evalLength(cs.get("padding-bottom"), availW, fs, rootFontSize, vw, vh) ?? 0;
    contentH = Math.max(0, borderBox ? h - bt - bb - pt - pb : h);
  }

  const baseStack = parentBox ? parentBox.containers : [];
  const ctype = cs.get("container-type").trim().toLowerCase();
  const isInline = ctype.includes("inline-size");
  const isSize = /\bsize\b/.test(ctype.replace(/inline-size/g, ""));
  let containers = baseStack;
  if (isInline || isSize) {
    const rawName = cs.get("container-name").trim();
    const names = rawName && rawName !== "none" ? rawName.split(/\s+/).filter(Boolean) : [];
    containers = [
      ...baseStack,
      {
        names,
        type: isSize ? "size" : "inline-size",
        inlineSize: contentW,
        blockSize: contentH,
        fontSize: fs,
      },
    ];
  }
  return { contentW, contentH, containers };
}
