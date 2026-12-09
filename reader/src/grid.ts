// The grid track grammars Chrome checks at parse time (CSS Grid 2): a declaration that fails them is dropped. The
// repeat() count is not bounded here: Chrome keeps any <integer [1,∞]> and clamps the track count only at layout.
//   <track-list>      = [ <line-names>? [ <track-size> | <track-repeat> ] ]+ <line-names>?
//   <auto-track-list> = [ <line-names>? [ <fixed-size> | <fixed-repeat> ] ]* <line-names>? <auto-repeat>
//                       [ <line-names>? [ <fixed-size> | <fixed-repeat> ] ]* <line-names>?
//   <track-size>  = <track-breadth> | minmax( <inflexible-breadth> , <track-breadth> ) | fit-content( <length-percentage> )
//   <fixed-size>  = <fixed-breadth> | minmax( <fixed-breadth> , <track-breadth> ) | minmax( <inflexible-breadth> , <fixed-breadth> )
//   <track-repeat> = repeat( <integer [1,∞]> , [ <line-names>? <track-size> ]+ <line-names>? )
//   <auto-repeat>  = repeat( [ auto-fill | auto-fit ] , [ <line-names>? <fixed-size> ]+ <line-names>? )
//   <fixed-repeat> = repeat( <integer [1,∞]> , [ <line-names>? <fixed-size> ]+ <line-names>? )
import type { Tok } from "./values.ts";

const LENGTH_UNITS = new Set(["px", "em", "rem", "ex", "rex", "ch", "rch", "ic", "ric", "cap", "rcap", "lh", "rlh", "vw", "vh", "vi", "vb", "vmin", "vmax",
  "svw", "svh", "svi", "svb", "svmin", "svmax", "lvw", "lvh", "lvi", "lvb", "lvmin", "lvmax", "dvw", "dvh", "dvi", "dvb", "dvmin", "dvmax",
  "cqw", "cqh", "cqi", "cqb", "cqmin", "cqmax", "cm", "mm", "q", "in", "pt", "pc"]);
const MATH = /^(calc|min|max|clamp|round|mod|rem|abs|sign|-webkit-calc)$/i;
const NOT_LINE_NAME = /^(span|auto|initial|inherit|unset|revert|revert-layer|default)$/i;

const word = (t: Tok | undefined, w: RegExp) => t?.t === "ident" && w.test(t.v);
/** <length-percentage [0,∞]>; a math function is taken as one (its sign is known only when it is computed) */
function lengthPercentage(t: Tok | undefined): boolean {
  if (!t) return false;
  if (t.t === "fn") return MATH.test(t.name);
  if (t.t !== "num" || t.n < 0) return false;
  return t.unit === "%" || LENGTH_UNITS.has(t.unit.toLowerCase()) || (t.unit === "" && t.n === 0);
}
const flex = (t: Tok | undefined) => t?.t === "num" && t.unit.toLowerCase() === "fr" && t.n >= 0;
const inflexible = (t: Tok | undefined) => lengthPercentage(t) || word(t, /^(min-content|max-content|auto)$/i);
const trackBreadth = (t: Tok | undefined) => inflexible(t) || flex(t);
const solid = (args: Tok[]) => args.filter((a) => a.t !== "ws");
/** the two arguments of minmax(a, b), each one value */
function minmaxArgs(t: Tok): [Tok, Tok] | null {
  if (t.t !== "fn" || t.name.toLowerCase() !== "minmax") return null;
  const a = solid(t.args);
  return a.length === 3 && a[1]!.t === "comma" ? [a[0]!, a[2]!] : null;
}
function trackSize(t: Tok): boolean {
  if (trackBreadth(t)) return true;
  const mm = minmaxArgs(t);
  if (mm) return inflexible(mm[0]) && trackBreadth(mm[1]);
  if (t.t === "fn" && t.name.toLowerCase() === "fit-content") { const a = solid(t.args); return a.length === 1 && lengthPercentage(a[0]); }
  return false;
}
function fixedSize(t: Tok): boolean {
  if (lengthPercentage(t)) return true;
  const mm = minmaxArgs(t);
  return !!mm && ((lengthPercentage(mm[0]) && trackBreadth(mm[1])) || (inflexible(mm[0]) && lengthPercentage(mm[1])));
}

type Item = { kind: "names" } | { kind: "size"; fixed: boolean } | { kind: "repeat"; fixed: boolean } | { kind: "auto" };
/** the values of a list, line names ([a b]) grouped; null when a bracket is unbalanced or holds something else */
function items(ps: Tok[], inRepeat: boolean): Item[] | null {
  const out: Item[] = [];
  for (let i = 0; i < ps.length; i++) {
    const t = ps[i]!;
    if (t.t === "delim" && t.v === "[") {
      let j = i + 1;
      while (j < ps.length && ps[j]!.t === "ident" && !NOT_LINE_NAME.test((ps[j] as any).v)) j++;
      if (!(ps[j]?.t === "delim" && (ps[j] as any).v === "]")) return null;
      out.push({ kind: "names" });
      i = j;
      continue;
    }
    if (t.t === "fn" && t.name.toLowerCase() === "repeat") {
      if (inRepeat) return null;
      const a = solid(t.args);
      const comma = a.findIndex((x) => x.t === "comma");
      if (comma !== 1) return null;
      const count = a[0]!;
      const inner = items(a.slice(2), true);
      if (!inner || !wellFormed(inner) || !inner.some((x) => x.kind === "size")) return null;
      const fixed = inner.every((x) => x.kind !== "size" || x.fixed);
      if (word(count, /^(auto-fill|auto-fit)$/i)) { if (!fixed) return null; out.push({ kind: "auto" }); continue; }
      if (!(count.t === "num" && count.unit === "" && /^[+]?\d+$/.test(count.raw) && count.n >= 1)) return null;
      out.push({ kind: "repeat", fixed });
      continue;
    }
    if (!trackSize(t)) return null;
    out.push({ kind: "size", fixed: fixedSize(t) });
  }
  return out;
}
/** line names never two in a row */
const wellFormed = (xs: Item[]) => xs.every((x, i) => !(x.kind === "names" && xs[i + 1]?.kind === "names"));

/** grid-template-columns / grid-template-rows: none, a track list, an auto track list (subgrid and masonry are kept) */
export function validTemplateTracks(ps: Tok[]): boolean {
  if (ps.length === 1 && word(ps[0], /^(none|masonry)$/i)) return true;
  if (word(ps[0], /^subgrid$/i)) return true;
  const xs = items(ps, false);
  if (!xs || !wellFormed(xs)) return false;
  const autos = xs.filter((x) => x.kind === "auto").length;
  if (autos > 1) return false;
  if (autos === 1) return xs.every((x) => x.kind === "names" || x.kind === "auto" || x.fixed);
  return xs.some((x) => x.kind !== "names");
}
/** grid-auto-columns / grid-auto-rows: <track-size>+ */
export const validAutoTracks = (ps: Tok[]): boolean => ps.length > 0 && ps.every(trackSize);
/** a value with var(), env() or attr() is checked when it is substituted, not here */
export function substituted(toks: Tok[]): boolean {
  return toks.some((t) => t.t === "fn" && (/^(var|env|attr)$/i.test(t.name) || substituted(t.args)));
}

/** the names in line-name brackets, marked so their case is kept as written (Chrome keeps "[A]"; keywords around them
 * are lower-cased) */
export function markLineNames(toks: Tok[]): Tok[] {
  let open = false;
  return toks.map((t) => {
    if (t.t === "delim" && t.v === "[") open = true;
    else if (t.t === "delim" && t.v === "]") open = false;
    else if (t.t === "ident" && open) return { ...t, keep: true } as Tok;
    else if (t.t === "fn") return { ...t, args: markLineNames(t.args) };
    return t;
  });
}
