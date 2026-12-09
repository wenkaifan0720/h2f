// Counter styles (CSS Counter Styles 3) as Blink generates them: the predefined styles of ua-counter-styles.css (Blink's
// own rule text), and the algorithms of third_party/blink/renderer/core/css/counter_style.cc at 156.0.8078.4, ported.
import { readFileSync } from "node:fs";
import { dirname, resolve as resolvePath } from "node:path";
import { fileURLToPath } from "node:url";

/** CounterStyle's limit on a representation's length (kCounterLengthLimit) */
const LENGTH_LIMIT = 120;
const ch = (...cps: number[]) => String.fromCodePoint(...cps);

type Tok = { t: "str" | "word" | "comma"; v: string };
/** a CSS escape: up to six hex digits and one whitespace after them, or the next character */
function unescape(s: string, i: number): [string, number] {
  const m = /^[0-9a-fA-F]{1,6}/.exec(s.slice(i + 1, i + 7));
  if (m) {
    let j = i + 1 + m[0].length;
    if (/\s/.test(s[j] ?? "")) j++;
    const cp = parseInt(m[0], 16);
    return [cp === 0 || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) ? ch(0xfffd) : ch(cp), j];
  }
  return [s[i + 1] ?? "", i + 2];
}
function tokens(s: string): Tok[] {
  const out: Tok[] = [];
  let i = 0;
  while (i < s.length) {
    const c = s[i]!;
    if (/\s/.test(c)) { i++; continue; }
    if (c === ",") { out.push({ t: "comma", v: "," }); i++; continue; }
    if (c === '"' || c === "'") {
      let v = "";
      i++;
      while (i < s.length && s[i] !== c) { if (s[i] === "\\") { const [x, j] = unescape(s, i); v += x; i = j; } else v += s[i++]; }
      i++;
      out.push({ t: "str", v });
      continue;
    }
    let v = "";
    while (i < s.length && !/[\s,"']/.test(s[i]!)) { if (s[i] === "\\") { const [x, j] = unescape(s, i); v += x; i = j; } else v += s[i++]; }
    out.push({ t: "word", v });
  }
  return out;
}

type Rule = Map<string, Tok[]>;
export type CounterStyle = {
  name: string;
  system: string;
  first: number;
  symbols: string[];
  weights: number[];
  negative: [string, string];
  pad: [number, string];
  range: [number, number][] | null;
  prefix: string;
  suffix: string;
  fallback: string;
};

const PATH = resolvePath(dirname(fileURLToPath(import.meta.url)), "ua-counter-styles.css");
let rules: Map<string, Rule> | null = null;
function uaRules(): Map<string, Rule> {
  if (rules) return rules;
  rules = new Map();
  const text = readFileSync(PATH, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");
  for (const m of text.matchAll(/@counter-style\s+([\w-]+)\s*\{([^}]*)\}/g)) {
    const r: Rule = new Map();
    // descriptors end at a semicolon outside a string
    let cur = "", q: string | null = null;
    const flush = () => { const k = cur.indexOf(":"); if (k > 0) r.set(cur.slice(0, k).trim().toLowerCase(), tokens(cur.slice(k + 1))); cur = ""; };
    for (let i = 0; i < m[2]!.length; i++) {
      const c = m[2]![i]!;
      if (q) { cur += c; if (c === "\\") cur += m[2]![++i] ?? ""; else if (c === q) q = null; }
      else if (c === '"' || c === "'") { q = c; cur += c; }
      else if (c === ";") flush();
      else cur += c;
    }
    flush();
    rules.set(m[1]!, r);
  }
  return rules;
}

const resolved = new Map<string, CounterStyle | null>();
/** the predefined counter style of that name, with its extends resolved (CounterStyle::ResolveExtends) */
export function counterStyle(name: string, seen: Set<string> = new Set()): CounterStyle | null {
  if (resolved.has(name)) return resolved.get(name)!;
  const r = uaRules().get(name);
  if (!r || seen.has(name)) return null;
  seen.add(name);
  const sys = r.get("system") ?? [{ t: "word", v: "symbolic" }];
  const symbolsOf = (ts: Tok[]) => ts.filter((t) => t.t !== "comma").map((t) => t.v);
  let cs: CounterStyle = { name, system: sys[0]!.v.replace(/^-internal-/, ""), first: 1, symbols: [], weights: [], negative: ["-", ""], pad: [0, ""], range: null, prefix: "", suffix: ". ", fallback: "decimal" };
  if (cs.system === "fixed" && sys[1]) cs.first = parseInt(sys[1].v);
  if (cs.system === "extends") {
    const base = counterStyle(sys[1]?.v ?? "decimal", seen) ?? counterStyle("decimal")!;
    cs = { ...base, name };
  }
  if (r.has("symbols")) cs.symbols = symbolsOf(r.get("symbols")!);
  if (r.has("additive-symbols")) {
    cs.symbols = []; cs.weights = [];
    let pair: Tok[] = [];
    for (const t of [...r.get("additive-symbols")!, { t: "comma", v: "," } as Tok]) {
      if (t.t !== "comma") { pair.push(t); continue; }
      if (pair.length === 2) { cs.weights.push(parseInt(pair[0]!.v)); cs.symbols.push(pair[1]!.v); }
      pair = [];
    }
  }
  if (r.has("negative")) { const s = symbolsOf(r.get("negative")!); cs.negative = [s[0] ?? "", s[1] ?? ""]; }
  if (r.has("pad")) { const s = symbolsOf(r.get("pad")!); cs.pad = [parseInt(s[0]!), s[1] ?? ""]; }
  if (r.has("range")) {
    const ts = r.get("range")!;
    if (ts.length === 1 && ts[0]!.v === "auto") cs.range = null;
    else {
      cs.range = [];
      const words = ts.filter((t) => t.t !== "comma").map((t) => t.v);
      for (let i = 0; i + 1 < words.length; i += 2) cs.range.push([words[i] === "infinite" ? -Infinity : parseInt(words[i]!), words[i + 1] === "infinite" ? Infinity : parseInt(words[i + 1]!)]);
    }
  }
  if (r.has("prefix")) cs.prefix = symbolsOf(r.get("prefix")!)[0] ?? "";
  if (r.has("suffix")) cs.suffix = symbolsOf(r.get("suffix")!)[0] ?? "";
  if (r.has("fallback")) cs.fallback = r.get("fallback")![0]!.v;
  resolved.set(name, cs);
  return cs;
}

const CJK = new Set(["simp-chinese-informal", "simp-chinese-formal", "trad-chinese-informal", "trad-chinese-formal", "korean-hangul-formal", "korean-hanja-informal", "korean-hanja-formal"]);
function rangeContains(cs: CounterStyle, v: number): boolean {
  if (cs.range) return cs.range.some(([a, b]) => v >= a && v <= b);
  switch (cs.system) {
    case "cyclic": case "numeric": case "fixed": return true;
    case "symbolic": case "alphabetic": case "ethiopic-numeric": return v >= 1;
    case "additive": return v >= 0;
    case "hebrew": return v >= 0 && v <= 999999;
    case "lower-armenian": case "upper-armenian": return v >= 1 && v <= 99999999;
    default: return CJK.has(cs.system);
  }
}
const needsNegative = (cs: CounterStyle, v: number) => v < 0 && cs.system !== "cyclic" && cs.system !== "fixed";

function indexes(cs: CounterStyle, v: number, abs: number): number[] | null {
  const n = cs.symbols.length;
  if (!n) return null;
  switch (cs.system) {
    case "cyclic": { let x = v % n; x -= 1; if (x < 0) x += n; return [x]; }
    case "fixed": return v < cs.first || v - cs.first >= n ? null : [v - cs.first];
    case "symbolic": { if (!abs) return null; const reps = Math.floor((abs + n - 1) / n); return reps > LENGTH_LIMIT ? null : Array(reps).fill((abs - 1) % n); }
    case "alphabetic": { if (!abs || n < 2) return null; const out: number[] = []; let x = abs; while (x) { x -= 1; out.push(x % n); x = Math.floor(x / n); } return out.reverse(); }
    case "numeric": { if (n < 2) return null; if (!abs) return [0]; const out: number[] = []; let x = abs; while (x) { out.push(x % n); x = Math.floor(x / n); } return out.reverse(); }
    case "additive": {
      const w = cs.weights;
      if (!abs) return w[w.length - 1] === 0 ? [w.length - 1] : null;
      const out: number[] = [];
      let x = abs;
      for (let i = 0; x && i < w.length && w[i]; i++) {
        const reps = Math.floor(x / w[i]!);
        if (reps) { if (out.length + reps > LENGTH_LIMIT) return null; for (let k = 0; k < reps; k++) out.push(i); }
        x %= w[i]!;
      }
      return x ? null : out;
    }
  }
  return null;
}

// CJKIdeoGraphicAlgorithm: the table holds the language, three group markers (two code units each), three digit
// markers and ten digits
const CHINESE = 1, KOREAN = 2;
function cjk(number: number, table: number[], formal: boolean): string {
  const DIGIT0 = 10, SECOND_GROUP = 1, THIRD_GROUP = 3, FOURTH_GROUP = 5, SECOND_DIGIT = 7, THIRD_DIGIT = 8, FOURTH_DIGIT = 9;
  const lang = table[0];
  if (number === 0) return ch(table[DIGIT0]!);
  const G = 9;
  const buf: number[] = Array(4 * G).fill(0);
  for (let i = 0; i < 4; i++) {
    const gv = number % 10000;
    number = Math.floor(number / 10000);
    const o = (3 - i) * G;
    if (gv && i) { buf[o + 8] = SECOND_GROUP + i; buf[o + 7] = SECOND_GROUP - 1 + i; }
    let dv = gv % 10;
    let trailingZero = lang === CHINESE && !dv;
    if (dv) { const dropOne = lang === KOREAN && !formal && dv === 1 && i > 0; if (!dropOne) buf[o + 6] = DIGIT0 + (gv % 10); }
    if (number !== 0 || gv > 9) {
      dv = Math.floor(gv / 10) % 10;
      const dropOne = lang === KOREAN && !formal && dv === 1;
      if ((dv && !dropOne) || (!dv && !trailingZero)) buf[o + 4] = DIGIT0 + dv;
      trailingZero = trailingZero && !dv;
      if (dv) buf[o + 5] = SECOND_DIGIT;
    }
    if (number !== 0 || gv > 99) {
      dv = Math.floor(gv / 100) % 10;
      const dropOne = lang === KOREAN && !formal && dv === 1;
      if ((dv && !dropOne) || (!dv && !trailingZero)) buf[o + 2] = DIGIT0 + dv;
      trailingZero = trailingZero && !dv;
      if (dv) buf[o + 3] = THIRD_DIGIT;
    }
    if (number !== 0 || gv > 999) {
      dv = Math.floor(gv / 1000);
      const dropOne = lang === KOREAN && !formal && dv === 1;
      if ((dv && !dropOne) || (!dv && !trailingZero)) buf[o + 0] = DIGIT0 + dv;
      if (dv) buf[o + 1] = FOURTH_DIGIT;
    }
    if (trailingZero && i > 0) { buf[o + 6] = buf[o + 7]!; buf[o + 7] = buf[o + 8]!; buf[o + 8] = DIGIT0; }
    // the tens digit is dropped, its marker kept, in a group under 20
    if (lang === CHINESE && !formal && gv < 20) buf[o + 4] = 0;
    if (number === 0) break;
  }
  const out: number[] = [];
  let last = 0;
  for (const a of buf) {
    if (!a) continue;
    if (a !== DIGIT0 || (lang === CHINESE && last !== DIGIT0)) {
      const c = table[a]!;
      if (c) { out.push(c); if (lang === KOREAN && (a === SECOND_GROUP || a === THIRD_GROUP || a === FOURTH_GROUP)) out.push(0x20); }
    }
    last = a;
  }
  if ((lang === CHINESE && last === DIGIT0) || out[out.length - 1] === 0x20) out.pop();
  return ch(...out);
}
const CJK_TABLES: Record<string, [number[], boolean]> = {
  "simp-chinese-informal": [[CHINESE, 0x4e07, 0, 0x4ebf, 0, 0x4e07, 0x4ebf, 0x5341, 0x767e, 0x5343, 0x96f6, 0x4e00, 0x4e8c, 0x4e09, 0x56db, 0x4e94, 0x516d, 0x4e03, 0x516b, 0x4e5d, 0], false],
  "simp-chinese-formal": [[CHINESE, 0x4e07, 0, 0x4ebf, 0, 0x4e07, 0x4ebf, 0x62fe, 0x4f70, 0x4edf, 0x96f6, 0x58f9, 0x8d30, 0x53c1, 0x8086, 0x4f0d, 0x9646, 0x67d2, 0x634c, 0x7396, 0], true],
  "trad-chinese-informal": [[CHINESE, 0x842c, 0, 0x5104, 0, 0x5146, 0, 0x5341, 0x767e, 0x5343, 0x96f6, 0x4e00, 0x4e8c, 0x4e09, 0x56db, 0x4e94, 0x516d, 0x4e03, 0x516b, 0x4e5d, 0], false],
  "trad-chinese-formal": [[CHINESE, 0x842c, 0, 0x5104, 0, 0x5146, 0, 0x62fe, 0x4f70, 0x4edf, 0x96f6, 0x58f9, 0x8cb3, 0x53c3, 0x8086, 0x4f0d, 0x9678, 0x67d2, 0x634c, 0x7396, 0], true],
  "korean-hangul-formal": [[KOREAN, 0xb9cc, 0, 0xc5b5, 0, 0xc870, 0, 0xc2ed, 0xbc31, 0xcc9c, 0xc601, 0xc77c, 0xc774, 0xc0bc, 0xc0ac, 0xc624, 0xc721, 0xce60, 0xd314, 0xad6c, 0], true],
  "korean-hanja-informal": [[KOREAN, 0x842c, 0, 0x5104, 0, 0x5146, 0, 0x5341, 0x767e, 0x5343, 0x96f6, 0x4e00, 0x4e8c, 0x4e09, 0x56db, 0x4e94, 0x516d, 0x4e03, 0x516b, 0x4e5d, 0], false],
  "korean-hanja-formal": [[KOREAN, 0x842c, 0, 0x5104, 0, 0x5146, 0, 0x62fe, 0x767e, 0x4edf, 0x96f6, 0x58f9, 0x8cb3, 0x53c3, 0x56db, 0x4e94, 0x516d, 0x4e03, 0x516b, 0x4e5d, 0], true],
};

function hebrewUnder1000(n: number): string {
  let s = "";
  for (let i = 0; i < Math.floor(n / 400); i++) s += ch(1511 + 3);
  n %= 400;
  if (Math.floor(n / 100)) s += ch(1511 + Math.floor(n / 100) - 1);
  n %= 100;
  if (n === 15 || n === 16) return s + ch(1487 + 9) + ch(1487 + n - 9);
  const tens = Math.floor(n / 10);
  if (tens) s += ch([1497, 1499, 1500, 1502, 1504, 1505, 1506, 1508, 1510][tens - 1]!);
  if (n % 10) s += ch(1487 + (n % 10));
  return s;
}
function hebrew(n: number): string | null {
  if (n > 999999) return null;
  if (n === 0) return ch(0x05d0, 0x05e4, 0x05e1);
  if (n <= 999) return hebrewUnder1000(n);
  return hebrewUnder1000(Math.floor(n / 1000)) + ch(0x05f3) + hebrewUnder1000(n % 1000);
}
function armenianUnder10000(n: number, upper: boolean, circumflex: boolean): string {
  const lo = upper ? 0 : 0x30, c = circumflex ? ch(0x0302) : "";
  let s = "";
  const th = Math.floor(n / 1000);
  if (th) s += (th === 7 ? ch(0x0552 + lo) : ch(0x054c - 1 + lo + th)) + c;
  const h = Math.floor(n / 100) % 10;
  if (h) s += ch(0x0543 - 1 + lo + h) + c;
  const t = Math.floor(n / 10) % 10;
  if (t) s += ch(0x053a - 1 + lo + t) + c;
  if (n % 10) s += ch(0x0531 - 1 + lo + (n % 10)) + c;
  return s;
}
function armenian(n: number, upper: boolean): string | null {
  if (!n || n > 99999999) return null;
  return armenianUnder10000(Math.floor(n / 10000), upper, true) + armenianUnder10000(n % 10000, upper, false);
}
function ethiopic(value: number): string | null {
  const units = [0x1369, 0x136a, 0x136b, 0x136c, 0x136d, 0x136e, 0x136f, 0x1370, 0x1371];
  const tens = [0x1372, 0x1373, 0x1374, 0x1375, 0x1376, 0x1377, 0x1378, 0x1379, 0x137a];
  if (!value) return null;
  if (value < 10) return ch(units[value - 1]!);
  const out: number[] = [];
  for (let odd = false; value; odd = !odd) {
    const gv = value % 100;
    value = Math.floor(value / 100);
    if (!odd) out.push(0x137c);
    else if (gv) out.push(0x137b);
    const most = !value;
    const remove = !gv || (gv === 1 && most) || (gv === 1 && odd);
    if (!remove) { if (gv % 10) out.push(units[(gv % 10) - 1]!); if (Math.floor(gv / 10)) out.push(tens[Math.floor(gv / 10) - 1]!); }
  }
  out.reverse();
  out.pop();
  return ch(...out);
}

function initial(cs: CounterStyle, v: number): string | null {
  if (!rangeContains(cs, v)) return null;
  const abs = Math.abs(v);
  switch (cs.system) {
    case "hebrew": return hebrew(abs);
    case "lower-armenian": return armenian(abs, false);
    case "upper-armenian": return armenian(abs, true);
    case "ethiopic-numeric": return ethiopic(abs);
  }
  if (CJK_TABLES[cs.system]) { const [t, formal] = CJK_TABLES[cs.system]!; return cjk(abs, t, formal); }
  const ix = indexes(cs, v, abs);
  return ix && ix.length ? ix.map((i) => cs.symbols[i]).join("") : null;
}

const graphemes = (s: string) => [...new Intl.Segmenter("und", { granularity: "grapheme" }).segment(s)].length;
/** CounterStyle::GenerateRepresentation: the value in the style, padded and signed; out of its range, its fallback's */
export function representation(cs: CounterStyle, v: number, inFallback: Set<string> = new Set()): string {
  const fallback = () => {
    const f = inFallback.has(cs.name) ? null : counterStyle(cs.fallback);
    if (!f || inFallback.has(f.name)) return representation(counterStyle("decimal")!, v, new Set(["decimal"]));
    return representation(f, v, new Set([...inFallback, cs.name]));
  };
  if (cs.pad[0] > LENGTH_LIMIT) return fallback();
  const init = initial(cs, v);
  if (init === null) return fallback();
  const neg = needsNegative(cs, v);
  const len = graphemes(init) + (neg ? graphemes(cs.negative[0]) + graphemes(cs.negative[1]) : 0);
  const copies = cs.pad[0] > len ? cs.pad[0] - len : 0;
  return (neg ? cs.negative[0] : "") + cs.pad[1].repeat(copies) + init + (neg ? cs.negative[1] : "");
}

/** A marker's text for a list-style-type that names a counter style: prefix, representation, suffix (ListMarker); null
 * for a name with no predefined style */
export function markerText(name: string, value: number): string | null {
  const cs = counterStyle(name);
  if (!cs) return null;
  return cs.prefix + representation(cs, value) + cs.suffix;
}
