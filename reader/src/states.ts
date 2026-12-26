// (step 4) FORMAT states: the selector scanner the resolver runs in the page (states.js scan, analysePart; ported from
// the 3.0 probe), as plain functions over selector text: which compound of a selector holds each state pseudo-class
// (its host), and the relaxed selector that matches every element the selector could style.
// @ts-nocheck: the in-page JavaScript, ported as it is

export const ORDER = ["hover", "focus", "focus-visible", "focus-within", "active", "checked", "disabled", "placeholder-shown", "open", "modal", "popover-open", "target", "target-within", "indeterminate", "user-invalid"];
const STATE_AT = /^:(hover|focus-visible|focus-within|focus|active|checked|disabled|enabled|placeholder-shown|popover-open|open|modal|target-within|target|indeterminate|user-invalid)(?![-\w(])/i;
const OPEN_ATTR = /^\[\s*open\s*\]$/i;
const UA_PART = /^::(file-selector-button|-webkit-file-upload-button|-webkit-slider-runnable-track|-webkit-slider-thumb|-webkit-progress-bar|-webkit-progress-value|-webkit-meter-bar|-webkit-meter-optimum-value|-webkit-meter-suboptimum-value|-webkit-meter-even-less-good-value|-webkit-color-swatch|-webkit-calendar-picker-indicator|-webkit-search-cancel-button)$/i;
/** A selector the scan looks at: one with a pure-CSS state pseudo-class or [open]. */
export const HAS_STATE = /:(hover|focus|active|checked|disabled|enabled|placeholder-shown|open|modal|popover-open|target|indeterminate|user-invalid)|\[\s*open\s*\]/i;

export type Occ = { state: string; host: string; self: boolean; negated: boolean; inHas: boolean; hasSibling: boolean };
export type Analysed = { part: string; base?: string; pseudo?: string | null; relaxed?: string; occ?: Occ[]; ua?: boolean; unsupported?: string };

const MERGE_FN = new Set(['is', 'where', 'not', 'matches', '-webkit-any', 'any']);
const isHex = (c) => /[0-9a-f]/i.test(c);

const CSS_WS = /[ \t\r\n\f]/;
const CSS_COMB = /[ \t\r\n\f>+~]/;

// Skips an escape at s[i] ('\\'); returns the index after it.
const skipEscape = (s, i) => {
  if (isHex(s[i + 1] || '')) {
    let j = i + 1;
    while (j < s.length && j < i + 7 && isHex(s[j])) j++;
    if (CSS_WS.test(s[j] || '')) j++;
    return j;
  }
  return i + 2;
};
const skipString = (s, i) => {
  const q = s[i];
  let j = i + 1;
  while (j < s.length && s[j] !== q) j += s[j] === '\\' ? 2 : 1;
  return j + 1;
};
const skipBracket = (s, i) => {
  let j = i + 1;
  while (j < s.length && s[j] !== ']') {
    if (s[j] === '"' || s[j] === "'") j = skipString(s, j);
    else if (s[j] === '\\') j = skipEscape(s, j);
    else j++;
  }
  return j + 1;
};

// Top-level split on commas.
const splitTop = (s) => {
  const out = [];
  let depth = 0, start = 0, i = 0;
  while (i < s.length) {
    const c = s[i];
    if (c === '\\') { i = skipEscape(s, i); continue; }
    if (c === '"' || c === "'") { i = skipString(s, i); continue; }
    if (c === '[') { i = skipBracket(s, i); continue; }
    if (c === '(') depth++;
    else if (c === ')') depth--;
    else if (c === ',' && depth === 0) { out.push(s.slice(start, i).trim()); start = i + 1; }
    i++;
  }
  out.push(s.slice(start).trim());
  return out.filter(Boolean);
};

// The end of the compound that runs through position i (same depth).
const compoundEnd = (s, i) => {
  let depth = 0;
  while (i < s.length) {
    const c = s[i];
    if (c === '\\') { i = skipEscape(s, i); continue; }
    if (c === '"' || c === "'") { i = skipString(s, i); continue; }
    if (c === '[') { i = skipBracket(s, i); continue; }
    if (c === '(') depth++;
    else if (c === ')') { if (depth === 0) return i; depth--; }
    else if (depth === 0 && /[ \t\r\n\f>+~,]/.test(c)) return i;
    i++;
  }
  return i;
};

// A trailing pseudo-element of a complex selector, at depth 0:
// { base, pseudo, after } where after is text that follows it.
const pseudoElement = (s) => {
  let depth = 0, i = 0;
  while (i < s.length) {
    const c = s[i];
    if (c === '\\') { i = skipEscape(s, i); continue; }
    if (c === '"' || c === "'") { i = skipString(s, i); continue; }
    if (c === '[') { i = skipBracket(s, i); continue; }
    if (c === '(') depth++;
    else if (c === ')') depth--;
    else if (depth === 0 && c === ':' && s[i + 1] === ':') {
      let j = i + 2;
      while (j < s.length && /[-\w]/.test(s[j])) j++;
      if (s[j] === '(') {
        let d = 0;
        for (; j < s.length; j++) { if (s[j] === '(') d++; else if (s[j] === ')') { d--; if (d === 0) { j++; break; } } }
      }
      return { base: s.slice(0, i), pseudo: s.slice(i, j), after: s.slice(j) };
    }
    i++;
  }
  return { base: s, pseudo: null, after: '' };
};

// Scans one complex selector (no pseudo-element) for state pseudo-classes.
const scan = (s) => {
  const occ = [];
  const root = { fn: '', cstart: 0, open: -1, close: s.length, args: [{ comb: false }], parent: null };
  const frames = [root];
  let i = 0;
  while (i < s.length) {
    const c = s[i];
    const top = frames[frames.length - 1];
    if (c === '\\') { i = skipEscape(s, i); continue; }
    if (c === '"' || c === "'") { i = skipString(s, i); continue; }
    if (c === '[') {
      // (v2.5) [open] is the open state of a details or dialog.
      const j = skipBracket(s, i);
      const slice = s.slice(i, j);
      if (OPEN_ATTR.test(slice)) {
        occ.push({ state: 'open', start: i, end: j, frame: top, arg: top.args[top.args.length - 1], cstart: top.cstart, depth: frames.length - 1, stack: frames.map((f) => f.fn) });
      }
      i = j;
      continue;
    }
    if (c === '(') {
      let k = i - 1;
      while (k >= 0 && /[-\w]/.test(s[k])) k--;
      const fn = s[k] === ':' ? s.slice(k + 1, i).toLowerCase() : '';
      const f = { fn, open: i, cstart: i + 1, args: [{ comb: false }], parent: top,
        parg: top.args[top.args.length - 1], pcstart: top.cstart };
      frames.push(f);
      i++;
      while (i < s.length && CSS_WS.test(s[i])) i++;
      f.cstart = i;
      continue;
    }
    if (c === ')') {
      if (frames.length > 1) { const f = frames.pop(); f.close = i; }
      i++;
      continue;
    }
    if (c === ',') {
      top.args.push({ comb: false });
      i++;
      while (i < s.length && CSS_WS.test(s[i])) i++;
      top.cstart = i;
      continue;
    }
    if (CSS_COMB.test(c)) {
      let j = i, real = false;
      while (j < s.length && CSS_COMB.test(s[j])) { if (!CSS_WS.test(s[j])) real = true; j++; }
      const atStart = i <= top.cstart;
      const atEnd = j >= s.length || s[j] === ',' || s[j] === ')';
      if (!atEnd && (!atStart || real)) top.args[top.args.length - 1].comb = true;
      if (!atEnd) top.cstart = j;
      i = j;
      continue;
    }
    if (c === ':') {
      if (s[i + 1] === ':') { i += 2; continue; }
      const m = STATE_AT.exec(s.slice(i));
      if (m) {
        occ.push({ state: m[1].toLowerCase(), start: i, end: i + m[0].length, frame: top,
          arg: top.args[top.args.length - 1], cstart: top.cstart, depth: frames.length - 1,
          stack: frames.map((f) => f.fn) });
        i += m[0].length;
        continue;
      }
    }
    i++;
  }
  return occ;
};

// Replaces each state occurrence inside [from, to) of s, by what fn says.
const replaceOcc = (s, occ, from, to, fn) => {
  let out = s.slice(from, to);
  const inside = occ.filter((o) => o.start >= from && o.end <= to).sort((a, b) => b.start - a.start);
  for (const o of inside) out = out.slice(0, o.start - from) + fn(o) + out.slice(o.end - from);
  return out;
};

const ANALYSE_CACHE = new Map<string, Analysed | null>();
const ANALYSE_CACHE_MAX = 20000;

// A complex selector part, analysed: the host compound of each state, the
// marker selector that emulates states with attributes, and the relaxed
// selector that matches every element the part could style.
const analysePart = (part) => {
  const cached = ANALYSE_CACHE.get(part);
  if (cached !== undefined) return cached;
  const res = analysePartUncached(part);
  if (ANALYSE_CACHE.size >= ANALYSE_CACHE_MAX) ANALYSE_CACHE.clear();
  ANALYSE_CACHE.set(part, res);
  return res;
};

const hasSiblingCombinator = (s) => {
  let i = 0;
  while (i < s.length) {
    const c = s[i];
    if (c === '\\') { i = skipEscape(s, i); continue; }
    if (c === '"' || c === "'") { i = skipString(s, i); continue; }
    if (c === '[') { i = skipBracket(s, i); continue; }
    if (c === '+' || c === '~') return true;
    i++;
  }
  return false;
};

const analysePartUncached = (part) => {
  const pe = pseudoElement(part);
  // (v2.2) a state on a UA pseudo-element (::-webkit-calendar-picker-indicator:hover) is left out: controls become
  // Flutter controls
  // (v2.5) a state on a control's part (::file-selector-button:hover, ::-webkit-slider-thumb:active) is the control's:
  // the resolver forces it on the control and its parts
  if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, '')) && UA_PART.test(pe.pseudo || '')) {
    const a = analysePart(pe.base + pe.after);
    if (a && !a.ua && !a.unsupported) return { ...a, part, pseudo: pe.pseudo };
    return a;
  }
  if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, '')) && /::-(webkit|moz|ms)-/i.test(part)) return { part, ua: true };
  if (pe.after && STATE_AT.test(pe.after.replace(/^[^:]*/, ''))) return { part, unsupported: 'state on a pseudo-element' };
  if (pe.after.trim()) return { part, unsupported: 'text after a pseudo-element' };
  const base = pe.base.trim();
  const occ = scan(base);
  if (!occ.length) return null;
  const neg = (o) => o.stack.includes('not');
  const hosts = occ.map((o) => {
    let st = o.cstart, en = compoundEnd(base, o.end), frame = o.frame, arg = o.arg;
    while (frame.parent && MERGE_FN.has(frame.fn) && !arg.comb) {
      st = frame.pcstart;
      en = compoundEnd(base, frame.close + 1);
      arg = frame.parg;
      frame = frame.parent;
    }
    const text = replaceOcc(base, occ, st, en, (x) => (neg(x) ? '[data-h2never]' : ':is(*)')) || '*';
    const self = !frame.parent && en >= base.length;
    const afterHost = base.slice(en);
    const hasSibling = !self && hasSiblingCombinator(afterHost);
    return { state: o.state, host: text, self, negated: neg(o), inHas: o.stack.includes('has'), hasSibling };
  });
  const relaxed = replaceOcc(base, occ, 0, base.length, (o) => (neg(o) ? '[data-h2never]' : ':is(*)')) || '*';
  return { part, base, pseudo: pe.pseudo, relaxed, occ: hosts };
};

export { splitTop, analysePart };
