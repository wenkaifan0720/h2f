// (step 4) FORMAT states: token-native selector state analyser built directly
// on css-what ASTs (shared with selectors.ts). Determines which compound holds
// each state pseudo-class (its host), nesting (:is/:where/:not/:has), sibling
// combinators, pseudo-elements, and the relaxed selector tree.
import { parse as cssWhatParse, type Selector } from "css-what";
import { isCombinator, stringifySel } from "./selectors.ts";
import { splitTop } from "./sheets.ts";

export const ORDER = [
  "hover", "focus", "focus-visible", "focus-within", "active", "checked",
  "disabled", "placeholder-shown", "open", "modal", "popover-open",
  "target", "target-within", "indeterminate", "user-invalid",
];

const STATE_NAMES = new Set([
  "hover", "focus-visible", "focus-within", "focus", "active", "checked",
  "disabled", "enabled", "placeholder-shown", "popover-open", "open",
  "modal", "target-within", "target", "indeterminate", "user-invalid",
]);

const UA_PART = /^::(file-selector-button|-webkit-file-upload-button|-webkit-slider-runnable-track|-webkit-slider-thumb|-webkit-progress-bar|-webkit-progress-value|-webkit-meter-bar|-webkit-meter-optimum-value|-webkit-meter-suboptimum-value|-webkit-meter-even-less-good-value|-webkit-color-swatch|-webkit-calendar-picker-indicator|-webkit-search-cancel-button)$/i;

/** A selector the scan looks at: one with a pure-CSS state pseudo-class or [open]. */
export const HAS_STATE = /:(hover|focus|active|checked|disabled|enabled|placeholder-shown|open|modal|popover-open|target|indeterminate|user-invalid)|\[\s*open\s*\]/i;

export type Occ = {
  state: string;
  host: string;
  hostTokens: Selector[];
  hostGeneric: boolean;
  self: boolean;
  negated: boolean;
  inHas: boolean;
  hasSibling: boolean;
};

export type Analysed = {
  part: string;
  base?: string;
  pseudo?: string | null;
  relaxed?: string;
  relaxedTokens?: Selector[];
  occ?: Occ[];
  ua?: boolean;
  unsupported?: string;
};

const MERGE_FN = new Set(["is", "where", "not", "matches", "-webkit-any", "any"]);
const UNIVERSAL: Selector = { type: "universal", namespace: null } as Selector;
const MATCH_NONE: Selector = {
  type: "pseudo",
  name: "not",
  data: [[UNIVERSAL]],
} as Selector;
const MATCH_ALL: Selector = {
  type: "pseudo",
  name: "is",
  data: [[UNIVERSAL]],
} as Selector;

function stateNameOf(t: Selector): string | null {
  if (t.type === "pseudo" && t.data === null) {
    const lower = t.name.toLowerCase();
    if (STATE_NAMES.has(lower)) return lower;
  }
  if (t.type === "attribute" && t.action === "exists" && !t.namespace && t.name.toLowerCase() === "open") {
    return "open";
  }
  return null;
}

/** Whether a parsed selector token sequence contains any tracked state pseudo-class or `[open]`. */
export function tokensHaveState(seq: readonly Selector[]): boolean {
  for (const t of seq) {
    if (stateNameOf(t) !== null) return true;
    if (t.type === "pseudo" && Array.isArray(t.data)) {
      for (const branch of t.data) {
        if (tokensHaveState(branch)) return true;
      }
    }
  }
  return false;
}

/** Whether a parsed selector token sequence references an attribute named [attrName] (case-insensitive). */
export function tokensHaveAttribute(seq: readonly Selector[], attrName: string): boolean {
  const target = attrName.toLowerCase();
  for (const t of seq) {
    if (t.type === "attribute" && t.name.toLowerCase() === target) return true;
    if (t.type === "pseudo" && Array.isArray(t.data)) {
      for (const branch of t.data) {
        if (tokensHaveAttribute(branch, target)) return true;
      }
    }
  }
  return false;
}

function relaxTokens(seq: readonly Selector[], inNot: boolean): Selector[] {
  const out: Selector[] = [];
  for (const t of seq) {
    if (stateNameOf(t) !== null) {
      out.push(inNot ? MATCH_NONE : MATCH_ALL);
      continue;
    }
    if (t.type === "pseudo" && Array.isArray(t.data)) {
      const nextNot = t.name.toLowerCase() === "not" ? !inNot : inNot;
      out.push({ ...t, data: t.data.map((branch) => relaxTokens(branch, nextNot)) } as Selector);
      continue;
    }
    out.push(t);
  }
  return out;
}

function isGenericHost(hostTokens: readonly Selector[]): boolean {
  for (const t of hostTokens) {
    if (t.type === "universal") continue;
    if (t.type === "tag") return false;
    if (t.type === "attribute") return false;
    if (t.type === "pseudo" && Array.isArray(t.data)) {
      if (!t.data.every((branch) => isGenericHost(branch))) return false;
    }
  }
  return true;
}

type CompoundEntry = {
  tokens: Selector[];
  afterCombinators: Selector[];
  isRightmost: boolean;
};

function splitCompounds(seq: readonly Selector[]): { compounds: CompoundEntry[]; hasComb: boolean } {
  const raw: { tokens: Selector[]; startIdx: number; endIdx: number }[] = [];
  let hasComb = false;
  let cur: Selector[] = [];
  let curStart = 0;
  for (let i = 0; i < seq.length; i++) {
    const t = seq[i]!;
    if (isCombinator(t)) {
      hasComb = true;
      if (cur.length > 0) {
        raw.push({ tokens: cur, startIdx: curStart, endIdx: i });
        cur = [];
      }
      curStart = i + 1;
    } else {
      if (cur.length === 0) curStart = i;
      cur.push(t);
    }
  }
  if (cur.length > 0) raw.push({ tokens: cur, startIdx: curStart, endIdx: seq.length });
  const compounds: CompoundEntry[] = raw.map((c, idx) => {
    const afterCombinators: Selector[] = [];
    for (let j = c.endIdx; j < seq.length; j++) {
      if (isCombinator(seq[j]!)) afterCombinators.push(seq[j]!);
    }
    return {
      tokens: c.tokens,
      afterCombinators,
      isRightmost: idx === raw.length - 1,
    };
  });
  return { compounds, hasComb };
}

type Frame = {
  fn: string;
  hasComb: boolean;
  inNot: boolean;
  inHas: boolean;
  parent: Frame | null;
  parentCompound: CompoundEntry | null;
};

function hasSiblingAfter(comp: CompoundEntry, frame: Frame): boolean {
  if (comp.afterCombinators.some((c) => c.type === "adjacent" || c.type === "sibling")) return true;
  let cur: Frame | null = frame;
  while (cur?.parent && cur.parentCompound) {
    if (cur.parentCompound.afterCombinators.some((c) => c.type === "adjacent" || c.type === "sibling")) return true;
    cur = cur.parent;
  }
  return false;
}

const ANALYSE_CACHE = new Map<string, Analysed | null>();
const ANALYSE_CACHE_MAX = 20000;

function analyseTokensUncached(tokens: readonly Selector[], part: string): Analysed | null {
  const peIdx = tokens.findIndex((t) => t.type === "pseudo-element");
  let baseTokens: readonly Selector[] = tokens;
  let pseudo: string | null = null;
  if (peIdx >= 0) {
    const pe = tokens[peIdx]!;
    const pseudoStr = stringifySel([pe]);
    const before = tokens.slice(0, peIdx);
    const after = tokens.slice(peIdx + 1);
    const afterHasState = tokensHaveState(after);
    if (afterHasState && UA_PART.test(pseudoStr)) {
      const merged = [...before, ...after];
      const inner = analyseTokens(merged, stringifySel(merged));
      if (inner && !inner.ua && !inner.unsupported) {
        return { ...inner, part, pseudo: pseudoStr };
      }
      return inner;
    }
    if (afterHasState && /^::-(webkit|moz|ms)-/i.test(pseudoStr)) return { part, ua: true };
    if (afterHasState) return { part, unsupported: "state on a pseudo-element" };
    if (after.length > 0) return { part, unsupported: "text after a pseudo-element" };
    baseTokens = before;
    pseudo = pseudoStr;
  }

  if (!tokensHaveState(baseTokens)) return null;

  const occ: Occ[] = [];
  const walk = (seq: readonly Selector[], frame: Frame) => {
    const { compounds, hasComb } = splitCompounds(seq);
    const seqFrame: Frame = { ...frame, hasComb };
    for (const comp of compounds) {
      for (const t of comp.tokens) {
        const st = stateNameOf(t);
        if (st !== null) {
          let hostComp = comp;
          let hostFrame = seqFrame;
          while (hostFrame.parent && hostFrame.parentCompound && MERGE_FN.has(hostFrame.fn) && !hostFrame.hasComb) {
            // Do not widen a concrete negated compound (e.g. `.card:has(:not(.dot:hover))`)
            // into a bare `:not(...)` wrapper that has no own outer tokens and cannot merge further.
            if (
              hostFrame.fn === "not" &&
              hostFrame.parentCompound.tokens.length === 1 &&
              (!hostFrame.parent.parent || !MERGE_FN.has(hostFrame.parent.fn) || hostFrame.parent.hasComb) &&
              !isGenericHost(relaxTokens(hostComp.tokens, false))
            ) {
              break;
            }
            hostComp = hostFrame.parentCompound;
            hostFrame = hostFrame.parent;
          }
          // Host discovery queries for positive candidate owner elements, so evaluate the
          // detached host compound starting from positive polarity (inNot = false).
          const rawHost = relaxTokens(hostComp.tokens, false);
          const hostTokens = rawHost.length > 0 ? rawHost : [UNIVERSAL];
          const self = hostFrame.parent === null && hostComp.isRightmost;
          const hasSibling = !self && hasSiblingAfter(hostComp, hostFrame);
          occ.push({
            state: st,
            host: stringifySel(hostTokens),
            hostTokens,
            hostGeneric: isGenericHost(hostTokens),
            self,
            negated: seqFrame.inNot,
            inHas: seqFrame.inHas,
            hasSibling,
          });
          continue;
        }
        if (t.type === "pseudo" && Array.isArray(t.data)) {
          const fn = t.name.toLowerCase();
          const childBase: Frame = {
            fn,
            hasComb: false,
            inNot: fn === "not" ? !seqFrame.inNot : seqFrame.inNot,
            inHas: seqFrame.inHas || fn === "has",
            parent: seqFrame,
            parentCompound: comp,
          };
          for (const branch of t.data) walk(branch, childBase);
        }
      }
    }
  };

  walk(baseTokens, { fn: "", hasComb: false, inNot: false, inHas: false, parent: null, parentCompound: null });
  if (occ.length === 0) return null;

  const rawRelaxed = relaxTokens(baseTokens, false);
  const relaxedTokens = rawRelaxed.length > 0 ? rawRelaxed : [UNIVERSAL];
  return {
    part,
    base: stringifySel([...baseTokens]),
    pseudo,
    relaxed: stringifySel(relaxedTokens),
    relaxedTokens,
    occ,
  };
}

/** Token-native selector state analysis from a pre-parsed `css-what` `Selector[]`. */
export function analyseTokens(tokens: readonly Selector[], part?: string): Analysed | null {
  const key = part ?? stringifySel([...tokens]);
  const cached = ANALYSE_CACHE.get(key);
  if (cached !== undefined) return cached;
  const res = analyseTokensUncached(tokens, key);
  if (ANALYSE_CACHE.size >= ANALYSE_CACHE_MAX) ANALYSE_CACHE.clear();
  ANALYSE_CACHE.set(key, res);
  return res;
}

/** Analyses a single complex selector string using css-what's single parser. */
export function analysePart(part: string): Analysed | null {
  const cached = ANALYSE_CACHE.get(part);
  if (cached !== undefined) return cached;
  let list: Selector[][];
  try {
    list = cssWhatParse(part);
  } catch {
    return null;
  }
  const tokens = list.length === 1 ? list[0]! : null;
  const res = tokens ? analyseTokensUncached(tokens, part) : null;
  if (ANALYSE_CACHE.size >= ANALYSE_CACHE_MAX) ANALYSE_CACHE.clear();
  ANALYSE_CACHE.set(part, res);
  return res;
}

export { splitTop };
