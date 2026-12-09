/**
 * The page Chrome loads. For a catalog phone it is drip's own standalone phone page (design_bench src/catalog.ts
 * phoneDocHead + PHONE_BOARD_OPEN, and runs.ts referenceDocument with no run): the stand-in faces, then
 * `html,body{margin:0;padding:0;background:transparent;overflow:hidden;font-family:'SF Pro',system-ui,sans-serif}`
 * `*{box-sizing:border-box;scrollbar-width:none}`, the phone inside a 390x844 flex-column board, and its chrome
 * placeholders filled from catalog/chrome/ios.json as expandChrome fills them with no app (no tabs: no tab bar).
 *
 * Two departures, both so that page.json keeps the catalog's custom tags: a filled `<status-bar/>` and
 * `<home-indicator/>` keep their tag (the template's root element is renamed to it, its attributes and children
 * unchanged), and an `<icon/>` keeps its tag around its svg (display:contents). Layout is the same as drip's.
 */
import { readFileSync } from "node:fs";
import { basename, join } from "node:path";
import type { Face } from "./fontmap.ts";
import { CATALOG } from "./paths.ts";

export const ORIGIN = "http://h2f.local";
export const PIC_PREFIX = `${ORIGIN}/__h2f/pic/`;
export const FONT_PREFIX = `${ORIGIN}/__h2f/font/`;
/** Google Fonts files, kept as TrueType under <fixtures>/fonts/gf/. */
export const GF_PREFIX = `${ORIGIN}/__h2f/gf/`;

type Chrome = {
  status: { black: string; white: string };
  indicator: string;
  icons: Record<string, string>;
};
let chromeCache: Chrome | null = null;
const chrome = (): Chrome => (chromeCache ??= JSON.parse(readFileSync(join(CATALOG, "chrome/ios.json"), "utf8")));

const attr = (tag: string, name: string): string | null => new RegExp(`\\s${name}="([^"]*)"`).exec(tag)?.[1] ?? null;
const attrsOf = (tag: string): string => /^<[\w-]+((?:\s+[^\s/>=]+(?:="[^"]*")?)*)\s*\/?>/.exec(tag)?.[1] ?? "";
const cssColor = (value: string | null, fallback: string): string => (value !== null && /^#[0-9a-fA-F]{3,8}$|^[a-zA-Z]+$/.test(value) ? value : fallback);
const escapeHtml = (t: string) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** A template whose root is `<div …>…</div>`, its root renamed to `tag` with the placeholder's own attributes added. */
function renamed(template: string, tag: string, placeholderAttrs: string): string {
  if (!template.startsWith("<div") || !template.endsWith("</div>")) throw new Error(`chrome template for ${tag} is not one div`);
  return `<${tag}${placeholderAttrs}${template.slice(4, -6)}</${tag}>`;
}

function lineIcon(name: string, color: string, size: number, weight: number): string | null {
  const body = chrome().icons[name];
  if (body === undefined) return null;
  return `<svg layer-name="${escapeHtml(name)}" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="${weight}" stroke-linecap="round" stroke-linejoin="round" style="flex-shrink:0;" xmlns="http://www.w3.org/2000/svg">${body}</svg>`;
}

const WHITE = ["white", "#ffffff", "#fff"];

/** drip's expandChrome with iosChrome(catalog, [], {}, mode): no tabs, so a tab bar is drawn as nothing. */
export function expandChrome(html: string, mode: "light" | "dark"): string {
  const c = chrome();
  return html
    .replace(/<status-bar\b[^>]*?\/?>(?:<\/status-bar>)?/g, (tag) => {
      const color = attr(tag, "color");
      const white = color === null ? mode === "dark" : WHITE.includes(color.toLowerCase());
      return renamed(white ? c.status.white : c.status.black, "status-bar", attrsOf(tag));
    })
    .replace(/<tab-bar\b[^>]*?\/?>(?:<\/tab-bar>)?/g, () => "")
    .replace(/<home-indicator\b[^>]*?\/?>(?:<\/home-indicator>)?/g, (tag) => {
      const ink = cssColor(attr(tag, "color"), mode === "dark" ? "#FFFFFF" : "#000000");
      return renamed(c.indicator.replaceAll("@@C@@", ink), "home-indicator", attrsOf(tag));
    })
    .replace(/<icon\b[^>]*?\/?>(?:<\/icon>)?/g, (tag) => {
      const name = attr(tag, "name") ?? "";
      const size = Number.parseFloat(attr(tag, "size") ?? "20") || 20;
      const svg =
        lineIcon(name, cssColor(attr(tag, "color"), "#000000"), size, Number.parseFloat(attr(tag, "weight") ?? "2") || 2) ??
        `<div layer-name="${escapeHtml(name)}" style="width:${size}px;height:${size}px;flex-shrink:0;"></div>`;
      return `<icon${attrsOf(tag)} style="display:contents">${svg}</icon>`;
    });
}

// ------------------------------------------------------------------------------------------- font-family stand-ins

const KEYWORDS: Record<string, string> = {
  "system-ui": "SF Pro",
  "-apple-system": "SF Pro",
  blinkmacsystemfont: "SF Pro",
  "ui-sans-serif": "SF Pro",
  "ui-rounded": "SF Pro Rounded",
  "ui-serif": "New York",
  "ui-monospace": "SF Mono",
};

function items(list: string): string[] {
  const out: string[] = [];
  let at = 0;
  let quote: string | null = null;
  for (let i = 0; i < list.length; i++) {
    const ch = list[i]!;
    if (quote) {
      if (ch === quote) quote = null;
    } else if (ch === "'" || ch === '"') quote = ch;
    else if (ch === ",") {
      out.push(list.slice(at, i));
      at = i + 1;
    }
  }
  out.push(list.slice(at));
  return out;
}

/** drip's withStandIn: the stand-in family before the first keyword that would reach the machine's own face. */
export function withStandIn(list: string, quote: string, defined: Set<string>): string {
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

const SHORTHAND_SIZE =
  /^(?:\s*(?:[a-z-]+|\d+)\s+)*?\s*(?:[\d.]+(?:px|pt|pc|em|rem|ex|ch|%|vw|vh|vmin|vmax|q|mm|cm|in)|xx-small|x-small|small|medium|large|x-large|xx-large|xxx-large|smaller|larger)(?:\s*\/\s*[^\s,]+)?\s+/i;
const DECLARATION = /(?<![\w-])(font-family|font)(\s*:\s*)((?:&[a-z]+;|&#x?[0-9a-f]+;|[^;{}"])*)/gi;
/** (lane R) the same inside a single-quoted attribute: a value ends at "'" and may hold double-quoted names */
const DECLARATION_SQ = /(?<![\w-])(font-family|font)(\s*:\s*)((?:&[a-z]+;|&#x?[0-9a-f]+;|[^;{}'])*)/gi;

function standInDeclarations(css: string, defined: Set<string>, quote: string, declaration: RegExp): string {
  return css.replace(declaration, (whole, property: string, colon: string, value: string) => {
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

/** drip's cssWithStandIns over a page's style attributes and rules (values inside double-quoted attributes).
 * (lane R) A page's single-quoted attribute (style='font-family: -apple-system, "Lucida Grande"') is read with its own
 * quote: its values end at "'", and the stand-in goes in double quotes. drip's rule put it in single quotes, which closed
 * the attribute and lost the declaration (Chrome then drew the default face, Times). */
export function cssWithStandIns(css: string, defined: Set<string>, quote = '"'): string {
  if (!/system|ui-/i.test(css)) return css;
  if (quote === '"')
    css = css.replace(/(=\s*)'([^']*)'/g, (whole, eq: string, inner: string) =>
      /system|ui-/i.test(inner) && /font/i.test(inner) ? `${eq}'${standInDeclarations(inner, defined, "'", DECLARATION_SQ)}'` : whole);
  return standInDeclarations(css, defined, quote, DECLARATION);
}

/** For a page that is not a catalog phone: a font list held in a custom property (`--sans: "Geist", system-ui`) gets the
 * same stand-in, since var() puts it in a font-family later. Beyond drip's rule, which reads font/font-family only. */
export function customPropsWithStandIns(css: string, defined: Set<string>): string {
  if (!/system|ui-/i.test(css)) return css;
  return css.replace(/(--[\w-]+\s*:\s*)([^;{}]*)/g, (whole, head: string, value: string) => {
    if (!/system-ui|-apple-system|blinkmacsystemfont|ui-sans-serif|ui-serif|ui-monospace|ui-rounded/i.test(value)) return whole;
    const next = withStandIn(value, "'", defined);
    return next === value ? whole : head + next;
  });
}

// ------------------------------------------------------------------------------------------------ the page

export function fontFaceCss(faces: Face[]): string {
  return faces
    .map((f) => `@font-face{font-family:'${f.family}';src:url('${FONT_PREFIX}${encodeURIComponent(basename(f.file))}');font-weight:${f.weight};font-style:${f.style};font-display:swap;}`)
    .join("");
}

/** `picture:<id>` as an address Chrome fetches (the route serves the file); page.json maps it back. */
export const withPictureUrls = (html: string) => html.replace(/picture:([0-9a-zA-Z_-]+)/g, (_all, id: string) => `${PIC_PREFIX}${id}`);

export const BOARD_ID = "h2f-board";

/** A catalog phone as drip draws it alone, `width` wide (the board; the phone's root keeps its own width). */
export function catalogPage(phone: string, mode: "light" | "dark", faces: Face[], defined: Set<string>): string {
  const body = withPictureUrls(cssWithStandIns(expandChrome(phone, mode), defined));
  const head =
    `<!doctype html><html><head><meta charset="utf-8"><style data-h2f-own="">${fontFaceCss(faces)}` +
    `html,body{margin:0;padding:0;background:transparent;overflow:hidden;font-family:'SF Pro',system-ui,sans-serif;}` +
    `*{box-sizing:border-box;scrollbar-width:none;}*::-webkit-scrollbar{display:none;}</style></head>`;
  return `${head}<body><div id="${BOARD_ID}" style="width:390px;height:844px;display:flex;flex-direction:column;position:relative;overflow:clip;">${body}</div></body></html>`;
}

/** Any other page: its font lists given the stand-in, pictures served, the markup otherwise as written. Its own
 * stylesheets are served through the same stand-in rule (resolve.ts). The stand-in faces are not put in the markup: a
 * page with no head tag was wrapped in an html/head/body of ours, which moved its <style> and the whitespace after it
 * into <body> and made a doctype-less page no-quirks. They come from facesScript instead. */
export function plainPage(html: string, faces: Face[], defined: Set<string>): string {
  if (!faces.length) return withPictureUrls(html); // standalone document supplies its own font map
  return withPictureUrls(customPropsWithStandIns(cssWithStandIns(html, defined), defined));
}

/** The stand-in faces as a constructed stylesheet the top document adopts, never in the markup. As an init script it runs
 * before the page's own (with the page's scripts off too, the context's javaScriptEnabled false and
 * Emulation.setScriptExecutionDisabled: init scripts still run). Run again after load, it puts the sheet back if the
 * page replaced document.adoptedStyleSheets. authorSheets (inpage.js) leaves it out (__h2fOwn). CSS.createStyleSheet is
 * not used: it fails on an XHTML document ("No target stylesheet found"). */
export function facesScript(faces: Face[]): string | null {
  if (!faces.length) return null;
  return `(() => { if (window.top !== window) return; let s = window.__h2fFaces; if (!s) { s = new CSSStyleSheet(); s.replaceSync(${JSON.stringify(fontFaceCss(faces))}); s.__h2fOwn = true; window.__h2fFaces = s; } if (!document.adoptedStyleSheets.includes(s)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, s]; })()`;
}
