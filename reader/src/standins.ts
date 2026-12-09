// The font map: drip's stand-in rule (design_catalog standins.ts, as the resolver's harness.ts applies it to a page
// that is not a catalog phone). Apple's system faces are drawn in native's stand-ins, so a font list that would reach
// the machine's own face (system-ui, -apple-system, ...) gets the stand-in family put before that keyword, and the
// stand-in faces are declared ahead of the page's own @font-face rules (fontmap.json, the resolver's fonts.json less
// the catalog's committed faces).
import FONTMAP from "./fontmap.json" with { type: "json" };

export type MapFace = { family: string; file: string; weight: string; style: string; stretch?: string };
export const STAND_IN_FACES: MapFace[] = (FONTMAP as { faces: MapFace[] }).faces;
export const DEFINED = new Set(STAND_IN_FACES.map((f) => f.family.toLowerCase()));

const KEYWORDS: Record<string, string> = {
  "system-ui": "SF Pro", "-apple-system": "SF Pro", blinkmacsystemfont: "SF Pro", "ui-sans-serif": "SF Pro", "ui-rounded": "SF Pro Rounded", "ui-serif": "New York", "ui-monospace": "SF Mono",
};
function items(list: string): string[] {
  const out: string[] = [];
  let at = 0;
  let quote: string | null = null;
  for (let i = 0; i < list.length; i++) {
    const ch = list[i]!;
    if (quote) { if (ch === quote) quote = null; }
    else if (ch === "'" || ch === '"') quote = ch;
    else if (ch === ",") { out.push(list.slice(at, i)); at = i + 1; }
  }
  out.push(list.slice(at));
  return out;
}
export function withStandIn(list: string, quote: string, defined: Set<string> = DEFINED): string {
  const parts = items(list);
  for (let i = 0; i < parts.length; i++) {
    const text = parts[i]!.trim().replace(/\s*!\s*important\s*$/i, "");
    const quoted = /^(?:'([^']*)'|"([^"]*)"|&quot;(.*?)&quot;)$/.exec(text);
    if (quoted) {
      const name = (quoted[1] ?? quoted[2] ?? quoted[3] ?? "").trim();
      if (defined.has(name.toLowerCase())) return list;
      continue;
    }
    const lower = text.replace(/\s+/g, " ").toLowerCase();
    if (defined.has(lower)) return list;
    const standIn = KEYWORDS[lower];
    if (!standIn) continue;
    const q = quote === "'" ? '"' : "'";
    const item = parts[i]!;
    const lead = /^\s*/.exec(item)![0];
    parts[i] = `${lead}${q}${standIn}${q},${item.slice(lead.length)}`;
    return parts.join(",");
  }
  return list;
}
const SHORTHAND_SIZE = /^(?:\s*(?:[a-z-]+|\d+)\s+)*?\s*(?:[\d.]+(?:px|pt|pc|em|rem|ex|ch|%|vw|vh|vmin|vmax|q|mm|cm|in)|xx-small|x-small|small|medium|large|x-large|xx-large|xxx-large|smaller|larger)(?:\s*\/\s*[^\s,]+)?\s+/i;
const DECLARATION = /(?<![\w-])(font-family|font)(\s*:\s*)((?:&[a-z]+;|&#x?[0-9a-f]+;|[^;{}"])*)/gi;
export function cssWithStandIns(css: string, quote = '"', defined: Set<string> = DEFINED): string {
  if (!/system|ui-/i.test(css)) return css;
  return css.replace(DECLARATION, (whole, property: string, colon: string, value: string) => {
    if (property.toLowerCase() !== "font") {
      const next = withStandIn(value, quote, defined);
      return next === value ? whole : `${property}${colon}${next}`;
    }
    if (/var\(/i.test(value)) return whole;
    const size = SHORTHAND_SIZE.exec(value);
    if (!size) return whole;
    const families = value.slice(size[0].length);
    const next = withStandIn(families, quote, defined);
    return next === families ? whole : `${property}${colon}${size[0]}${next}`;
  });
}
export function customPropsWithStandIns(css: string, defined: Set<string> = DEFINED): string {
  if (!/system|ui-/i.test(css)) return css;
  return css.replace(/(--[\w-]+\s*:\s*)([^;{}]*)/g, (whole, head: string, value: string) => {
    if (!/system-ui|-apple-system|blinkmacsystemfont|ui-sans-serif|ui-serif|ui-monospace|ui-rounded/i.test(value)) return whole;
    const next = withStandIn(value, "'", defined);
    return next === value ? whole : head + next;
  });
}
/** A page's CSS as the resolver serves it: the stand-in put into font lists and custom properties holding one. */
export const standIn = (css: string, quote = '"') => customPropsWithStandIns(cssWithStandIns(css, quote));
