// Component values: a small CSS tokenizer and Chrome's serialisation of specified values (what CSSOM's
// getPropertyValue gives for a declaration as written), so the reader's longhands read as the Chrome resolver's.

export type Tok =
  | { t: "ws" }
  | { t: "comma" }
  | { t: "slash" }
  | { t: "delim"; v: string }
  | { t: "ident"; v: string }
  | { t: "num"; n: number; raw: string; unit: string } // unit "" for a number, "%" for a percentage
  | { t: "hash"; v: string }
  | { t: "str"; v: string }
  | { t: "url"; v: string }
  | { t: "fn"; name: string; args: Tok[] };

const NUM = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?/i;
const IDENT = /^-?(?:[a-zA-Z_]|[^\x00-\x7f]|\\.)(?:[\w-]|[^\x00-\x7f]|\\.)*|^--(?:[\w-]|[^\x00-\x7f]|\\.)*/;

export function tokenize(s: string): Tok[] {
  let i = 0;
  const read = (stop: string | null): Tok[] => {
    const out: Tok[] = [];
    while (i < s.length) {
      const c = s[i]!;
      if (stop && c === stop) { i++; return out; }
      if (/\s/.test(c)) { while (i < s.length && /\s/.test(s[i]!)) i++; if (out.length && out[out.length - 1]!.t !== "ws") out.push({ t: "ws" }); continue; }
      if (c === "/" && s[i + 1] === "*") { const e = s.indexOf("*/", i + 2); i = e < 0 ? s.length : e + 2; continue; }
      if (c === ",") { i++; out.push({ t: "comma" }); continue; }
      if (c === "/") { i++; out.push({ t: "slash" }); continue; }
      if (c === '"' || c === "'") {
        let j = i + 1, v = "";
        while (j < s.length && s[j] !== c) {
          if (s[j] === "\\" && j + 1 < s.length) {
            const hex = /^[0-9a-fA-F]{1,6}/.exec(s.slice(j + 1, j + 7));
            if (hex) {
              const cp = parseInt(hex[0], 16);
              v += String.fromCodePoint(!cp || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) ? 0xfffd : cp);
              j += 1 + hex[0].length;
              if (/[ \t\r\n\f]/.test(s[j] ?? "")) j++;
            }
            else if (s[j + 1] === "\n") j += 2;
            else { v += s[j + 1]; j += 2; }
          } else v += s[j++];
        }
        i = j + 1;
        out.push({ t: "str", v });
        continue;
      }
      if (c === "#") {
        const m = /^#([\w-]+)/.exec(s.slice(i));
        if (m) { i += m[0].length; out.push({ t: "hash", v: m[1]! }); continue; }
      }
      const rest = s.slice(i);
      const nm = NUM.exec(rest);
      if (nm && !(c === "-" && /^-[a-zA-Z_-]/.test(rest)) && !(c === "+" && !/^\+[\d.]/.test(rest))) {
        i += nm[0].length;
        let unit = "";
        if (s[i] === "%") { unit = "%"; i++; }
        else { const um = /^[a-zA-Z_][\w-]*/.exec(s.slice(i)); if (um) { unit = um[0]; i += um[0].length; } }
        out.push({ t: "num", n: parseFloat(nm[0]), raw: nm[0], unit });
        continue;
      }
      // a bracketed group (calc((100% - 8px) * 0.9)): a function with no name, so its ) does not close the one around it
      if (c === "(") {
        i++;
        const args = read(")");
        while (args.length && args[args.length - 1]!.t === "ws") args.pop();
        if (args.length && args[0]!.t === "ws") args.shift();
        out.push({ t: "fn", name: "", args });
        continue;
      }
      const im = IDENT.exec(rest);
      if (im) {
        i += im[0].length;
        if (s[i] === "(") {
          i++;
          const name = im[0];
          if (name.toLowerCase() === "url") {
            const um = /^\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)\s]*))\s*\)/.exec(s.slice(i));
            if (um) { i += um[0].length; out.push({ t: "url", v: um[1] ?? um[2] ?? um[3] ?? "" }); continue; }
          }
          const args = read(")");
          while (args.length && args[args.length - 1]!.t === "ws") args.pop();
          if (args.length && args[0]!.t === "ws") args.shift();
          out.push({ t: "fn", name, args });
          continue;
        }
        out.push({ t: "ident", v: im[0] });
        continue;
      }
      i++;
      out.push({ t: "delim", v: c });
    }
    return out;
  };
  const toks = read(null);
  while (toks.length && toks[toks.length - 1]!.t === "ws") toks.pop();
  if (toks.length && toks[0]!.t === "ws") toks.shift();
  return toks;
}

/** Split at top-level commas (each part trimmed of whitespace). */
export function splitComma(toks: Tok[]): Tok[][] {
  const out: Tok[][] = [[]];
  for (const t of toks) {
    if (t.t === "comma") out.push([]);
    else out[out.length - 1]!.push(t);
  }
  return out.map(trimWs);
}
export function trimWs(toks: Tok[]): Tok[] {
  let a = 0, b = toks.length;
  while (a < b && toks[a]!.t === "ws") a++;
  while (b > a && toks[b - 1]!.t === "ws") b--;
  return toks.slice(a, b);
}
/** The non-space parts of a list (commas and slashes kept as their own parts). */
export function parts(toks: Tok[]): Tok[] {
  return toks.filter((t) => t.t !== "ws");
}

// ------------------------------------------------------------------------------------------- numbers
/** An <integer> as Chrome writes it: in full, clamped to the int range. */
export function fmtInt(n: number): string {
  const c = Math.max(-2147483648, Math.min(2147483647, Math.round(n)));
  return String(c);
}
/** Chrome's number serialisation: six significant digits, no trailing zeros. */
export function fmtNum(n: number): string {
  if (!Number.isFinite(n)) return String(n);
  if (Object.is(n, -0) || n === 0) return "0";
  if (Number.isInteger(n) && Math.abs(n) < 1e6) return String(n);
  let s = n.toPrecision(6);
  if (/e/.test(s)) {
    const [m, e] = s.split("e");
    const mm = m!.includes(".") ? m!.replace(/0+$/, "").replace(/\.$/, "") : m!;
    const ee = Number(e);
    return mm + "e" + (ee < 0 ? "-" : "+") + String(Math.abs(ee)).padStart(2, "0");
  }
  if (s.includes(".")) s = s.replace(/0+$/, "").replace(/\.$/, "");
  return s;
}

// ------------------------------------------------------------------------------------------- colours
export const NAMED: Record<string, [number, number, number]> = {
  aliceblue:[240,248,255],antiquewhite:[250,235,215],aqua:[0,255,255],aquamarine:[127,255,212],azure:[240,255,255],beige:[245,245,220],bisque:[255,228,196],black:[0,0,0],blanchedalmond:[255,235,205],blue:[0,0,255],blueviolet:[138,43,226],brown:[165,42,42],burlywood:[222,184,135],cadetblue:[95,158,160],chartreuse:[127,255,0],chocolate:[210,105,30],coral:[255,127,80],cornflowerblue:[100,149,237],cornsilk:[255,248,220],crimson:[220,20,60],cyan:[0,255,255],darkblue:[0,0,139],darkcyan:[0,139,139],darkgoldenrod:[184,134,11],darkgray:[169,169,169],darkgreen:[0,100,0],darkgrey:[169,169,169],darkkhaki:[189,183,107],darkmagenta:[139,0,139],darkolivegreen:[85,107,47],darkorange:[255,140,0],darkorchid:[153,50,204],darkred:[139,0,0],darksalmon:[233,150,122],darkseagreen:[143,188,143],darkslateblue:[72,61,139],darkslategray:[47,79,79],darkslategrey:[47,79,79],darkturquoise:[0,206,209],darkviolet:[148,0,211],deeppink:[255,20,147],deepskyblue:[0,191,255],dimgray:[105,105,105],dimgrey:[105,105,105],dodgerblue:[30,144,255],firebrick:[178,34,34],floralwhite:[255,250,240],forestgreen:[34,139,34],fuchsia:[255,0,255],gainsboro:[220,220,220],ghostwhite:[248,248,255],gold:[255,215,0],goldenrod:[218,165,32],gray:[128,128,128],green:[0,128,0],greenyellow:[173,255,47],grey:[128,128,128],honeydew:[240,255,240],hotpink:[255,105,180],indianred:[205,92,92],indigo:[75,0,130],ivory:[255,255,240],khaki:[240,230,140],lavender:[230,230,250],lavenderblush:[255,240,245],lawngreen:[124,252,0],lemonchiffon:[255,250,205],lightblue:[173,216,230],lightcoral:[240,128,128],lightcyan:[224,255,255],lightgoldenrodyellow:[250,250,210],lightgray:[211,211,211],lightgreen:[144,238,144],lightgrey:[211,211,211],lightpink:[255,182,193],lightsalmon:[255,160,122],lightseagreen:[32,178,170],lightskyblue:[135,206,250],lightslategray:[119,136,153],lightslategrey:[119,136,153],lightsteelblue:[176,196,222],lightyellow:[255,255,224],lime:[0,255,0],limegreen:[50,205,50],linen:[250,240,230],magenta:[255,0,255],maroon:[128,0,0],mediumaquamarine:[102,205,170],mediumblue:[0,0,205],mediumorchid:[186,85,211],mediumpurple:[147,112,219],mediumseagreen:[60,179,113],mediumslateblue:[123,104,238],mediumspringgreen:[0,250,154],mediumturquoise:[72,209,204],mediumvioletred:[199,21,133],midnightblue:[25,25,112],mintcream:[245,255,250],mistyrose:[255,228,225],moccasin:[255,228,181],navajowhite:[255,222,173],navy:[0,0,128],oldlace:[253,245,230],olive:[128,128,0],olivedrab:[107,142,35],orange:[255,165,0],orangered:[255,69,0],orchid:[218,112,214],palegoldenrod:[238,232,170],palegreen:[152,251,152],paleturquoise:[175,238,238],palevioletred:[219,112,147],papayawhip:[255,239,213],peachpuff:[255,218,185],peru:[205,133,63],pink:[255,192,203],plum:[221,160,221],powderblue:[176,224,230],purple:[128,0,128],rebeccapurple:[102,51,153],red:[255,0,0],rosybrown:[188,143,143],royalblue:[65,105,225],saddlebrown:[139,69,19],salmon:[250,128,114],sandybrown:[244,164,96],seagreen:[46,139,87],seashell:[255,245,238],sienna:[160,82,45],silver:[192,192,192],skyblue:[135,206,235],slateblue:[106,90,205],slategray:[112,128,144],slategrey:[112,128,144],snow:[255,250,250],springgreen:[0,255,127],steelblue:[70,130,180],tan:[210,180,140],teal:[0,128,128],thistle:[216,191,216],tomato:[255,99,71],turquoise:[64,224,208],violet:[238,130,238],wheat:[245,222,179],white:[255,255,255],whitesmoke:[245,245,245],yellow:[255,255,0],yellowgreen:[154,205,50],
};
export const SYSTEM_COLORS = new Set(["accentcolor","accentcolortext","activetext","buttonborder","buttonface","buttontext","canvas","canvastext","field","fieldtext","graytext","highlight","highlighttext","linktext","mark","marktext","selecteditem","selecteditemtext","visitedtext","activeborder","activecaption","appworkspace","background","buttonhighlight","buttonshadow","captiontext","inactiveborder","inactivecaption","inactivecaptiontext","infobackground","infotext","menu","menutext","scrollbar","threeddarkshadow","threedface","threedhighlight","threedlightshadow","threedshadow","window","windowframe","windowtext","-webkit-focus-ring-color","-webkit-link","-webkit-activelink","-internal-quirk-inherit"]);

/** Alpha as Chrome writes it: two decimals when they keep the byte, else three. */
export function fmtAlpha(a: number): string {
  const byte = Math.round(Math.max(0, Math.min(1, a)) * 255);
  const two = Math.round((byte / 255) * 100) / 100;
  if (Math.round(two * 255) === byte) return fmtNum(two);
  return fmtNum(Math.round((byte / 255) * 1000) / 1000);
}
export function rgbString(r: number, g: number, b: number, a: number): string {
  const c = (x: number) => String(Math.round(Math.max(0, Math.min(255, x))));
  return a >= 1 ? `rgb(${c(r)}, ${c(g)}, ${c(b)})` : `rgba(${c(r)}, ${c(g)}, ${c(b)}, ${fmtAlpha(a)})`;
}
function hslToRgb(h: number, s: number, l: number): [number, number, number] {
  h = ((h % 360) + 360) % 360; s = Math.max(0, Math.min(1, s)); l = Math.max(0, Math.min(1, l));
  const f = (n: number) => { const k = (n + h / 30) % 12; const a = s * Math.min(l, 1 - l); return l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)); };
  return [f(0) * 255, f(8) * 255, f(4) * 255];
}
function hwbToRgb(h: number, w: number, b: number): [number, number, number] {
  if (w + b >= 1) { const g = (w / (w + b)) * 255; return [g, g, g]; }
  const [r, g, bl] = hslToRgb(h, 1, 0.5);
  const k = 1 - w - b;
  return [r * k + w * 255, g * k + w * 255, bl * k + w * 255];
}
/** A colour token as rgba numbers, or null (currentcolor, a system colour, a modern space, not a colour). */
export function colorOf(t: Tok): [number, number, number, number] | null {
  if (t.t === "hash") {
    const h = t.v;
    if (!/^[0-9a-f]+$/i.test(h) || ![3, 4, 6, 8].includes(h.length)) return null;
    const x = h.length <= 4 ? h.split("").map((c) => c + c).join("") : h;
    const v = (i: number) => parseInt(x.slice(i, i + 2), 16);
    return [v(0), v(2), v(4), x.length === 8 ? v(6) / 255 : 1];
  }
  if (t.t === "ident") {
    const k = t.v.toLowerCase();
    if (k === "transparent") return [0, 0, 0, 0];
    const n = NAMED[k];
    return n ? [n[0], n[1], n[2], 1] : null;
  }
  if (t.t === "fn") {
    const name = t.name.toLowerCase();
    if (!/^(rgba?|hsla?|hwb)$/.test(name)) return null;
    const ps = t.args.filter((a) => a.t !== "ws" && a.t !== "comma");
    const slash = ps.findIndex((a) => a.t === "slash");
    const main = slash >= 0 ? ps.slice(0, slash) : ps;
    const alphaTok = slash >= 0 ? ps[slash + 1] : main.length === 4 ? main[3] : undefined;
    const vals = main.slice(0, 3);
    if (vals.length !== 3 || vals.some((v) => v.t !== "num" && !(v.t === "ident" && v.v.toLowerCase() === "none"))) return null;
    const num = (v: Tok, pctScale: number) => (v.t === "num" ? (v.unit === "%" ? (v.n / 100) * pctScale : v.n) : 0);
    let a = 1;
    if (alphaTok && alphaTok.t === "num") a = alphaTok.unit === "%" ? alphaTok.n / 100 : alphaTok.n;
    else if (alphaTok) return null;
    a = Math.max(0, Math.min(1, a));
    if (name.startsWith("rgb")) return [num(vals[0]!, 255), num(vals[1]!, 255), num(vals[2]!, 255), a];
    const hue = (v: Tok) => (v.t === "num" ? (v.unit === "turn" ? v.n * 360 : v.unit === "rad" ? (v.n * 180) / Math.PI : v.unit === "grad" ? v.n * 0.9 : v.n) : 0);
    const pct = (v: Tok) => (v.t === "num" ? v.n / 100 : 0);
    const rgb = name === "hwb" ? hwbToRgb(hue(vals[0]!), pct(vals[1]!), pct(vals[2]!)) : hslToRgb(hue(vals[0]!), pct(vals[1]!), pct(vals[2]!));
    return [rgb[0], rgb[1], rgb[2], a];
  }
  return null;
}
export function isColorTok(t: Tok): boolean {
  if (t.t === "hash") return colorOf(t) !== null;
  if (t.t === "ident") { const k = t.v.toLowerCase(); return k === "transparent" || k === "currentcolor" || k in NAMED || SYSTEM_COLORS.has(k); }
  if (t.t === "fn") return /^(rgba?|hsla?|hwb|lab|lch|oklab|oklch|color|color-mix|light-dark|-internal-light-dark|contrast-color)$/i.test(t.name);
  return false;
}
/** A colour as Chrome's specified value: hex and the legacy functions as rgb()/rgba(), keywords lower-case. */
export function serColor(t: Tok): string {
  if (t.t === "ident") return t.v.toLowerCase();
  const c = colorOf(t);
  if (c) return rgbString(c[0], c[1], c[2], c[3]);
  return serTok(t, { noColor: true });
}

// ------------------------------------------------------------------------------------------- serialisation
export type SerOpts = { zeroPx?: boolean; zeroDeg?: boolean; keepCase?: boolean; noColor?: boolean };
const KEEP_CASE_FN = new Set(["var", "env", "attr", "counter", "counters", "local", "format"]);

/** One token as Chrome writes it. */
export function serTok(t: Tok, o: SerOpts = {}): string {
  switch (t.t) {
    case "ws": return " ";
    case "comma": return ", ";
    case "slash": return " / ";
    case "delim": return t.v;
    case "ident": return o.keepCase || (t as { keep?: boolean }).keep || t.v.startsWith("--") ? t.v : t.v.toLowerCase();
    case "num": {
      if (t.unit === "" && o.zeroDeg && t.n === 0) return "0deg";
      if (t.unit === "" && o.zeroPx && t.n === 0) return "0px";
      return fmtNum(t.n) + (t.unit === "%" ? "%" : t.unit.toLowerCase());
    }
    case "hash": return isColorTok(t) ? serColor(t) : "#" + t.v;
    case "str": return '"' + t.v.replace(/[\u0000-\u001f\u007f"\\]/g, c =>
      c === "\0" ? "\uFFFD" : c === '"' || c === "\\" ? "\\" + c : "\\" + c.charCodeAt(0).toString(16) + " ") + '"';
    case "url": return 'url("' + t.v.replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '")';
    case "fn": {
      const name = t.name.toLowerCase();
      if (name === "counter" || name === "counters") {
        const args = splitComma(t.args);
        const last = args.at(-1);
        if (args.length === (name === "counter" ? 2 : 3) && last?.length === 1 && last[0]?.t === "ident" && last[0].v === "decimal") args.pop();
        return name + "(" + args.map(a => serList(a, { ...o, keepCase: true })).join(", ") + ")";
      }
      if (!o.noColor && /^(rgba?|hsla?|hwb)$/.test(name)) return serColor(t);
      if (/^(calc|min|max|clamp)$/.test(name)) return serCalc(t, o);
      if (name === "color-mix") return serColorMix(t);
      if (name === "repeat" && t.args[0]?.t === "num" && t.args[0].unit === "" && /^[+-]?\d+$/.test(t.args[0].raw)) {
        return "repeat(" + fmtInt(t.args[0].n) + serList(t.args.slice(1), o) + ")";
      }
      const inner = KEEP_CASE_FN.has(name) ? { ...o, keepCase: true, noColor: false } : { ...o, noColor: false };
      if (/^(brightness|contrast|grayscale|invert|opacity|saturate|sepia)$/.test(name))
        return name + "(" + serList(t.args, { ...inner, zeroPx: false }) + ")";
      // Transform functions: a bare 0 is a number in scale*() and matrix*(), an angle (0deg) in rotate*() and skew*()
      // (rotate3d's first three are numbers), a length (0px) in translate*() and perspective().
      if (/^(scale[xyz]?|scale3d|matrix(3d)?)$/.test(name)) return (CAMEL_FN[name] ?? name) + "(" + serList(t.args, { ...inner, zeroPx: false }) + ")";
      if (/^(rotate[xyz]?|rotate3d|skew[xy]?)$/.test(name)) {
        const args = t.args.map((a) => a);
        let n = 0;
        for (let k = 0; k < args.length; k++) {
          const a = args[k]!;
          if (a.t !== "num") continue;
          if (a.unit === "" && a.n === 0 && !(name === "rotate3d" && n < 3)) args[k] = { ...a, unit: "deg" };
          n++;
        }
        return (CAMEL_FN[name] ?? name) + "(" + serList(args, { ...inner, zeroPx: false }) + ")";
      }
      return (CAMEL_FN[name] ?? name) + "(" + serList(t.args, inner) + ")";
    }
  }
}
/** A token list: single spaces, ", " after commas, " / " around slashes. */
export function serList(toks: Tok[], o: SerOpts = {}): string {
  let out = "";
  for (let k = 0; k < toks.length; k++) {
    const t = toks[k]!;
    if (t.t === "ws") {
      const prev = toks[k - 1], next = toks[k + 1];
      if (!prev || !next || prev.t === "comma" || next.t === "comma" || prev.t === "slash" || next.t === "slash") continue;
      out += " ";
      continue;
    }
    out += serTok(t, o);
  }
  return out;
}
export const ser = serList;
/** Function names Chrome writes in camel case. */
const CAMEL_FN: Record<string, string> = { translatex: "translateX", translatey: "translateY", translatez: "translateZ", scalex: "scaleX", scaley: "scaleY", scalez: "scaleZ",
  rotatex: "rotateX", rotatey: "rotateY", rotatez: "rotateZ", skewx: "skewX", skewy: "skewY" };
/** calc() and its kin: like terms of one unit are summed; what can't be simplified is written as given, spaced. */
function serCalc(t: Tok & { t: "fn" }, o: SerOpts): string {
  const name = t.name.toLowerCase();
  const inner = parts(t.args);
  if (name !== "calc") {
    const r = minMax(t);
    if (typeof r === "string") return r;
    if (r) { const s = sumText(r); if (s) return "calc(" + s + ")"; }
  }
  const sum = name === "calc" ? calcSum(inner) ?? flatSum(inner) : null;
  if (sum) return "calc(" + sum + ")";
  if (name === "calc" && inner.length === 1 && inner[0]!.t === "num") return "calc(" + serTok(inner[0]!, { ...o, zeroPx: false }) + ")";
  if (name === "calc" && inner.length === 3 && inner[0]!.t === "num" && inner[2]!.t === "num" && inner[1]!.t === "delim" && /^[+-]$/.test(inner[1]!.v)) {
    const a = inner[0] as Tok & { t: "num" }, b = inner[2] as Tok & { t: "num" };
    if (a.unit.toLowerCase() === b.unit.toLowerCase()) {
      const n = inner[1]!.v === "+" ? a.n + b.n : a.n - b.n;
      return "calc(" + fmtNum(n) + (a.unit === "%" ? "%" : a.unit.toLowerCase()) + ")";
    }
  }
  return name + "(" + t.args.map((x, k) => {
    if (x.t === "ws") return " ";
    if (x.t === "delim" && /^[+-]$/.test(x.v)) {
      const prev = t.args[k - 1], next = t.args[k + 1];
      return (prev && prev.t !== "ws" ? " " : "") + x.v + (next && next.t !== "ws" ? " " : "");
    }
    if (x.t === "delim" && /^[*]$/.test(x.v)) return " * ";
    if (x.t === "slash") return " / ";
    if (x.t === "comma") return ", ";
    return serTok(x, { ...o, zeroPx: false });
  }).join("").replace(/\s+/g, " ").replace(/\( /g, "(").replace(/ \)/g, ")").replace(/ ,/g, ",") + ")";
}

/** A calc() body simplified as Chrome does at parse time: products and quotients by numbers folded into their terms
 * (calc(24 * 3.6px) is calc(86.4px), calc(2 * (3px + 4%)) is calc(8% + 6px)), like units summed; null when it holds
 * what isn't folded here (min(), a product of two lengths, a function times a number). */
type CalcSum = { u: Map<string, number>; other: { sign: number; text: string }[] };
const ABS_PX: Record<string, number> = { px: 1, in: 96, cm: 96 / 2.54, mm: 96 / 25.4, q: 96 / 101.6, pt: 4 / 3, pc: 16 };
/** min(), max(), clamp() as Chrome simplifies them: arguments of one unit resolved to that value (max(10px, 20px) is
 *  20px, a sum); otherwise the function with each argument simplified and sorted (clamp(1rem, 1rem + 2vw, 3rem)).
 *  null: an argument not read here. */
function minMax(t: Tok & { t: "fn" }): CalcSum | string | null {
  const name = t.name.toLowerCase();
  const args = splitComma(t.args).map((a) => evalSum(parts(a)));
  if (!args.length || args.some((a) => !a)) return null;
  const one = args.map((a) => (a!.other.length || a!.u.size !== 1 ? null : ([...a!.u][0] as [string, number])));
  if (one.every((x) => x) && new Set(one.map((x) => x![0])).size === 1) {
    const ns = one.map((x) => x![1]);
    const v = name === "min" ? Math.min(...ns) : name === "max" ? Math.max(...ns) : ns.length === 3 ? Math.max(ns[0]!, Math.min(ns[1]!, ns[2]!)) : NaN;
    if (Number.isFinite(v)) return { u: new Map([[one[0]![0], v]]), other: [] };
  }
  const texts = args.map((a) => sumText(a!));
  if (texts.some((x) => x === null)) return null;
  return name + "(" + texts.join(", ") + ")";
}
function calcSum(inner: Tok[]): string | null {
  const s = evalSum(inner);
  if (!s) return null;
  return sumText(s);
}
function sumText(s: CalcSum): string | null {
  const units = [...s.u.keys()].sort((a, b) => (a === "" ? -2 : a === "%" ? -1 : 0) - (b === "" ? -2 : b === "%" ? -1 : 0) || (a < b ? -1 : a > b ? 1 : 0));
  const list: { neg: boolean; text: string }[] = [];
  for (const u of units) { const n = s.u.get(u)!; list.push({ neg: n < 0 || Object.is(n, -0), text: fmtNum(Math.abs(n)) + u }); }
  for (const x of s.other) list.push({ neg: x.sign < 0, text: x.text });
  if (!list.length) return null;
  return list.map((x, k) => (k === 0 ? (x.neg ? "-" : "") + x.text : (x.neg ? " - " : " + ") + x.text)).join("");
}
function evalSum(toks: Tok[]): CalcSum | null {
  const ts = toks.filter((x) => x.t !== "ws");
  let i = 0;
  const asSum = (v: CalcSum | number): CalcSum => (typeof v === "number" ? { u: new Map([["", v]]), other: [] } : v);
  const scale = (s: CalcSum, n: number): CalcSum | null => {
    if (s.other.length && n !== 1) return null;
    return { u: new Map([...s.u].map(([k, v]) => [k, v * n])), other: s.other };
  };
  const factor = (): CalcSum | number | null => {
    const x = ts[i++];
    if (!x) return null;
    if (x.t === "num") {
      const unit = x.unit === "%" ? "%" : x.unit.toLowerCase();
      // absolute lengths are summed in px, as Chrome does (calc(1in + 1px) is calc(97px))
      if (unit in ABS_PX) return { u: new Map([["px", x.n * ABS_PX[unit]!]]), other: [] };
      return unit === "" ? x.n : { u: new Map([[unit, x.n]]), other: [] };
    }
    if (x.t === "fn" && /^(min|max|clamp)$/i.test(x.name)) {
      const r = minMax(x);
      if (!r) return null;
      return typeof r === "string" ? { u: new Map(), other: [{ sign: 1, text: r }] } : r;
    }
    if (x.t === "fn" && (x.name === "" || x.name.toLowerCase() === "calc")) {
      const g = evalSum(x.args);
      // a bracketed number stays a number: (10 / 12) * 100%
      return g && !g.other.length && g.u.size === 1 && g.u.has("") ? g.u.get("")! : g;
    }
    if (x.t === "fn" && /^(var|env)$/i.test(x.name)) return { u: new Map(), other: [{ sign: 1, text: serTok(x) }] };
    return null;
  };
  const product = (): CalcSum | number | null => {
    let acc = factor();
    while (acc !== null && i < ts.length) {
      const op = ts[i]!;
      if (op.t === "delim" && op.v === "*") {
        i++;
        const f = factor();
        if (f === null) return null;
        if (typeof acc === "number" && typeof f === "number") acc = acc * f;
        else if (typeof acc === "number") acc = scale(f as CalcSum, acc);
        else if (typeof f === "number") acc = scale(acc, f);
        else return null;
      } else if (op.t === "slash") {
        i++;
        const f = factor();
        if (typeof f !== "number" || f === 0) return null;
        acc = typeof acc === "number" ? acc / f : scale(acc, 1 / f);
      } else break;
    }
    return acc;
  };
  const first = product();
  if (first === null) return null;
  const out = asSum(first);
  const res: CalcSum = { u: new Map(out.u), other: [...out.other] };
  while (i < ts.length) {
    const op = ts[i]!;
    if (!(op.t === "delim" && (op.v === "+" || op.v === "-"))) return null;
    i++;
    const p = product();
    if (p === null) return null;
    const sg = op.v === "-" ? -1 : 1;
    const ps = asSum(p);
    for (const [k, v] of ps.u) res.u.set(k, res.u.has(k) ? res.u.get(k)! + sg * v : sg * v); // calc(100% - 0px) keeps its - 0px
    for (const x of ps.other) res.other.push({ sign: x.sign * sg, text: x.text });
  }
  return res;
}
/** A calc() body that is a sum of plain terms: like units summed, then ordered number, %, units A-Z, functions. */
function flatSum(inner: Tok[]): string | null {
  if (!inner.length) return null;
  const terms: { sign: number; t: Tok }[] = [];
  let sign = 1, expectTerm = true;
  for (const x of inner) {
    if (expectTerm) {
      if (x.t === "num" || (x.t === "fn" && !/^(calc|min|max|clamp)$/i.test(x.name))) { terms.push({ sign, t: x }); expectTerm = false; sign = 1; continue; }
      return null;
    }
    if (x.t === "delim" && (x.v === "+" || x.v === "-")) { sign = x.v === "-" ? -1 : 1; expectTerm = true; continue; }
    return null;
  }
  if (expectTerm || terms.length < 2) return null;
  const byUnit = new Map<string, number>();
  const other: { sign: number; t: Tok }[] = [];
  for (const { sign: s, t } of terms) {
    if (t.t === "num") { const u = t.unit === "%" ? "%" : t.unit.toLowerCase(); byUnit.set(u, (byUnit.get(u) ?? 0) + s * t.n); }
    else other.push({ sign: s, t });
  }
  const units = [...byUnit.keys()].sort((a, b) => (a === "" ? -2 : a === "%" ? -1 : 0) - (b === "" ? -2 : b === "%" ? -1 : 0) || (a < b ? -1 : a > b ? 1 : 0));
  const list: { neg: boolean; text: string }[] = [];
  for (const u of units) { const n = byUnit.get(u)!; list.push({ neg: n < 0, text: fmtNum(Math.abs(n)) + u }); }
  for (const { sign: s, t } of other) list.push({ neg: s < 0, text: serTok(t) });
  if (list.length === 1 && !other.length) return (list[0]!.neg ? "-" : "") + list[0]!.text;
  return list.map((x, k) => (k === 0 ? (x.neg ? "-" : "") + x.text : (x.neg ? " - " : " + ") + x.text)).join("");
}
/** color-mix(): the second colour's share written out (100% less the first's), both left out at 50%. */
function serColorMix(t: Tok & { t: "fn" }): string {
  const items = splitComma(t.args);
  const head = items[0] && parts(items[0]).length && parts(items[0])[0]!.t === "ident" && (parts(items[0])[0] as any).v.toLowerCase() === "in" ? items.shift()! : null;
  if (items.length !== 2) return "color-mix(" + serList(t.args) + ")";
  // a share may be a calc(): Chrome writes it simplified and leaves the other colour's share out (calc(40% * 1) is
  // calc(40%))
  const mathShare = (x: Tok) => x.t === "fn" && /^(calc|min|max|clamp)$/i.test(x.name);
  const one = (l: Tok[]) => { const ps = parts(l); const c = ps.find((x) => x.t !== "num" && !mathShare(x)); const p = ps.find((x) => x.t === "num" && x.unit === "%") as any; const f = ps.find(mathShare); return { c: c ? serColor(c) : "", p: p ? p.n as number : null, f: f ? serTok(f) : null }; };
  const a = one(items[0]!), b = one(items[1]!);
  if (a.f !== null || b.f !== null) {
    const ws = (x: { c: string; p: number | null; f: string | null }) => x.c + (x.f !== null ? " " + x.f : x.p !== null ? " " + fmtNum(x.p) + "%" : "");
    return "color-mix(" + (head ? serList(head) + ", " : "") + ws(a) + ", " + ws(b) + ")";
  }
  let pa = a.p, pb = b.p;
  if (pa !== null && pb === null) pb = 100 - pa;
  else if (pb !== null && pa === null) pa = 100 - pb;
  const fifty = pa === 50 && pb === 50;
  const w = (c: string, p: number | null) => (p === null || fifty ? c : c + " " + fmtNum(p) + "%");
  return "color-mix(" + (head ? serList(head) + ", " : "") + w(a.c, pa) + ", " + w(b.c, pb) + ")";
}

const GENERIC = /^(serif|sans-serif|monospace|cursive|fantasy|system-ui|ui-serif|ui-sans-serif|ui-monospace|ui-rounded|math|emoji|fangsong|-webkit-body|-webkit-pictograph|-webkit-standard)$/i;
/** A font family list as Chrome writes it: a name that is one identifier unquoted, others double-quoted. */
export function serFamilies(toks: Tok[]): string {
  const KW = /^(inherit|initial|unset|default|revert|revert-layer)$/i;
  return splitComma(toks).map((item) => {
    if (item.length === 1 && item[0]!.t === "str") {
      const v = item[0]!.v;
      if (/^-?[a-zA-Z_][\w-]*$/.test(v) && !GENERIC.test(v) && !KW.test(v)) return v;
      return '"' + v.replace(/"/g, '\\"') + '"';
    }
    const words = item.filter((x) => x.t === "ident").map((x) => (x as any).v as string);
    if (words.length === 1 && GENERIC.test(words[0]!)) return words[0]!.toLowerCase();
    const name = words.join(" ");
    if (words.length === 1) return name;
    return '"' + name + '"';
  }).join(", ");
}

/** a calc() body's terms by unit (for registered custom properties' computed values) */
export { evalSum as calcTerms };
export type { CalcSum };
