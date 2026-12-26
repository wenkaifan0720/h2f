// The cascade, as the Chrome resolver reads it from CDP: an element's candidate declarations (presentational hints, the
// browser's rules, the page's rules, the style attribute) in Chrome's order, and the winners among them as longhands
// (the resolver's winners(): the same ranks, orders and reset rules), with a computed style for what needs one.
import { registeredValue, type FontCtx } from "./registered.ts";
import { expand } from "./expand.ts";
import { fmt, INHERITED, Style, type Winner } from "./computed.ts";
import { LAYER_NONE, type Decl, type Rule, type Sheets } from "./sheets.ts";
import { containerQueriesMatch, type QueryContainer } from "./container.ts";
import { attrValue, nameOf, type Compiled } from "./selectors.ts";
import { type Element, attr, isElement, isText, ownLang, tagOf } from "./parse.ts";
import { adapter } from "parse5-htmlparser2-tree-adapter";

export type Origin = "ua" | "attr" | "author";
export type Cand = {
  name: string;
  value: string;
  important: boolean;
  origin: Origin;
  order: number;
  at: string;
  unlisted?: boolean;
  group?: number;
  ruleIdx?: number;
  declIdx?: number;
  allReset?: boolean;
};

function candGroup(c: { origin: Origin; order: number; group?: number }): number {
  if (c.group !== undefined) return c.group;
  return c.origin === "ua" ? 0 : Math.floor(c.order / 1e7);
}

function compareCandOrder(
  a: { order: number; origin: Origin; group?: number; ruleIdx?: number; declIdx?: number },
  b: { order: number; origin: Origin; group?: number; ruleIdx?: number; declIdx?: number },
): number {
  if (a.group !== undefined && b.group !== undefined) {
    return a.group - b.group || (a.ruleIdx ?? 0) - (b.ruleIdx ?? 0) || (a.declIdx ?? 0) - (b.declIdx ?? 0);
  }
  return a.order - b.order;
}

export type ContainerCtx = { stack: QueryContainer[]; rootFontSize: number; vw: number; vh: number };

type RuleEntry = { rule: Rule; sel: Compiled };
type PseudoIndex = {
  byId: Map<string, RuleEntry[]>;
  byClass: Map<string, RuleEntry[]>;
  byTag: Map<string, RuleEntry[]>;
  any: RuleEntry[];
};
type RuleIndex = {
  byPseudo: Map<string | null, PseudoIndex>;
  shadowDivMatches: { rule: Rule; spec: number }[];
};

const RULE_INDEX = new WeakMap<Rule[], RuleIndex>();
const CLASS_SPLIT_CACHE = new Map<string, string[]>();
const CLASS_SPLIT_MAX = 10000;

function splitClasses(raw: string): string[] {
  const hit = CLASS_SPLIT_CACHE.get(raw);
  if (hit !== undefined) return hit;
  // HTML Living Standard §2.3.1: class token lists split on ASCII whitespace only
  // (not U+00A0, U+2003, or other Unicode space separators).
  const trimmed = raw.replace(/^[ \t\r\n\f]+|[ \t\r\n\f]+$/g, "");
  const out = trimmed ? trimmed.split(/[ \t\r\n\f]+/) : [];
  if (CLASS_SPLIT_CACHE.size >= CLASS_SPLIT_MAX) CLASS_SPLIT_CACHE.clear();
  CLASS_SPLIT_CACHE.set(raw, out);
  return out;
}

// inside a stand-in parent, so :root does not match it
const SHADOW_DIV = (() => {
  const host = adapter.createElement("h2f-shadow", "http://www.w3.org/1999/xhtml" as never, []);
  const div = adapter.createElement("div", "http://www.w3.org/1999/xhtml" as never, []);
  adapter.appendChild(host, div);
  return div as unknown as Element;
})();

function buildRuleIndex(rules: Rule[]): RuleIndex {
  const byPseudo = new Map<string | null, PseudoIndex>();
  const shadowDivMatches: { rule: Rule; spec: number }[] = [];
  const getBucket = (pseudo: string | null): PseudoIndex => {
    let b = byPseudo.get(pseudo);
    if (!b) {
      b = { byId: new Map(), byClass: new Map(), byTag: new Map(), any: [] };
      byPseudo.set(pseudo, b);
    }
    return b;
  };
  const pushMap = (m: Map<string, RuleEntry[]>, k: string, e: RuleEntry) => {
    let list = m.get(k);
    if (!list) { list = []; m.set(k, list); }
    list.push(e);
  };
  for (const rule of rules) {
    let shadowSpec = -1;
    for (const sel of rule.sels) {
      const b = getBucket(sel.pseudo);
      const entry: RuleEntry = { rule, sel };
      const key = sel.key;
      if (key.kind === "id") pushMap(b.byId, key.value, entry);
      else if (key.kind === "class") pushMap(b.byClass, key.value, entry);
      else if (key.kind === "tag") pushMap(b.byTag, key.value, entry);
      else b.any.push(entry);
      if (rule.origin === "ua" && sel.pseudo === null && sel.spec > shadowSpec && sel.test(SHADOW_DIV)) {
        shadowSpec = sel.spec;
      }
    }
    if (shadowSpec >= 0) shadowDivMatches.push({ rule, spec: shadowSpec });
  }
  return { byPseudo, shadowDivMatches };
}

function ruleIndexOf(rules: Rule[]): RuleIndex {
  let idx = RULE_INDEX.get(rules);
  if (!idx) {
    idx = buildRuleIndex(rules);
    RULE_INDEX.set(rules, idx);
  }
  return idx;
}

/** Rules of one origin matching el (or its pseudo-element), with the specificity they matched at, in Chrome's order. */
function matched(el: Element, rules: Rule[], pseudo: string | null, containerCtx?: ContainerCtx): { rule: Rule; spec: number }[] {
  if (!rules.length) return [];
  const idx = ruleIndexOf(rules);
  const pidx = idx.byPseudo.get(pseudo);
  const hasShadow = pseudo === "placeholder" && idx.shadowDivMatches.length > 0;
  if (!pidx && !hasShadow) return [];

  const specs = new Map<Rule, number>();
  let containerOk: Map<Rule["containers"], boolean> | null = null;
  const checkList = (list: RuleEntry[] | undefined) => {
    if (!list) return;
    for (let i = 0; i < list.length; i++) {
      const { rule, sel } = list[i]!;
      const prev = specs.get(rule);
      if (prev !== undefined && sel.spec <= prev) continue;
      if (rule.containers?.length) {
        if (!containerCtx) continue;
        let ok = containerOk?.get(rule.containers);
        if (ok === undefined) {
          ok = containerQueriesMatch(rule.containers, containerCtx.stack, containerCtx.rootFontSize, containerCtx.vw, containerCtx.vh);
          if (!containerOk) containerOk = new Map();
          containerOk.set(rule.containers, ok);
        }
        if (!ok) continue;
      }
      if (sel.test(el)) specs.set(rule, sel.spec);
    }
  };

  if (pidx) {
    checkList(pidx.any);
    if (pidx.byTag.size) checkList(pidx.byTag.get(nameOf(el)));
    if (pidx.byId.size) {
      const id = attrValue(el, "id");
      if (id) checkList(pidx.byId.get(id));
    }
    if (pidx.byClass.size) {
      const clsRaw = attrValue(el, "class");
      if (clsRaw) {
        const classes = splitClasses(clsRaw);
        for (let i = 0; i < classes.length; i++) checkList(pidx.byClass.get(classes[i]!));
      }
    }
  }
  if (hasShadow) {
    for (const m of idx.shadowDivMatches) {
      const prev = specs.get(m.rule);
      if (prev === undefined || m.spec > prev) specs.set(m.rule, m.spec);
    }
  }
  if (!specs.size) return [];
  const out: { rule: Rule; spec: number }[] = [];
  for (const [rule, spec] of specs) out.push({ rule, spec });
  out.sort((a, b) => a.rule.layer - b.rule.layer || a.spec - b.spec || a.rule.src - b.rule.src);
  return out;
}

/** Candidates in cascade order (the resolver's candsOf). */
export function candsFor(el: Element, pseudo: string | null, ua: Sheets, author: Sheets, inline: Decl[], hints: Decl[], containerCtx?: ContainerCtx): Cand[] {
  const cands: Cand[] = [];
  if (!pseudo) hints.forEach((d, j) => cands.push({ name: d.name, value: d.value, important: false, origin: "attr", order: -1e6 + j, group: -1, ruleIdx: 0, declIdx: j, at: d.at, ...(d.unlisted ? { unlisted: true } : {}) }));
  const u = matched(el, ua.rules, pseudo);
  const a = matched(el, author.rules, pseudo, containerCtx);
  u.forEach((m, i) => m.rule.decls.forEach((d, j) => cands.push({ ...d, origin: "ua", order: i * 1000 + j, group: 0, ruleIdx: i, declIdx: j })));
  const groups: number[] = [];
  for (const m of a) if (groups[groups.length - 1] !== m.rule.layer) groups.push(m.rule.layer);
  let g = -1, last: number | null = null;
  a.forEach((m, k) => {
    const i = u.length + k;
    if (m.rule.layer !== last) { g++; last = m.rule.layer; }
    m.rule.decls.forEach((d, j) => {
      const group = d.important ? groups.length - 1 - g : g;
      cands.push({ ...d, origin: "author", order: group * 1e7 + i * 1000 + j, group, ruleIdx: i, declIdx: j });
    });
  });
  const inlineGroup = groups.length + 1;
  if (!pseudo) inline.forEach((d, j) => cands.push({ ...d, origin: "author", order: 1e9 + j, group: inlineGroup, ruleIdx: u.length + a.length, declIdx: j }));
  return cands;
}
export { LAYER_NONE };

const rankOf = (c: { important: boolean; origin: Origin }) => (c.important ? (c.origin === "ua" ? 3 : 2) : c.origin === "ua" ? 0 : 1);

// ------------------------------------------------------------------------------------------- custom properties
/** (M2) The page's @property registrations: a registered property that does not inherit starts from its initial value
 *  on every element (none: guaranteed invalid, so var() takes its fallback); at the root every one does. */
export type Registered = { syntax: string; inherits: boolean; initial: string | null };
let REGISTERED = new Map<string, Registered>();
let HAS_NON_INHERITING = false;
export function setRegistered(m: Map<string, Registered>) {
  REGISTERED = m;
  HAS_NON_INHERITING = false;
  for (const r of m.values()) {
    if (!r.inherits) { HAS_NON_INHERITING = true; break; }
  }
}

/** An element's custom properties: its own winners, the rest inherited; var() inside them substituted. */
export function customProps(cands: Cand[], parent: Map<string, string> | null, fonts?: FontCtx): Map<string, string> {
  let hasCustom = false;
  for (let i = 0; i < cands.length; i++) {
    const nm = cands[i]!.name;
    if (nm.charCodeAt(0) === 45 && nm.charCodeAt(1) === 45) { hasCustom = true; break; }
  }
  if (!hasCustom && parent !== null && !HAS_NON_INHERITING) return parent;
  const byName = new Map<string, Cand[]>();
  const best = new Map<string, Cand>();
  if (hasCustom) {
    for (const c of cands) {
      if (c.name.charCodeAt(0) !== 45 || c.name.charCodeAt(1) !== 45) continue;
      let list = byName.get(c.name);
      if (!list) { list = []; byName.set(c.name, list); }
      list.push(c);
      const p = best.get(c.name);
      if (p && (rankOf(p) > rankOf(c) || (rankOf(p) === rankOf(c) && compareCandOrder(p, c) > 0))) continue;
      best.set(c.name, c);
    }
  }
  const out = new Map(parent ?? []);
  // a registered property holds its computed value (registered.ts): what var() substitutes
  const typed = (n: string, v: string): string | null => { const r = REGISTERED.get(n); if (!r) return v; const t = registeredValue(r.syntax, v, fonts); return t === undefined ? v : t; };
  const initialOf = (r: Registered, n: string) => (r.initial === null ? null : typed(n, r.initial) ?? r.initial);
  for (const [n, r] of REGISTERED) if (!parent || !r.inherits) { const iv = initialOf(r, n); if (iv !== null) out.set(n, iv); else out.delete(n); }
  const raw = new Map<string, string>();
  for (const [n, c0] of best) {
    let c: Cand | null = c0;
    const list = byName.get(n)!;
    for (let step = 0; c && step < 16; step++) {
      const kw = c.value.trim().toLowerCase();
      if (kw !== "revert" && kw !== "revert-layer") break;
      if (c.origin === "ua") { c = null; break; }
      const curRank = rankOf(c);
      const curGroup = candGroup(c);
      let next: Cand | null = null;
      for (const e of list) {
        if (e === c) continue;
        const er = rankOf(e);
        const ok = kw === "revert"
          ? e.origin === "ua"
          : er < curRank || (er === curRank && e.origin !== "ua" && candGroup(e) < curGroup);
        if (ok && (!next || er > rankOf(next) || (er === rankOf(next) && compareCandOrder(e, next) > 0))) next = e;
      }
      c = next;
    }
    if (!c) continue;
    const kw = c.value.trim().toLowerCase();
    const reg = REGISTERED.get(n);
    if (kw === "inherit" || (kw === "unset" && (!reg || reg.inherits))) { const pv = parent?.get(n); if (pv !== undefined) out.set(n, pv); else out.delete(n); continue; }
    if (kw === "initial" || kw === "unset") { const iv = reg ? initialOf(reg, n) : null; if (iv !== null) out.set(n, iv); else out.delete(n); continue; }
    raw.set(n, c.value);
  }
  // substitute in an order that follows references (CSS Variables Level 1 §3: any cycle invalidates every
  // custom property in the cycle to guaranteed-invalid, ignoring fallbacks inside the cycle)
  const state = new Map<string, number>();
  const stack: string[] = [];
  const cyclic = new Set<string>();
  const resolveOne = (n: string): string | null => {
    if (!raw.has(n)) return out.get(n) ?? null;
    const st = state.get(n);
    if (st === 2) return out.get(n) ?? null;
    if (st === 1) {
      const idx = stack.indexOf(n);
      if (idx >= 0) for (let i = idx; i < stack.length; i++) cyclic.add(stack[i]!);
      return null;
    }
    state.set(n, 1);
    stack.push(n);
    let v = subst(raw.get(n)!, (m) => (raw.has(m) ? resolveOne(m) : out.get(m) ?? null));
    stack.pop();
    state.set(n, 2);
    if (cyclic.has(n)) v = null;
    const reg = REGISTERED.get(n);
    if (reg) {
      // invalid at computed-value time (a var() with no value, or a value off the syntax): unset, the parent's value
      // where it inherits, else the initial value
      const t = v === null ? null : typed(n, v);
      v = t !== null ? t : reg.inherits && parent ? parent.get(n) ?? initialOf(reg, n) : initialOf(reg, n);
    }
    if (v === null) out.delete(n);
    else out.set(n, v);
    return v;
  };
  for (const n of raw.keys()) resolveOne(n);
  return out;
}

/** UA-defined CSS environment variables (CSS Environment Variables Level 1 §2) on desktop/headless viewports. */
const UA_ENV = new Set([
  "safe-area-inset-top",
  "safe-area-inset-right",
  "safe-area-inset-bottom",
  "safe-area-inset-left",
  "safe-area-max-inset-top",
  "safe-area-max-inset-right",
  "safe-area-max-inset-bottom",
  "safe-area-max-inset-left",
]);

const MAX_SUBST_LEN = 32_768;
const MAX_SUBST_CALLS = 2_000;

/** var() and env() substituted; null when one has no value and no usable fallback (invalid at computed-value time). */
export function subst(value: string, get: (name: string) => string | null, depth = 0, budget: { calls: number } = { calls: 0 }): string | null {
  if (value.length > MAX_SUBST_LEN) return null;
  if (++budget.calls > MAX_SUBST_CALLS) return null;
  if (!/(?:var|env)\(/i.test(value) || depth > 20) return value;
  let out = "", i = 0;
  let invalid = false;
  const lower = value.toLowerCase();
  while (i < value.length) {
    // Skip CSS string literals so `content: "var(--x)"` preserves literal text.
    const ch = value[i];
    if (ch === '"' || ch === "'") {
      const start = i++;
      while (i < value.length) {
        if (value[i] === "\\") i += 2;
        else if (value[i] === ch) { i++; break; }
        else i++;
      }
      if (!invalid) out += value.slice(start, i);
      continue;
    }
    const atVar = lower.indexOf("var(", i);
    const atEnv = lower.indexOf("env(", i);
    const at = atVar < 0 ? atEnv : atEnv < 0 ? atVar : Math.min(atVar, atEnv);
    if (at < 0) { if (!invalid) out += value.slice(i); break; }
    // Stop before any quote that precedes `at` so strings are skipped cleanly.
    const qD = value.indexOf('"', i);
    const qS = value.indexOf("'", i);
    const nextQ = qD < 0 ? qS : qS < 0 ? qD : Math.min(qD, qS);
    if (nextQ >= 0 && nextQ < at) {
      if (!invalid) out += value.slice(i, nextQ);
      i = nextQ;
      continue;
    }
    const isEnv = at === atEnv;
    if (at > 0 && /[\w-]/.test(value[at - 1]!)) { if (!invalid) out += value.slice(i, at + 4); i = at + 4; continue; }
    if (!invalid) out += value.slice(i, at);
    let d = 0, j = at + 3;
    let q: string | null = null;
    for (; j < value.length; j++) {
      const cj = value[j];
      if (q) { if (cj === "\\") j++; else if (cj === q) q = null; continue; }
      if (cj === '"' || cj === "'") q = cj;
      else if (cj === "(") d++;
      else if (cj === ")") { d--; if (d === 0) break; }
    }
    const inner = value.slice(at + 4, j);
    let comma = -1;
    let q2: string | null = null;
    for (let k = 0, dd = 0; k < inner.length; k++) {
      const c = inner[k];
      if (q2) { if (c === "\\") k++; else if (c === q2) q2 = null; continue; }
      if (c === '"' || c === "'") q2 = c;
      else if (c === "(") dd++;
      else if (c === ")") dd--;
      else if (c === "," && dd === 0) { comma = k; break; }
    }
    const name = (comma < 0 ? inner : inner.slice(0, comma)).trim();
    const fallback = comma < 0 ? null : inner.slice(comma + 1).trim();
    let got = isEnv ? (UA_ENV.has(name) ? "0px" : null) : get(name);
    if (got === null) {
      if (fallback === null) {
        // Keep scanning remaining top-level var() references so cyclic dependencies after a missing var() are still detected.
        invalid = true;
        i = j + 1;
        continue;
      }
      got = subst(fallback, get, depth + 1, budget);
      if (got === null) {
        invalid = true;
        i = j + 1;
        continue;
      }
    }
    if (!invalid) {
      out += got.trim();
      if (out.length > MAX_SUBST_LEN) return null;
    }
    i = j + 1;
  }
  if (invalid || out.length > MAX_SUBST_LEN) return null;
  return subst(out, get, depth + 1, budget);
}
function resolveVars(value: string, customs: Map<string, string>): string {
  const r = subst(value, (n) => customs.get(n) ?? null);
  return r === null ? "" : /^\s*$/.test(r) ? "" : r === value ? r : r.replace(/\s{2,}/g, " ").trim();
}
/** The custom property a value that is one var() takes its value from (the resolver's varSource). */
export function varSource(value: string, customs: Map<string, string>, depth = 0): string | null {
  const v = value.trim();
  if (depth > 20 || !/^var\(/i.test(v) || v[v.length - 1] !== ")") return null;
  let d = 0, j = 3;
  for (; j < v.length; j++) { if (v[j] === "(") d++; else if (v[j] === ")") { d--; if (d === 0) break; } }
  if (j !== v.length - 1) return null;
  const inner = v.slice(4, j);
  let comma = -1;
  for (let k = 0, dd = 0; k < inner.length; k++) { const c = inner[k]; if (c === "(") dd++; else if (c === ")") dd--; else if (c === "," && dd === 0) { comma = k; break; } }
  const name = (comma < 0 ? inner : inner.slice(0, comma)).trim();
  if (customs.has(name)) return name;
  return comma < 0 ? null : varSource(inner.slice(comma + 1), customs, depth + 1);
}

const constEmptyVarRefs: [string, string][] = [];

/** Extracts `(resolvedLower, varName)` pairs for `var(--name[, fallback])` calls in a declaration value,
 *  used to keep custom-property provenance through shorthands like `border: 1px solid var(--ink)`. */
function extractVarRefs(raw: string, customs: Map<string, string>): [string, string][] {
  const out: [string, string][] = [];
  let i = 0;
  while (i < raw.length) {
    const m = /var\(/gi;
    m.lastIndex = i;
    const hit = m.exec(raw);
    if (!hit) break;
    let d = 0, j = hit.index + 3;
    for (; j < raw.length; j++) {
      if (raw[j] === "(") d++;
      else if (raw[j] === ")") { d--; if (d === 0) break; }
    }
    if (d !== 0) break;
    const call = raw.slice(hit.index, j + 1);
    const name = varSource(call, customs);
    if (name) {
      const res = resolveVars(call, customs).trim().toLowerCase();
      if (res) out.push([res, name]);
    }
    i = j + 1;
  }
  return out;
}

export { resolveVars };

// ------------------------------------------------------------------------------------------- winners
const RESET: Record<string, string> = {
  "border-image-source": "none", "border-image-slice": "100%", "border-image-width": "1", "border-image-outset": "0", "border-image-repeat": "stretch",
  "background-image": "none", "background-position-x": "0%", "background-position-y": "0%", "background-size": "auto", "background-repeat": "repeat",
  "background-attachment": "scroll", "background-origin": "padding-box", "background-clip": "border-box",
  "outline-color": "currentcolor", "outline-style": "none", "outline-width": "medium",
  "mask-image": "none", "mask-position": "0% 0%", "mask-size": "auto", "mask-repeat": "repeat", "mask-origin": "border-box", "mask-clip": "border-box", "mask-composite": "add", "mask-mode": "match-source",
  "text-decoration-color": "currentcolor", "text-decoration-style": "solid", "text-decoration-thickness": "auto", "list-style-image": "none",
  "column-rule-color": "currentcolor", "column-rule-style": "none", "column-rule-width": "medium",
  "transition-behavior": "normal", "transition-delay": "0s", "transition-timing-function": "ease",
  "animation-delay": "0s", "animation-direction": "normal", "animation-fill-mode": "none", "animation-iteration-count": "1", "animation-play-state": "running",
  "animation-timing-function": "ease", "animation-timeline": "auto", "animation-range-start": "normal", "animation-range-end": "normal", "animation-composition": "replace",
};
const UA_OPAQUE = /-webkit-|-internal-|\battr\(|\b(buttonface|buttontext|buttonborder|canvas|canvastext|field|fieldtext|linktext|visitedtext|activetext|highlight|highlighttext|graytext|mark|marktext|selecteditem|selecteditemtext|accentcolor|accentcolortext)\b/i;
const SYSTEM_FONT: Record<string, [string, string][]> = {
  "-webkit-small-control": [["font-style", "normal"], ["font-variant-ligatures", "normal"], ["font-variant-caps", "normal"], ["font-variant-numeric", "normal"],
    ["font-variant-east-asian", "normal"], ["font-variant-alternates", "normal"], ["font-variant-position", "normal"], ["font-variant-emoji", "normal"], ["font-weight", "400"],
    ["font-stretch", "100%"], ["font-size", "13.3333px"], ["line-height", "normal"], ["font-family", "Arial"], ["font-optical-sizing", "auto"], ["font-size-adjust", "none"],
    ["font-kerning", "auto"], ["font-feature-settings", "normal"], ["font-variation-settings", "normal"], ["font-language-override", "normal"]],
};

/** A browser-sheet value as the computed value it gives (internal forms Chrome's CSSOM rejects from a page). null: no candidate. */
function uaValue(v: string): string | null {
  // -internal-auto-base(auto, base): a control's appearance is auto here, so its first argument, wherever it stands (a
  // whole value, or a part of a shorthand: select's border: 1px solid -internal-auto-base(light-dark(...), currentColor))
  let s = v;
  for (let k = 0; k < 8; k++) {
    const m = /-internal-auto-base\(/i.exec(s);
    if (!m) break;
    const open = m.index + m[0].length;
    let comma = -1, close = -1;
    for (let i = open, d = 0; i < s.length; i++) {
      const c = s[i];
      if (c === "(") d++;
      else if (c === ")") { if (d === 0) { close = i; break; } d--; }
      else if (c === "," && d === 0 && comma < 0) comma = i;
    }
    if (close < 0) break;
    const first = s.slice(open, comma < 0 ? close : comma).trim();
    s = (s.slice(0, m.index) + first + s.slice(close + 1)).trim();
  }
  if (/^revert-rule$/i.test(s)) return null;
  s = s.replace(/-internal-light-dark\(/gi, "light-dark(").replace(/^-internal-quirk-inherit$/i, "inherit");
  // textarea's resize (the browser sheet's only use): computed as both, in either writing mode and with field-sizing:
  // content too (probed, Chrome 156)
  if (/^-internal-textarea-auto$/i.test(s)) return "both";
  return s;
}

export type WinnerOut = { style: Record<string, string>; logicalStyle?: Record<string, string>; uaProperties?: string[]; vars: Record<string, string>; unresolved: string[]; cs: Style; readsNonInheritedParent?: boolean };
type Best = { authoredName?: string; value: string; rank: number; order: number; group?: number; ruleIdx?: number; declIdx?: number; origin: Origin; implicit: boolean; computed: boolean; src: string | null; unlisted?: boolean };

/** (CSS Cascade 5) revert and revert-layer, as Blink's StyleCascade resolves them: the cascaded value of an earlier
 *  origin or layer stands in. revert from the author origin (presentational hints included) goes back to the browser's
 *  declarations (the user origin is empty), normal or important; from the browser's own, nothing is left (unset).
 *  revert-layer goes back to the best declaration below the declaration's layer: a lower origin or importance tier, or
 *  an earlier layer of its own tier (FindRevertLayer); with none, unset. */
function rollBack(list: Best[], cur: Best): Best | null {
  const kw = cur.value.trim().toLowerCase();
  if (cur.origin === "ua") return null;
  const curGroup = candGroup(cur);
  let out: Best | null = null;
  for (const e of list) {
    if (e === cur) continue;
    const ok = kw === "revert" ? e.origin === "ua" : e.rank < cur.rank || (e.rank === cur.rank && e.origin !== "ua" && candGroup(e) < curGroup);
    if (ok && (!out || e.rank > out.rank || (e.rank === out.rank && compareCandOrder(e, out) > 0))) out = e;
  }
  return out;
}
const KEYWORD_SET = new Set(["initial", "inherit", "unset", "revert", "revert-layer"]);
const isKeyword = (v: string): boolean => v.length >= 5 && v.length <= 12 && KEYWORD_SET.has(v.toLowerCase());

export function physical(lh: string, wm: string, rtl: boolean): string {
  if (!/block|inline|-(start|end)-/.test(lh)) return lh;
  const vertical = !wm.startsWith("horizontal");
  const lr = wm.endsWith("lr");
  const side: Record<string, string> = {
    "block-start": vertical ? (lr ? "left" : "right") : "top",
    "block-end": vertical ? (lr ? "right" : "left") : "bottom",
    "inline-start": vertical ? (rtl ? "bottom" : "top") : rtl ? "right" : "left",
    "inline-end": vertical ? (rtl ? "top" : "bottom") : rtl ? "left" : "right",
  };
  const dim = (axis: string) => ((axis === "block") !== vertical ? "height" : "width");
  let m: RegExpExecArray | null;
  if ((m = /^(margin|padding|scroll-margin|scroll-padding)-(block|inline)-(start|end)$/.exec(lh))) return m[1] + "-" + side[m[2] + "-" + m[3]];
  if ((m = /^inset-(block|inline)-(start|end)$/.exec(lh))) return side[m[1] + "-" + m[2]]!;
  if ((m = /^border-(block|inline)-(start|end)-(width|style|color)$/.exec(lh))) return "border-" + side[m[1] + "-" + m[2]] + "-" + m[3];
  if ((m = /^(min-|max-)?(block|inline)-size$/.exec(lh))) return (m[1] || "") + dim(m[2]!);
  if ((m = /^contain-intrinsic-(block|inline)-size$/.exec(lh))) return "contain-intrinsic-" + dim(m[1]!);
  if ((m = /^overflow-(block|inline)$/.exec(lh))) return dim(m[1]!) === "height" ? "overflow-y" : "overflow-x";
  if ((m = /^border-(start|end)-(start|end)-radius$/.exec(lh))) {
    const pair = [side["block-" + m[1]]!, side["inline-" + m[2]]!];
    const v = pair.find((s) => s === "top" || s === "bottom"), h = pair.find((s) => s === "left" || s === "right");
    return "border-" + v + "-" + h + "-radius";
  }
  return lh;
}

// A browser-default border has five implicit border-image resets absent from CDP's declaration list.
function hasImplicitBorderImage(c: Cand): boolean {
  // The native-control auto/base expression leaves each longhand pending until
  // computed value time. CDP exposes these resets as individual declarations.
  return c.origin === "ua" && c.name === "border" && !c.value.includes("-internal-auto-base(") &&
    !/^\s*(initial|inherit|unset|revert|revert-layer)\s*$/i.test(c.value);
}

/** The winning longhands (the resolver's winners()) and the computed style they give. */
export function winners(
  cands0: Cand[],
  customs: Map<string, string>,
  ctx: { parent: Style | null; root: Style | null; isRoot: boolean; pseudo: string | null; tag: string; menuSelect?: boolean; flexParent: boolean; note: (w: string) => void; markerOutside?: boolean; containerSize?: () => { w: number; h: number } | null },
): WinnerOut {
  let cands = cands0;
  // all: <keyword>: every candidate it beats is gone (direction, unicode-bidi and custom properties excepted)
  const allDecls = cands.filter((c) => c.name === "all");
  if (allDecls.length) {
    const top = allDecls.reduce((a, b) => (rankOf(b) > rankOf(a) || (rankOf(b) === rankOf(a) && compareCandOrder(b, a) > 0) ? b : a));
    const kw = top.value.trim().toLowerCase();
    const r = rankOf(top);
    const topGroup = candGroup(top);
    const reset = new Set<string>();
    cands = cands.filter((c) => {
      if (c === top || c.name.startsWith("--") || c.name === "direction" || c.name === "unicode-bidi") return c !== top;
      const cr = rankOf(c);
      const beaten = cr < r || (cr === r && compareCandOrder(c, top) < 0);
      if (!beaten) return c.name !== "all";
      if (kw === "revert") return c.origin === "ua";
      if (kw === "revert-layer") {
        if (top.origin === "ua") return false;
        return cr < r || (cr === r && c.origin !== "ua" && candGroup(c) < topGroup);
      }
      if (c.name !== "all") {
        const implicitBorderImage = hasImplicitBorderImage(c);
        for (const [lh] of expand(c.name, "initial")) {
          if (implicitBorderImage && lh.startsWith("border-image-")) continue;
          if (lh !== "direction" && lh !== "unicode-bidi") reset.add(lh);
        }
      }
      return false;
    });
    if (/^(initial|inherit|unset)$/.test(kw)) {
      // `all: initial` must also reset inherited properties that have no local candidate on this element.
      const implicitResets = new Set<string>();
      if (kw === "initial" && ctx.parent) {
        for (const lh of INHERITED) {
          if (lh === "direction" || lh === "unicode-bidi" || reset.has(lh)) continue;
          implicitResets.add(lh);
        }
      }
      for (const lh of reset) cands.push({ name: lh, value: kw, important: top.important, origin: top.origin, order: top.order, group: top.group, ruleIdx: top.ruleIdx, declIdx: top.declIdx, at: top.at });
      for (const lh of implicitResets) cands.push({ name: lh, value: kw, important: top.important, origin: top.origin, order: top.order, group: top.group, ruleIdx: top.ruleIdx, declIdx: top.declIdx, at: top.at, allReset: true });
    }
  }
  // writing-mode and direction first: the logical longhands map to physical ones by them
  const pre = (name: string, initial: string): string => {
    let best: Cand | null = null;
    for (const c of cands) if (c.name === name && (!best || rankOf(c) > rankOf(best) || (rankOf(c) === rankOf(best) && compareCandOrder(c, best) > 0))) best = c;
    const pv = ctx.parent ? ctx.parent.get(name) : initial;
    if (!best) return pv;
    const v = resolveVars(best.value, customs).trim().toLowerCase();
    return v === "inherit" || v === "unset" || v === "" ? pv : v === "initial" ? initial : v;
  };
  const wm = pre("writing-mode", "horizontal-tb"), rtl = pre("direction", "ltr") === "rtl";

  const best = new Map<string, Best>();
  const stack = new Map<string, Best[]>();
  const nonReset = new Map<string, number>();
  const unresolved: string[] = [];
  for (const c of cands) {
    if (c.name.startsWith("--")) continue;
    let value = c.value;
    let invalidAtComputed = false;
    const hasParen = value.includes("(");
    const hasVar = hasParen && /var\(/i.test(value);
    const src = hasVar ? varSource(value, customs) : null;
    const varRefs = hasVar && !src ? extractVarRefs(value, customs) : constEmptyVarRefs;
    if (hasParen && (hasVar || /env\(/i.test(value))) {
      value = resolveVars(value, customs);
      if (!value) { unresolved.push(c.name); value = "unset"; invalidAtComputed = true; }
    }
    let opaque = false;
    let longs: [string, string][];
    if (c.origin === "ua") {
      const u = uaValue(value);
      if (u === null) continue;
      const sys = SYSTEM_FONT[u.trim().toLowerCase()];
      if (c.name === "font" && sys) { longs = sys; opaque = true; }
      else {
        longs = expand(c.name, u, { ua: true });
        if (!longs.length) { longs = expand(c.name, "initial").map(([lh]) => [lh, u]); opaque = true; }
        else if (u !== value) opaque = true;
      }
    } else longs = expand(c.name, value);
    if (!longs.length) {
      if (hasVar) unresolved.push(c.name);
      else if (c.origin !== "ua") ctx.note(c.at + ": declaration not read: " + c.name + ": " + c.value);
      continue;
    }
    // CDP lists a browser-default shorthand as its longhands, none implicit: each is a declaration of its own there
    const shorthand = c.origin !== "ua" && !(longs.length === 1 && longs[0]![0] === c.name);
    const rank = rankOf(c);
    const uaBorderReset = hasImplicitBorderImage(c);
    for (const [lh0, v0] of longs) {
      if (uaBorderReset && lh0.startsWith("border-image-")) continue;
      const lh = physical(lh0, wm, rtl);
      const computed = opaque || (c.origin === "ua" && (UA_OPAQUE.test(v0) || v0 === ""));
      if (!c.allReset && !(shorthand && !computed && !invalidAtComputed && (RESET[lh] === v0 || (v0.length === 7 && v0.toLowerCase() === "initial")))) nonReset.set(lh, (nonReset.get(lh) || 0) + 1);
      const schemed = v0.includes("(") && /\blight-dark\(/i.test(v0);
      const matchesVal = (rv: string): boolean => {
        const vl = v0.trim().toLowerCase(), rvl = rv.trim().toLowerCase();
        if (vl === rvl) return true;
        if (!rvl) return false;
        const exp = expand(lh0, rv);
        return exp.length === 1 && exp[0]![1].trim().toLowerCase() === vl;
      };
      let from: string | null = null;
      if (!invalidAtComputed) {
        if (src && (!shorthand || matchesVal(value))) {
          from = src;
        } else if (varRefs.length) {
          const matches = varRefs.filter(([rv]) => matchesVal(rv));
          if (matches.length === 1 || (matches.length > 1 && matches.every(([, n]) => n === matches[0]![1]))) {
            from = matches[0]![1];
          }
        }
      }
      const entry: Best = { authoredName: c.origin === "author" ? lh0 : lh, value: v0, rank, order: c.order, group: c.group, ruleIdx: c.ruleIdx, declIdx: c.declIdx, origin: c.origin, implicit: !!c.allReset || (shorthand && !computed && !schemed && !invalidAtComputed), computed: computed || schemed, src: from, unlisted: !!c.unlisted };
      let st = stack.get(lh);
      if (!st) stack.set(lh, (st = []));
      st.push(entry);
      const prev = best.get(lh);
      if (prev && (prev.rank > rank || (prev.rank === rank && compareCandOrder(prev, entry) > 0))) continue;
      best.set(lh, entry);
    }
  }
  const wmap = new Map<string, Winner>();
  for (const [lh, b0] of best) {
    // the node's style keeps the keyword (its computed value); the computed style takes what it rolls back to
    let b: Best | null = b0;
    for (let k = 0; b && k < 16; k++) {
      const bv = b.value.trim();
      if (bv.length < 6 || bv.length > 12) break;
      const bl = bv.toLowerCase();
      if (bl !== "revert" && bl !== "revert-layer") break;
      b = rollBack(stack.get(lh)!, b);
    }
    if (!b) continue;
    wmap.set(lh, { value: lh === "font-family" ? familyAliases(b.value) : b.value, computed: b.computed, authored: b.origin === "author" });
  }
  const cs = new Style(ctx.parent, wmap, { root: ctx.root, isRoot: ctx.isRoot, pseudo: ctx.pseudo, tag: ctx.tag, menuSelect: ctx.menuSelect, note: ctx.note, flexParent: ctx.flexParent, markerOutside: ctx.markerOutside, containerSize: ctx.containerSize });
  const parentCs = ctx.parent;
  const style: Record<string, string> = {};
  const vars: Record<string, string> = {};
  const logicalStyle: Record<string, string> = {};
  const uaProperties: string[] = [];
  let readsNonInheritedParent = allDecls.length > 0;
  const sorted = [...best.entries()].sort((a, b) => compareCandOrder(a[1], b[1]));
  for (const [lh, w] of sorted) {
    if (w.value === "" || w.unlisted) continue;
    const keyword = isKeyword(w.value);
    if (!readsNonInheritedParent && keyword && !INHERITED.has(lh)) {
      const kl = w.value.toLowerCase();
      if (kl === "inherit" || (w.implicit && !nonReset.get(lh) && kl === "initial")) readsNonInheritedParent = true;
    }
    if (w.implicit && RESET[lh] === w.value && !nonReset.get(lh)) continue;
    if (w.implicit && !nonReset.get(lh) && keyword && w.value.toLowerCase() === "initial" && cs.resolved(lh) === (parentCs ? parentCs.resolved(lh) : cs.resolved(lh))) continue; // getComputedStyle's values: currentcolor resolved
    let v: string;
    if (keyword || w.computed || ((lh === "opacity" || lh === "fill-opacity" || lh === "stroke-opacity" || lh === "stop-opacity" || lh === "z-index" || lh === "order") && w.value.includes("("))) v = cs.resolved(lh);
    else v = cs.absolutize(
      w.value,
      lh === "font-size" ? cs.parentFontSize() : cs.fontSize(),
      { emFluid: lh === "font-size" ? cs.fluidParentFontSizeExpr() : cs.fluidFontSizeExpr(), preserveFluid: true },
    );
    // Physical longhands are the layout contract, including for host adapters.
    // Retain the winning logical spelling separately for directional targets.
    style[lh] = v;
    if (w.src && !keyword) vars[lh] = w.src;
    if (w.authoredName && w.authoredName !== lh) logicalStyle[w.authoredName] = v;
    if (w.origin === "ua") uaProperties.push(lh);
  }
  return {
    style, vars, unresolved, cs, readsNonInheritedParent,
    ...(Object.keys(logicalStyle).length ? { logicalStyle } : {}),
    ...(uaProperties.length ? { uaProperties: uaProperties.sort() } : {}),
  };
}

/** Chrome computes the family name BlinkMacSystemFont as the string "system-ui" (not the generic). */
function familyAliases(list: string): string {
  if (!/blinkmacsystemfont/i.test(list)) return list;
  const out: string[] = [];
  let at = 0, q: string | null = null;
  for (let i = 0; i <= list.length; i++) {
    const ch = list[i];
    if (q) { if (ch === q) q = null; continue; }
    if (ch === '"' || ch === "'") { q = ch; continue; }
    if (ch === "," || ch === undefined) { out.push(list.slice(at, i)); at = i + 1; }
  }
  return out.map((p) => (/^\s*blinkmacsystemfont\s*$/i.test(p) ? p.replace(/blinkmacsystemfont/i, '"system-ui"') : p)).join(",");
}

// ------------------------------------------------------------------------------------------- presentational hints
const SVG_PRESENTATION = ["fill", "fill-opacity", "fill-rule", "stroke", "stroke-width", "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit",
  "stroke-dasharray", "stroke-dashoffset", "opacity", "color", "display", "visibility", "overflow", "font-family", "font-size", "font-weight", "font-style", "text-anchor",
  "clip-path", "clip-rule", "mask", "filter", "color-interpolation", "color-interpolation-filters", "flood-color", "flood-opacity", "lighting-color", "stop-color",
  "stop-opacity", "shape-rendering", "text-rendering", "vector-effect", "dominant-baseline", "letter-spacing", "word-spacing", "pointer-events", "cursor", "paint-order",
  "transform-origin", "image-rendering", "mix-blend-mode", "isolation", "direction", "unicode-bidi", "writing-mode", "font-variant", "font-stretch", "text-decoration"];
const SVG_LENGTHS = new Set(["stroke-width", "stroke-dashoffset", "font-size", "letter-spacing", "word-spacing", "width", "height", "x", "y", "cx", "cy", "r", "rx", "ry"]);
// geometry properties an attribute sets, on the elements it belongs to (a nested svg's x and y too; the outer svg's
// width and height are read above)
const SVG_GEOMETRY_ATTRS: Record<string, string[]> = { circle: ["cx", "cy", "r"], ellipse: ["cx", "cy", "rx", "ry"], rect: ["x", "y", "width", "height", "rx", "ry"],
  image: ["x", "y", "width", "height"], use: ["x", "y", "width", "height"], foreignobject: ["x", "y", "width", "height"] };
// lengths whose CSS grammar takes a bare number as well (css-fill-stroke)
const NUMBER_OK = new Set(["stroke-width", "stroke-dashoffset"]);
const dimension = (v: string): string | null => {
  const m = /^\s*(\d+(?:\.\d+)?|\.\d+)\s*(%|px)?/.exec(v);
  if (!m) return null;
  return m[2] === "%" ? m[1] + "%" : m[1] + "px";
};
// Resolve dir=auto from the first strong character. Nested direction
// isolates and non-rendered script/style content do not determine the outer direction.
export function autoDirection(el: Element): string | null {
  const first = (text: string) => {
    const strong = /[\p{L}\u200e\u200f]/u.exec(text)?.[0];
    if (!strong) return null;
    return /[\u0590-\u08ff\u200f\ufb1d-\ufdff\ufe70-\ufeff\u{10800}-\u{10fff}\u{1e800}-\u{1efff}]/u.test(strong) ? "rtl" : "ltr";
  };
  if (tagOf(el) === "input") return first(attr(el, "value") ?? "");
  for (const child of el.children) {
    if (isElement(child) && (attr(child, "dir") !== null || /^(bdi|script|style|textarea)$/.test(tagOf(child)))) continue;
    const dir = isText(child) ? first(child.data) : isElement(child) ? autoDirection(child) : null;
    if (dir) return dir;
  }
  return null;
}

/** The style an element's attributes give (Chrome's attributesStyle), as declarations. */
export function hintsOf(el: Element, at: string): Decl[] {
  const t = tagOf(el);
  const out: Decl[] = [];
  const add = (name: string, value: string) => out.push({ name, value, important: false, at });
  const lang = ownLang(el);
  if ((el as any).namespace === "http://www.w3.org/2000/svg") {
    // CDP lists a presentation attribute's value as written; one CSS does not parse (a length with no unit) is marked
    // parsedOk false, which the resolver leaves out of style. Chrome still applies it, in px: the cascade has it, unlisted.
    const hint = (p: string, v: string) => {
      const raw = v.trim();
      if (SVG_LENGTHS.has(p) && !NUMBER_OK.has(p) && /^-?[\d.]+(e[+-]?\d+)?$/i.test(raw) && parseFloat(raw) !== 0) out.push({ name: p, value: raw + "px", important: false, at, unlisted: true });
      else add(p, raw);
    };
    if (t === "svg") for (const p of ["width", "height"]) { const v = attr(el, p); if (v !== null) hint(p, v); }
    for (const p of SVG_PRESENTATION) { const v = attr(el, p); if (v !== null) hint(p, v); }
    for (const p of SVG_GEOMETRY_ATTRS[t] ?? []) { const v = attr(el, p); if (v !== null) hint(p, v); }
  }
  if (t === "canvas") {
    // a canvas's width and height size its bitmap: as style they give only aspect-ratio, each read as a non-negative
    // integer (HTMLCanvasElement::CollectStyleForPresentationAttribute, ApplyIntegerAspectRatioToStyle)
    const int = (v: string | null) => { const m = v === null ? null : /^[\t\n\f\r ]*\+?(\d+)/.exec(v); return m ? String(parseInt(m[1]!, 10)) : null; };
    const w = int(attr(el, "width")), h = int(attr(el, "height"));
    if (w !== null && h !== null) add("aspect-ratio", "auto " + w + " / " + h);
  } else if (/^(img|video|iframe|embed|object)$/.test(t) || (t === "input" && (attr(el, "type") ?? "").toLowerCase() === "image")) {
    const w = attr(el, "width"), h = attr(el, "height");
    const wd = w !== null ? dimension(w) : null, hd = h !== null ? dimension(h) : null;
    if (wd) add("width", wd);
    if (hd) add("height", hd);
    if ((t === "img" || t === "video" || t === "input") && wd && hd && wd.endsWith("px") && hd.endsWith("px")) add("aspect-ratio", "auto " + parseFloat(wd) + " / " + parseFloat(hd));
  }
  if (((el as any).namespace ?? "http://www.w3.org/1999/xhtml") === "http://www.w3.org/1999/xhtml") {
    const draggable = attr(el, "draggable")?.toLowerCase();
    if (draggable === "true") { add("-webkit-user-drag", "element"); add("user-select", "none"); }
    else if (draggable === "false") add("-webkit-user-drag", "none");
  }
  if (lang !== null) add("-webkit-locale", JSON.stringify(lang));
  const dir = attr(el, "dir");
  if (dir !== null && /^(ltr|rtl)$/i.test(dir.trim())) add("direction", dir.trim().toLowerCase());
  if (dir?.trim().toLowerCase() === "auto") {
    const resolved = autoDirection(el);
    if (resolved) add("direction", resolved);
  }
  if (t === "font") {
    const c = attr(el, "color"); if (c) add("color", c);
    const f = attr(el, "face"); if (f) add("font-family", f);
  }
  const bg = attr(el, "bgcolor");
  if (bg && /^(body|table|tr|td|th|tbody|thead|tfoot)$/.test(t)) add("background-color", bg);
  // the hidden attribute (HTML elements): display none, or content-visibility hidden for until-found; a hint, so any rule wins
  const hidden = attr(el, "hidden");
  if (hidden !== null && ((el as any).namespace ?? "http://www.w3.org/1999/xhtml") === "http://www.w3.org/1999/xhtml") {
    if (hidden.trim().toLowerCase() === "until-found") add("content-visibility", "hidden");
    else add("display", "none");
  }
  return out;
}
export { fmt };
