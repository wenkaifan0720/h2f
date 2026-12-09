#!/usr/bin/env bun
/**
 * Checks page.json files against FORMAT v1.4 (h2f.page/1), and the oracle files beside them.
 *   v1.1  text on every element with direct text or content laid out in lines; pseudo ids e<n>::before|after
 *   v1.2  style carries the browser's default winners too (every div has display, every p its margins …)
 *   v1.3  ranges: [{min, max|null, style, text?}] in order, not overlapping, the base range not listed; a longhand
 *         that stops winning there is `unset`; text holds the computed text properties that differ
 *   v1.4  a fonts entry may carry stretch (only when not normal); text always holds font-stretch
 *   v2    (h2f.page/2) states keyed by owner, stateIndex, scheme:dark, conditional pseudo-elements, ::placeholder,
 *         keyframes, starting, control; oracle.json with a boxes/shot pair per state and per motion frame
 *   v2.2  fonts: single-face files (a face past the first in a collection extracted, collection and index beside it);
 *         an entry may carry svg (the whole markup in that condition, svg elements only); hook {tag, attrs};
 *         darkSource (scheme:dark from a second rendering)
 *   v2.1  attrs class, colspan, rowspan, open; vars {longhand: --name} (each a longhand style holds); fonts may list
 *         system faces (files under /System/Library/Fonts or /Library/Fonts)
 *
 *   bun src/validate.ts <folder>…   a page folder, or a set folder holding page folders
 *       [--widths 375,390,430]      the oracle widths each page must have (boxes.chrome.<w>.json, shot.chrome.<w>.png)
 *       [--no-oracle]               page.json only
 *       [--sweep 320:1920:20]       (M5) each page must have boxes.chrome.sweep.json with these widths (from:to:step or
 *                                   a list); a sweep file present is checked either way
 *
 * Exit 1 when any page fails. Prints one line per failing page and a summary.
 */
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { isAbsolute, join } from "node:path";
import { sweepWidths } from "./sweep.ts";

const TOP = ["format", "source", "viewport", "frame", "fonts", "tokens", "root"];
// (v2.2) optional: scheme:dark entries from a second rendering
const TOP_OPTIONAL = ["darkSource", "sourceBytes", "pictures", "openers", "closers"];
const TOP_V2 = [...TOP, "stateIndex", "keyframes"];
const ELEMENT = ["id", "tag", "name", "attrs", "style", "text", "pseudo", "children", "svg", "states", "ranges", "control", "starting", "vars", "hook", "natural", "fallbackText", "layer", "position", "symbol", "parts"];
// (v2.5) ::marker: the list-style types Chrome paints as shapes
const MARKER_SYMBOLS = new Set(["disc", "circle", "square", "disclosure-open", "disclosure-closed"]);
// (v2.5) elements whose children are fallback content, left out
const FALLBACK_HOSTS = new Set(["video", "audio", "canvas", "iframe", "meter", "progress"]);
// v2 states: "<owner>:<state>[:<state>]" chains, outer to inner, optionally after "scheme:dark"
const STATE_ORDER = ["hover", "focus", "focus-visible", "focus-within", "active", "checked", "disabled", "placeholder-shown", "open", "modal", "popover-open", "indeterminate", "user-invalid"];
const STATE_TOKEN = /^(hover|focus|focus-visible|focus-within|active|checked|disabled|placeholder-shown|open|modal|popover-open|indeterminate|user-invalid|not\(:(checked|disabled|placeholder-shown|open|modal|popover-open|indeterminate)\))$/;
const CONTROL_TAGS = new Set(["input", "textarea", "select", "button", "progress", "meter", "output", "video", "audio"]);
const CONTROL_KEYS = ["kind", "value", "checked", "indeterminate", "disabled", "placeholder", "options", "selectedLabel", "min", "max", "low", "high", "optimum", "controls"];
// (v2.5) a control's parts an author rule targets
const PART_NAMES = new Set(["file-selector-button", "slider-track", "slider-thumb", "progress-bar", "progress-value", "meter-bar", "meter-optimum", "meter-suboptimum", "meter-even-less-good", "color-swatch", "calendar-picker-indicator", "search-cancel-button"]);
/** (v2.5) a control's parts (entry: differences, so "unset" may appear) */
function checkParts(parts: unknown, at: string, p: string[], entry: boolean) {
  if (!isObj(parts) || !Object.keys(parts).length) return void p.push(`${at}: not a non-empty object`);
  for (const [name, v] of Object.entries(parts)) {
    if (!PART_NAMES.has(name)) p.push(`${at}: unknown part ${name}`);
    if (!isObj(v)) { p.push(`${at}.${name}: not an object`); continue; }
    for (const k of Object.keys(v)) if (!["style", "text", "children"].includes(k) || (k === "children" && (entry || name !== "file-selector-button"))) p.push(`${at}.${name}: key ${k}`);
    if ("style" in v && (!isObj(v.style) || Object.values(v.style).some((x) => typeof x !== "string" || x === ""))) p.push(`${at}.${name}: style`);
    if ("text" in v && (!isObj(v.text) || Object.values(v.text).some((x) => typeof x !== "string"))) p.push(`${at}.${name}: text`);
    if (!("style" in v) && !("text" in v)) p.push(`${at}.${name}: says nothing`);
  }
}
/** Problems with a state key, and its owner ids. */
function parseStateKey(key: string): { problems: string[]; owners: string[] } {
  const problems: string[] = [];
  const owners: string[] = [];
  const parts = key.split(" ");
  let i = 0;
  if (parts[0] === "scheme:dark") i = 1;
  if (i === parts.length && i === 0) problems.push(`state key ${key} is empty`);
  for (; i < parts.length; i++) {
    const m = /^(e\d+):(.+)$/.exec(parts[i]!);
    if (!m) { problems.push(`state key ${key}: ${parts[i]} is not <id>:<state>`); continue; }
    owners.push(m[1]!);
    const toks = m[2]!.split(/:(?![^(]*\))/);
    let last = -1;
    for (const t of toks) {
      if (!STATE_TOKEN.test(t)) problems.push(`state key ${key}: unknown state ${t}`);
      const o = STATE_ORDER.indexOf(t.replace(/^not\(:(.*)\)$/, "$1"));
      if (o <= last) problems.push(`state key ${key}: states out of order`);
      last = o;
    }
  }
  return { problems, owners };
}
const ATTRS = new Set(["selected", "multiple", "readonly", "required", "rows", "cols", "min", "max", "step", "maxlength", "size", "for", "src", "alt", "href", "role", "aria-label", "title", "name", "type", "value", "placeholder", "checked", "disabled", "class", "colspan", "rowspan", "open", "popover", "popovertarget", "popovertargetaction", "commandfor", "command", "closedby", "low", "high", "optimum", "poster"]);
const ICON_ATTRS = new Set(["name", "size", "color", "weight"]);
// Shorthands Chrome expands; a longhand-only style never holds one.
const SHORTHANDS = new Set([
  "margin", "padding", "border", "border-top", "border-right", "border-bottom", "border-left", "border-width", "border-style",
  "border-color", "border-radius", "border-image", "border-block", "border-inline", "flex", "flex-flow", "background",
  "background-position", "font", "gap", "grid-gap", "inset", "overflow", "white-space", "place-items", "place-content",
  "place-self", "grid", "grid-template", "grid-area", "grid-row", "grid-column", "outline", "text-decoration", "transition",
  "animation", "mask", "list-style", "columns", "column-rule", "inset-block", "inset-inline", "margin-block",
  "margin-inline", "padding-block", "padding-inline", "scroll-margin", "scroll-padding", "text-emphasis", "offset",
  "container", "contain-intrinsic-size", "-webkit-text-stroke", "font-variant", "font-synthesis", "text-wrap",
]);

type Problem = string;

// Logical longhands: style holds the physical ones they set.
const LOGICAL = /(block|inline)-(start|end)|^(min-|max-)?(block|inline)-size$|^border-(start|end)-(start|end)-radius$|^overflow-(block|inline)$|^contain-intrinsic-(block|inline)-size$/;
// v1.2: tags the browser's default sheet gives a display, margins, list or weight, so their style always holds a winner
const UA_DISPLAY = new Set(["html", "body", "div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "section", "article", "header",
  "footer", "nav", "main", "aside", "figure", "figcaption", "form", "blockquote", "pre", "hr", "address", "details", "summary", "dl",
  "dt", "dd", "table", "tr", "td", "th", "thead", "tbody", "tfoot", "caption", "fieldset", "legend", "menu", "search", "dialog",
  "button", "input", "select", "textarea"]);
const UA_MARGINS = new Set(["body", "p", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "menu", "blockquote", "figure", "dl", "pre"]);
const UA_NEEDS: Record<string, string[]> = {
  ul: ["padding-left", "list-style-type"], ol: ["padding-left", "list-style-type"], menu: ["padding-left", "list-style-type"],
  b: ["font-weight"], strong: ["font-weight"], h1: ["font-size", "font-weight"], h2: ["font-size", "font-weight"],
  h3: ["font-size", "font-weight"], h4: ["font-size", "font-weight"], h5: ["font-size", "font-weight"], h6: ["font-size", "font-weight"],
};

function checkStyle(style: unknown, at: string, p: Problem[], inRange = false) {
  if (!isObj(style)) return void p.push(`${at}: style is not an object`);
  for (const [k, v] of Object.entries(style)) {
    if (typeof v !== "string") { p.push(`${at}: style ${k} is not a string`); continue; }
    if (k.startsWith("--")) p.push(`${at}: style holds custom property ${k}`);
    if (SHORTHANDS.has(k)) p.push(`${at}: style holds shorthand ${k}`);
    if (LOGICAL.test(k)) p.push(`${at}: style holds logical longhand ${k}`);
    if (!/^-?[a-z][a-z0-9-]*$/.test(k)) p.push(`${at}: style key ${k}`);
    if (/var\(/i.test(v)) p.push(`${at}: style ${k} keeps var(): ${v}`);
    if (hasEm(v)) p.push(`${at}: style ${k} keeps em/rem: ${v}`);
    if (/h2f\.local/.test(v)) p.push(`${at}: style ${k} holds a served address`);
    // (v2.4) lengths in px but %, viewport and container units; every url() image a picture (url(#id) stays)
    const unit = keptUnit(v);
    if (unit) p.push(`${at}: style ${k} keeps ${unit} (v2.4: px): ${v}`);
    for (const m of v.matchAll(/url\(\s*["']?([^"')]*)/gi)) if (!/^(picture:[0-9A-Za-z_-]+|#)/.test(m[1]!)) p.push(`${at}: style ${k} url() is not picture:<id> (v2.4): ${m[1]!.slice(0, 80)}`);
    if (v === "") p.push(`${at}: style ${k} is empty`);
    if (/^(initial|inherit|revert|revert-layer)$/i.test(v) || (!inRange && v === "unset")) p.push(`${at}: style ${k} is the keyword ${v}`);
  }
}

const isInline = (k: any) =>
  isObj(k) && isObj(k.style) && String(k.style.display ?? "inline").startsWith("inline") && !["absolute", "fixed"].includes(String(k.style.position ?? "")) && String(k.style.float ?? "none") === "none";

/** (v2.4) a length unit the resolver turns into px, left outside url() and strings: its name. */
function keptUnit(value: string): string | null {
  const bare = value.replace(/url\([^)]*\)|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/g, "");
  const m = /(?<![\w.-])(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(in|cm|mm|q|pt|pc|r?ex|r?ch|r?cap|r?ic|r?lh)\b/i.exec(bare);
  return m ? m[1]!.toLowerCase() : null;
}

/** (v2.4) {width, height, ratio}: each a number > 0 or null, nothing else */
function isSize(v: unknown): boolean {
  return isObj(v) && Object.keys(v).sort().join() === "height,ratio,width" && ["width", "height", "ratio"].every((k) => v[k] === null || (typeof v[k] === "number" && (v[k] as number) > 0));
}

function positiveInteger(v: unknown): v is number {
  return typeof v === "number" && Number.isInteger(v) && v > 0;
}

function isObj(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/** em/rem left outside url() and strings. */
function hasEm(value: string): boolean {
  const bare = value.replace(/url\([^)]*\)|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/g, "");
  return /\d(?:r?em)\b/i.test(bare);
}

export function validatePage(pj: unknown): Problem[] {
  const p: Problem[] = [];
  if (!isObj(pj)) return ["page.json is not an object"];
  const v2 = pj.format === "h2f.page/2";
  const top = v2 ? TOP_V2 : TOP;
  for (const k of Object.keys(pj)) if (!top.includes(k) && !(v2 && TOP_OPTIONAL.includes(k))) p.push(`unknown top-level key ${k}`);
  // (v2.4) every picture the page draws has its natural size at page level, and only those
  {
    const used = new Set([...JSON.stringify([pj.root, pj.keyframes, pj.tokens]).matchAll(/picture:([0-9A-Za-z_-]+)/g)].map((m) => m[1]!));
    const pics = (pj as any).pictures;
    if ("pictures" in pj && !isObj(pics)) p.push("pictures is not an object");
    else {
      for (const id of used) if (!pics || !(id in pics)) p.push(`pictures has no ${id} (v2.4)`);
      for (const [id, s] of Object.entries(pics ?? {})) {
        if (!used.has(id)) p.push(`pictures.${id} is drawn nowhere`);
        if (!isSize(s)) p.push(`pictures.${id} is not {width, height, ratio} (numbers > 0 or null)`);
      }
    }
  }
  if ("darkSource" in pj && (typeof pj.darkSource !== "string" || !pj.darkSource)) p.push("darkSource is not a path or URL");
  for (const k of top) if (!(k in pj)) p.push(`missing top-level key ${k}`);
  if (pj.format !== "h2f.page/1" && !v2) p.push(`format is ${JSON.stringify(pj.format)}`);
  if (v2) {
    if (!isObj(pj.keyframes)) p.push("keyframes is not an object");
    else
      for (const [name, frames] of Object.entries(pj.keyframes)) {
        if (!Array.isArray(frames) || !frames.length) { p.push(`keyframes ${name} is not a non-empty array`); continue; }
        let last = -1;
        frames.forEach((f: any, i: number) => {
          const at = `keyframes ${name}[${i}]`;
          if (!isObj(f)) return void p.push(`${at} is not an object`);
          for (const k of Object.keys(f)) if (!["offset", "style", "easing"].includes(k)) p.push(`${at}: unknown key ${k}`);
          if (typeof f.offset !== "number" || f.offset < 0 || f.offset > 1) p.push(`${at}: offset ${f.offset}`);
          else if (f.offset < last) p.push(`${at}: offsets out of order`);
          else last = f.offset;
          checkStyle(f.style, at, p);
          if ("easing" in f && typeof f.easing !== "string") p.push(`${at}: easing`);
        });
      }
    if (!isObj(pj.stateIndex)) p.push("stateIndex is not an object");
  }
  if (typeof pj.source !== "string" || !(isAbsolute(pj.source) || /^https?:\/\//.test(pj.source))) p.push("source is not an absolute path or URL");
  else if (isAbsolute(pj.source) && !existsSync(pj.source)) p.push(`source ${pj.source} does not exist`);
  // (v2.3) sourceBytes: non-whitespace byte counts
  if ("sourceBytes" in pj) {
    const sb = pj.sourceBytes;
    if (!isObj(sb) || Object.keys(sb).sort().join() !== "css,html,svg" || Object.values(sb).some((n) => !Number.isInteger(n) || (n as number) < 0)) p.push("sourceBytes is not {html, css, svg} counts");
    else if ((sb.svg as number) > (sb.html as number)) p.push("sourceBytes: svg larger than html");
  }
  const vp = pj.viewport;
  if (!isObj(vp) || typeof vp.width !== "number" || typeof vp.height !== "number" || vp.width <= 0 || vp.height <= 0 || Object.keys(vp).length !== 2)
    p.push("viewport is not {width, height}");
  if (!Array.isArray(pj.fonts)) p.push("fonts is not an array");
  else
    pj.fonts.forEach((f, i) => {
      if (!isObj(f)) return p.push(`fonts[${i}] is not an object`);
      for (const k of Object.keys(f)) if (!["family", "file", "weight", "style", "stretch", "collection", "index"].includes(k)) p.push(`fonts[${i}] has unknown key ${k}`);
      // (v2.2) one face per file: a face past the first in a collection is its own file, its collection and index beside it
      if ("index" in f || "collection" in f) {
        if (!positiveInteger(f.index)) p.push(`fonts[${i}].index ${String(f.index)} (a face past the first: 1 or more)`);
        if (typeof f.collection !== "string" || !/\.ttc$/i.test(f.collection) || !existsSync(f.collection)) p.push(`fonts[${i}].collection ${String(f.collection)} is not an existing .ttc`);
        if (typeof f.file === "string" && /\.ttc$/i.test(f.file)) p.push(`fonts[${i}].file is a collection: a face past the first is extracted`);
      }
      if ("stretch" in f && (typeof f.stretch !== "string" || f.stretch === "normal" || f.stretch === "100%")) p.push(`fonts[${i}].stretch ${String(f.stretch)} (only a stretch other than normal is written)`);
      if (typeof f.family !== "string" || !f.family) p.push(`fonts[${i}].family`);
      if (typeof f.file !== "string" || !isAbsolute(f.file) || !existsSync(f.file)) p.push(`fonts[${i}].file ${f.file} is not an existing absolute path`);
      else if (!/\.(ttf|otf|ttc)$/i.test(f.file)) p.push(`fonts[${i}].file ${f.file} is not .ttf/.otf/.ttc`);
      if (typeof f.weight !== "string" || !/^\d+( \d+)?$/.test(f.weight)) p.push(`fonts[${i}].weight ${f.weight}`);
      if (typeof f.style !== "string" || !/^(normal|italic|oblique.*)$/.test(f.style)) p.push(`fonts[${i}].style ${f.style}`);
    });
  if (!isObj(pj.tokens)) p.push("tokens is not an object");
  else for (const [k, v] of Object.entries(pj.tokens)) if (!k.startsWith("--") || typeof v !== "string" || /var\(/i.test(v)) p.push(`token ${k}`);

  const ids: string[] = [];
  const all = new Set<string>();
  const nodes = new Map<string, any>();
  const stateUse: Array<{ key: string; id: string; owners: string[] }> = [];
  const element = (el: unknown, path: string, pseudoOf: string | null): void => {
    if (!isObj(el)) return void p.push(`${path}: not an object`);
    for (const k of Object.keys(el)) if (!ELEMENT.includes(k)) p.push(`${path}: unknown key ${k}`);
    for (const k of ["id", "tag", "name", "attrs", "style", "states", "ranges"]) if (!(k in el)) p.push(`${path}: missing ${k}`);
    const id = el.id;
    if (typeof id !== "string") p.push(`${path}: id is not a string`);
    else {
      if (pseudoOf ? !new RegExp(`^${pseudoOf}::(before|after|placeholder|backdrop|marker)$`).test(id) : !/^e\d+$/.test(id)) p.push(`${path}: bad id ${id}`);
      if (all.has(id)) p.push(`${path}: duplicate id ${id}`);
      all.add(id);
      if (!pseudoOf) ids.push(id);
    }
    const at = `${path}(${String(id)})`;
    const tag = el.tag;
    if (typeof tag !== "string" || (pseudoOf ? !/^::(before|after|placeholder|backdrop|marker)$/.test(tag) : !/^[a-z][a-z0-9-]*$/.test(tag))) p.push(`${at}: bad tag ${String(tag)}`);
    if (typeof id === "string") nodes.set(id, el);
    if (!(el.name === null || typeof el.name === "string")) p.push(`${at}: name is not string|null`);
    if (!isObj(el.attrs)) p.push(`${at}: attrs is not an object`);
    else
      for (const [k, v] of Object.entries(el.attrs)) {
        if (!ATTRS.has(k) && !(tag === "icon" && ICON_ATTRS.has(k))) p.push(`${at}: attr ${k} is not in the whitelist`);
        if (typeof v !== "string") p.push(`${at}: attr ${k} is not a string`);
        else if (/h2f\.local/.test(v)) p.push(`${at}: attr ${k} holds a served address, not picture:<id>`);
        else if (k === "src" && (tag === "img" || (tag === "input" && String(el.attrs.type ?? "").toLowerCase() === "image")) && !/^picture:[0-9A-Za-z_-]+$/.test(v))
          p.push(`${at}: src is not picture:<id> (v2.4): ${v.slice(0, 80)}`);
      }
    checkStyle(el.style, at, p);
    // (v2.4) an img that draws a picture says its natural size; nothing else does
    const picSrc = isObj(el.attrs) && typeof el.attrs.src === "string" && el.attrs.src.startsWith("picture:");
    // (v2.5) media pictures: a video's poster, a canvas's, iframe's, embed's or object's src
    for (const [t, k] of [["video", "poster"], ["canvas", "src"], ["iframe", "src"], ["embed", "src"], ["object", "src"]] as const)
      if (tag === t && isObj(el.attrs) && k in el.attrs && !/^picture:[0-9A-Za-z_-]+$/.test(String(el.attrs[k]))) p.push(`${at}: ${k} is not picture:<id> (v2.5)`);
    const posterPic = tag === "video" && isObj(el.attrs) && typeof el.attrs.poster === "string" && el.attrs.poster.startsWith("picture:");
    if ("natural" in el && posterPic) { if (!isSize(el.natural)) p.push(`${at}: natural is not {width, height, ratio}`); }
    else if ("natural" in el) {
      if (tag !== "img" || !picSrc) p.push(`${at}: natural on ${tag !== "img" ? "a non-img" : "an img with no picture"}`);
      else if (!isSize(el.natural)) p.push(`${at}: natural is not {width, height, ratio} (numbers > 0 or null)`);
    } else if (tag === "img" && picSrc) p.push(`${at}: an img with a picture and no natural (v2.4)`);
    if ("layer" in el && !positiveInteger(el.layer)) p.push(`${at}: layer is not a positive integer (v2.5)`);
    // (v2.5) parts: on a control, each a standard part with a style (and a file-selector-button's text and label)
    if ("parts" in el) {
      if (!CONTROL_TAGS.has(String(tag))) p.push(`${at}: parts on a non-control`);
      checkParts(el.parts, `${at}.parts`, p, false);
    }
    // (v2.5) a ::marker: outside or inside, and its text, a symbol or an image (one of them)
    if (tag === "::marker") {
      if (el.position !== "outside" && el.position !== "inside") p.push(`${at}: position is not outside or inside`);
      const kinds = ("symbol" in el ? 1 : 0) + (isObj(el.attrs) && "src" in el.attrs ? 1 : 0) + (Array.isArray(el.children) && el.children.length ? 1 : 0);
      if (kinds !== 1) p.push(`${at}: a marker has one of text, symbol or picture (has ${kinds})`);
      if ("symbol" in el && (typeof el.symbol !== "string" || !MARKER_SYMBOLS.has(el.symbol))) p.push(`${at}: symbol ${String(el.symbol)}`);
    } else if ("position" in el || "symbol" in el) p.push(`${at}: position or symbol on a ${String(tag)} (::marker only)`);
    // (v2.5) fallback content is left out; a canvas may keep its plain text
    if (!pseudoOf && typeof tag === "string" && FALLBACK_HOSTS.has(tag) && Array.isArray(el.children) && el.children.length) p.push(`${at}: a ${tag} with children (fallback content is left out, v2.5)`);
    if ("fallbackText" in el && (tag !== "canvas" || typeof el.fallbackText !== "string" || !el.fallbackText.trim())) p.push(`${at}: fallbackText is only a canvas's non-empty string (v2.5)`);
    // (v2.2) the root of a subtree its host expanded from a placeholder
    if ("hook" in el && (!isObj(el.hook) || typeof el.hook.tag !== "string" || !/^[a-z][a-z0-9-]*$/.test(el.hook.tag) || !isObj(el.hook.attrs) || Object.keys(el.hook).some((k) => k !== "tag" && k !== "attrs")))
      p.push(`${at}: hook is not {tag, attrs}`);
    // (v2.1) the custom property each of these longhands' winning declaration took its value from
    if ("vars" in el) {
      if (!isObj(el.vars) || !Object.keys(el.vars).length) p.push(`${at}: vars is not a non-empty object`);
      else
        for (const [lh, n] of Object.entries(el.vars)) {
          if (typeof n !== "string" || !/^--\S/.test(n)) p.push(`${at}: vars.${lh} ${String(n)} is not a custom property name`);
          if (!isObj(el.style) || !(lh in el.style)) p.push(`${at}: vars.${lh}: style holds no ${lh}`);
        }
    }
    if (!pseudoOf && isObj(el.style) && typeof tag === "string") {
      if (UA_DISPLAY.has(tag) && !("display" in el.style)) p.push(`${at}: a ${tag} without display (v1.2: the browser's default winner)`);
      if (UA_MARGINS.has(tag)) for (const k of ["margin-top", "margin-bottom"]) if (!(k in el.style)) p.push(`${at}: a ${tag} without ${k} (v1.2)`);
      for (const k of UA_NEEDS[tag] ?? []) if (!(k in el.style)) p.push(`${at}: a ${tag} without ${k} (v1.2)`);
    }
    if (!isObj(el.states)) p.push(`${at}: states is not an object`);
    else if (!v2 && Object.keys(el.states).length) p.push(`${at}: states is not {} (h2f.page/1)`);
    else
      for (const [key, e] of Object.entries(el.states)) {
        const sa = `${at}.states[${key}]`;
        const pk = parseStateKey(key);
        for (const x of pk.problems) p.push(`${at}: ${x}`);
        stateUse.push({ key, id: String(id), owners: pk.owners });
        if (!isObj(e)) { p.push(`${sa}: not an object`); continue; }
        for (const k of Object.keys(e)) if (!["style", "text", "svg", "attrs", "layer", "parts"].includes(k)) p.push(`${sa}: unknown key ${k}`);
        if ("parts" in e) checkParts(e.parts, `${sa}.parts`, p, true);
        // (v2.5) the top layer: the place an element takes in it, null when it leaves
        if ("layer" in e && !(e.layer === null || positiveInteger(e.layer))) p.push(`${sa}: layer is not a positive integer or null`);
        // (v2.5) what an open state changes beyond style: whitelisted attrs, null for one removed
        if ("attrs" in e) {
          if (!isObj(e.attrs) || !Object.keys(e.attrs).length) p.push(`${sa}: attrs is not a non-empty object`);
          else for (const [k, v] of Object.entries(e.attrs)) {
            if (!ATTRS.has(k)) p.push(`${sa}: attr ${k} is not in the whitelist`);
            if (!(v === null || typeof v === "string")) p.push(`${sa}: attr ${k} is not a string or null`);
          }
        }
              if ("svg" in e && (typeof e.svg !== "string" || !/^<svg[\s>]/.test(e.svg) || tag !== "svg")) p.push(`${sa}: svg is markup on an svg element only`);
        if (!("style" in e) && !("text" in e) && !("svg" in e) && !("attrs" in e) && !("layer" in e) && !("parts" in e)) p.push(`${sa}: says nothing`);
        if ("style" in e) { checkStyle(e.style, sa, p, true); if (isObj(e.style) && !Object.keys(e.style).length) p.push(`${sa}: style is empty`); }
        if ("text" in e) {
          if (!isObj(e.text) || !Object.keys(e.text).length) p.push(`${sa}: text is empty`);
          else for (const [k, v] of Object.entries(e.text)) if (typeof v !== "string" || /var\(/i.test(v)) p.push(`${sa}: text ${k}`);
        }
      }
    if ("starting" in el) {
      if (!v2) p.push(`${at}: starting in h2f.page/1`);
      else if (!isObj(el.starting) || Object.keys(el.starting).join() !== "style" || !isObj(el.starting.style) || !Object.keys(el.starting.style).length) p.push(`${at}: starting is not {style: {…}}`);
      else checkStyle(el.starting.style, `${at}.starting`, p);
    }
    const isControl = typeof tag === "string" && CONTROL_TAGS.has(tag) && !(tag === "input" && isObj(el.attrs) && el.attrs.type === "hidden") && !pseudoOf;
    if (v2 && isControl !== ("control" in el)) p.push(`${at}: control is ${"control" in el ? "on a non-control" : "missing on a form control"}`);
    if ("control" in el) {
      const c: any = el.control;
      if (!isObj(c)) p.push(`${at}: control is not an object`);
      else {
        for (const k of Object.keys(c)) if (!CONTROL_KEYS.includes(k)) p.push(`${at}: control has unknown key ${k}`);
        const num = (v: unknown) => typeof v === "number" && Number.isFinite(v);
        if (c.kind === "progress") { if (!(c.value === null || num(c.value)) || !num(c.max)) p.push(`${at}: control progress value/max`); }
        else if (c.kind === "meter") { for (const k of ["value", "min", "max", "low", "high", "optimum"]) if (!num(c[k])) p.push(`${at}: control meter ${k}`); }
        else if (c.kind === "output") { if (typeof c.value !== "string") p.push(`${at}: control output value`); }
        else if (c.kind === "video" || c.kind === "audio") { if (typeof c.controls !== "boolean") p.push(`${at}: control ${c.kind} controls`); }
        else if (typeof c.kind !== "string" || typeof c.value !== "string" || typeof c.disabled !== "boolean") p.push(`${at}: control kind/value/disabled`);
        if ((c.kind === "checkbox" || c.kind === "radio") && (typeof c.checked !== "boolean" || typeof c.indeterminate !== "boolean")) p.push(`${at}: control checked/indeterminate`);
        if (c.kind === "select" && (!Array.isArray(c.options) || typeof c.selectedLabel !== "string")) p.push(`${at}: control options/selectedLabel`);
        if ("placeholder" in c && !(c.placeholder === null || typeof c.placeholder === "string")) p.push(`${at}: control placeholder`);
      }
    }
    // a pseudo-element only a condition brings: base content none, and an entry that sets content
    if (pseudoOf && isObj(el.style) && el.style.content === "none") {
      const brings = [...(Array.isArray(el.ranges) ? el.ranges : []), ...Object.values(isObj(el.states) ? el.states : {})].some((e: any) => isObj(e?.style) && typeof e.style.content === "string" && e.style.content !== "none");
      if (!brings) p.push(`${at}: content none with no range or state that brings it`);
    }
    if (!Array.isArray(el.ranges)) p.push(`${at}: ranges is not an array`);
    else {
      let last = -1;
      el.ranges.forEach((r: unknown, i: number) => {
        const ra = `${at}.ranges[${i}]`;
        if (!isObj(r)) return void p.push(`${ra}: not an object`);
        for (const k of Object.keys(r)) if (!["min", "max", "style", "text", "states", "svg", "attrs", "natural"].includes(k)) p.push(`${ra}: unknown key ${k}`);
        // (v2.5) attributes that change with the width: a picture of this range, and an img's natural size with it
        if ("attrs" in r) {
          if (!isObj(r.attrs) || !Object.keys(r.attrs).length) p.push(`${ra}: attrs is not a non-empty object`);
          else for (const [k, v] of Object.entries(r.attrs)) {
            if (!ATTRS.has(k)) p.push(`${ra}: attr ${k} is not in the whitelist`);
            if ((k === "src" || k === "poster") && !/^picture:[0-9A-Za-z_-]+$/.test(String(v))) p.push(`${ra}: ${k} is not picture:<id>`);
          }
        }
        if ("natural" in r && (tag !== "img" || !isObj(r.attrs) || !("src" in r.attrs) || !isSize(r.natural))) p.push(`${ra}: natural only with an img's src, as {width, height, ratio}`);
        if ("svg" in r && (typeof r.svg !== "string" || !/^<svg[\s>]/.test(r.svg) || tag !== "svg")) p.push(`${ra}: svg is markup on an svg element only`);
        if (!Number.isInteger(r.min) || (r.min as number) < 0) p.push(`${ra}: min ${String(r.min)}`);
        if (!(r.max === null || (Number.isInteger(r.max) && (r.max as number) >= (r.min as number)))) p.push(`${ra}: max ${String(r.max)}`);
        if ((r.min as number) <= last) p.push(`${ra}: ranges out of order or overlapping`);
        last = r.max === null ? Infinity : (r.max as number);
        checkStyle(r.style, ra, p, true);
        if ("text" in r && (!isObj(r.text) || !Object.keys(r.text).length)) p.push(`${ra}: text is empty`);
        else if (isObj(r.text)) for (const [k, v] of Object.entries(r.text)) if (typeof v !== "string" || /var\(/i.test(v)) p.push(`${ra}: text ${k}`);
        if (isObj(r.style) && !Object.keys(r.style).length && !("text" in r) && !("states" in r) && !("svg" in r) && !("attrs" in r)) p.push(`${ra}: says nothing`);
        // (M4) range × state: the differences from the composition at a width in the range, keyed as states are
        if ("states" in r) {
          if (!v2) p.push(`${ra}: states in a range (h2f.page/1)`);
          else if (!isObj(r.states) || !Object.keys(r.states).length) p.push(`${ra}: states is not a non-empty object`);
          else
            for (const [key, e] of Object.entries(r.states)) {
              const sa = `${ra}.states[${key}]`;
              const pk = parseStateKey(key);
              for (const x of pk.problems) p.push(`${ra}: ${x}`);
              stateUse.push({ key, id: String(id), owners: pk.owners });
              if (!isObj(e)) { p.push(`${sa}: not an object`); continue; }
              for (const k of Object.keys(e)) if (!["style", "text", "svg"].includes(k)) p.push(`${sa}: unknown key ${k}`);
              if ("svg" in e && (typeof e.svg !== "string" || !/^<svg[\s>]/.test(e.svg) || tag !== "svg")) p.push(`${sa}: svg is markup on an svg element only`);
              if (!("style" in e) && !("text" in e) && !("svg" in e) && !("attrs" in e)) p.push(`${sa}: says nothing`);
              if ("style" in e) checkStyle((e as any).style, sa, p, true);
              if ("text" in e && (!isObj((e as any).text) || !Object.keys((e as any).text).length)) p.push(`${sa}: text is empty`);
            }
        }
      });
    }
    if (tag === "svg") {
      if (typeof el.svg !== "string" || !/^<svg[\s>]/.test(el.svg)) p.push(`${at}: svg markup missing`);
      else {
        // (v2.2) currentColor stays where a paint follows the svg's own color; the svg's text.color supplies it
        if (/currentcolor/i.test(el.svg) && !(isObj(el.text) && typeof el.text.color === "string")) p.push(`${at}: svg keeps currentColor with no text.color`);
        if (/data-h2f-id/.test(el.svg)) p.push(`${at}: svg keeps data-h2f-id`);
        if (/h2f\.local/.test(el.svg)) p.push(`${at}: svg holds a served address`);
      }
      if ("children" in el) p.push(`${at}: an svg has children`);
      if ("text" in el && !/currentcolor/i.test(String(el.svg ?? ""))) p.push(`${at}: an svg has text (only one that keeps currentColor)`);
    } else {
      if ("svg" in el) p.push(`${at}: svg on a ${String(tag)}`);
      if (!Array.isArray(el.children)) p.push(`${at}: children is not an array`);
    }
    let directText = false;
    if (Array.isArray(el.children))
      el.children.forEach((k, i) => {
        if (isObj(k) && "text" in k && !("id" in k)) {
          if (Object.keys(k).length !== 1 || typeof k.text !== "string" || k.text === "") p.push(`${at}.children[${i}]: bad text run`);
          else if (k.text.trim() !== "") directText = true;
          if (typeof k.text === "string" && /h2f\.local/.test(k.text)) p.push(`${at}.children[${i}]: served address in text`);
        } else if (!pseudoOf) element(k, `${at}.children[${i}]`, null);
        else p.push(`${at}.children[${i}]: a pseudo-element holds an element`);
      });
    // v1.1: text on every element with a direct text child, or whose content is laid out in lines (a text run, an
    // inline-level child or pseudo-element) unless it is a flex or grid container (its children are blockified)
    const display = isObj(el.style) ? String(el.style.display ?? "inline") : "inline";
    const lines =
      !/^(inline-)?(flex|grid)$/.test(display) &&
      ((Array.isArray(el.children) && el.children.some((k: any) => (isObj(k) && "text" in k && !("id" in k)) || ("id" in (k ?? {}) && isInline(k)))) ||
        Object.entries(isObj(el.pseudo) ? el.pseudo : {}).some(([w, k]: [string, any]) => (w === "before" || w === "after") && isInline(k) && Array.isArray(k.children) && k.children.length > 0));
    const wantText = directText || (tag !== "svg" && lines) || (v2 && isControl) || tag === "::placeholder" || tag === "::marker" || (tag === "svg" && /currentcolor/i.test(String(el.svg ?? "")));
    if (wantText !== ("text" in el)) p.push(`${at}: text is ${"text" in el ? "present without" : "missing with"} direct text or content in lines`);
    if ("text" in el) {
      if (!isObj(el.text)) p.push(`${at}: text is not an object`);
      else {
        for (const k of ["font-family", "font-size", "font-weight", "font-stretch", "line-height", "color", "letter-spacing", "white-space", "text-align"])
          if (typeof el.text[k] !== "string") p.push(`${at}: text lacks ${k}`);
        for (const [k, v] of Object.entries(el.text)) if (typeof v !== "string" || /var\(/i.test(v)) p.push(`${at}: text ${k}`);
      }
    }
    if ("pseudo" in el) {
      if (pseudoOf) p.push(`${at}: a pseudo-element holds pseudo`);
      else if (!isObj(el.pseudo) || !Object.keys(el.pseudo).length) p.push(`${at}: pseudo is empty`);
      else
        for (const [k, v] of Object.entries(el.pseudo)) {
          if (k !== "before" && k !== "after" && !(v2 && k === "placeholder" && (tag === "input" || tag === "textarea")) && !(k === "backdrop" && (tag === "dialog" || (isObj(el.attrs) && "popover" in el.attrs))) && k !== "marker") p.push(`${at}: pseudo ${k}`);
          element(v, `${at}.pseudo.${k}`, String(id));
        }
    }
  };
  element(pj.root, "root", null);
  ids.forEach((id, i) => {
    if (id !== `e${i}`) p.push(`ids are not preorder e0..e${ids.length - 1}: position ${i} holds ${id}`);
  });
  if (ids[0] !== undefined && ids[0] !== "e0") p.push("root is not e0");
  if (!(pj.frame === null || (typeof pj.frame === "string" && all.has(pj.frame)))) p.push(`frame ${String(pj.frame)} is not null or an element id`);
  if (v2 && isObj(pj.stateIndex)) {
    const used = new Map<string, Set<string>>();
    for (const u of stateUse) {
      if (!used.has(u.key)) used.set(u.key, new Set());
      used.get(u.key)!.add(u.id);
      for (const o of u.owners) if (!all.has(o)) p.push(`state key ${u.key}: owner ${o} is no element`);
    }
    for (const [key, list] of Object.entries(pj.stateIndex)) {
      if (!Array.isArray(list) || !list.length) { p.push(`stateIndex ${key} is not a non-empty list`); continue; }
      for (const id of list) if (!used.get(key)?.has(String(id))) p.push(`stateIndex ${key} lists ${id}, which holds no entry under it`);
    }
    for (const [key, set] of used) {
      const list = (pj.stateIndex as any)[key];
      if (!Array.isArray(list)) { p.push(`state key ${key} is not in stateIndex`); continue; }
      for (const id of set) if (!list.includes(id)) p.push(`stateIndex ${key} misses ${id}`);
    }
  }
  // (v2.5, G1) openers and closers: each key an open state the page has (one owner, one open state); its value the ids,
  // in document order, of the elements whose click gives it from rest (openers) or brings the owner back to rest from it
  // (closers: also <owner>::backdrop, after the owner's place, and "outside", last)
  for (const name of ["openers", "closers"] as const) {
    if (!(name in pj)) continue;
    if (!v2 || !isObj(pj[name])) { p.push(`${name} is not an object (v2)`); continue; }
    for (const [key, list] of Object.entries(pj[name] as Record<string, unknown>)) {
      if (!isObj(pj.stateIndex) || !(key in pj.stateIndex)) p.push(`${name} ${key}: not in stateIndex`);
      if (!/^e\d+:(open|modal|popover-open|not\(:(open|modal|popover-open)\))$/.test(key)) p.push(`${name} ${key}: not an open state key`);
      if (!Array.isArray(list) || !list.length) { p.push(`${name} ${key}: not a non-empty list`); continue; }
      const owner = key.split(":")[0]!;
      let last = -1, sawOutside = false;
      for (const id of list) {
        if (name === "closers" && id === "outside") { if (sawOutside) p.push(`closers ${key}: outside twice`); sawOutside = true; continue; }
        if (sawOutside) p.push(`closers ${key}: outside is not last`);
        const back = name === "closers" && typeof id === "string" && id === `${owner}::backdrop`;
        if (!back && (typeof id !== "string" || !all.has(id) || id.includes("::"))) { p.push(`${name} ${key}: ${String(id)} is no element`); continue; }
        const n = Number(String(id).slice(1).split("::")[0]) + (back ? 0.5 : 0);
        if (n <= last) p.push(`${name} ${key}: ids out of document order or repeated`);
        last = n;
      }
    }
  }
  return p;
}

const fileKey = (key: string) => key.replace(/:/g, "_").replace(/ /g, "+");
function validateOracle(dir: string, pj: any, widths: number[], sweep?: number[]): Problem[] {
  // (M5) the page's viewport height (844 unless resolved with --viewport)
  const vh = typeof pj?.viewport?.height === "number" ? pj.viewport.height : 844;
  const p: Problem[] = [];
  const names: string[] = widths.map(String);
  if (existsSync(join(dir, "oracle.json"))) {
    const o = JSON.parse(readFileSync(join(dir, "oracle.json"), "utf8"));
    if (!Array.isArray(o.widths) || o.widths.join() !== widths.join()) p.push(`oracle.json widths ${JSON.stringify(o.widths)}`);
    if (!Array.isArray(o.states) || !Array.isArray(o.motion)) p.push("oracle.json is not {widths, states, motion}");
    else {
      const keys = new Set(Object.keys(pj?.stateIndex ?? {}));
      for (const k of o.states) {
        if (!keys.has(k)) p.push(`oracle.json state ${k} is not in stateIndex`);
        for (const w of widths) names.push(`${w}@${fileKey(k)}`);
      }
      for (const k of keys) if (!o.states.includes(k)) p.push(`oracle.json misses state ${k}`);
      for (const m of o.motion) {
        if (typeof m.key !== "string" || !["transition", "animation"].includes(m.kind) || !Array.isArray(m.ms) || m.ms.length !== 5) { p.push(`oracle.json motion ${JSON.stringify(m).slice(0, 80)}`); continue; }
        if (m.ms.some((t: number, i: number) => typeof t !== "number" || (i && t < m.ms[i - 1]))) p.push(`oracle.json motion ${m.key}: ms`);
        const base = m.key.replace(/~out$/, "");
        if (m.kind === "transition" && !keys.has(base)) p.push(`oracle.json motion ${m.key}: no such state`);
        if (m.kind === "animation" && !/^anim:e\d+(::(before|after))?$/.test(m.key)) p.push(`oracle.json motion ${m.key}: not anim:<id>`);
        for (const w of widths) for (const t of [0, 25, 50, 75, 100]) names.push(`${w}@${fileKey(m.key)}@t${t}`);
      }
    }
  } else if (pj?.format === "h2f.page/2" && Object.keys(pj.stateIndex ?? {}).length) p.push("states without oracle.json");
  const ids = new Set<string>();
  const walk = (el: any) => {
    ids.add(el.id);
    for (const k of el.children ?? []) if (k.id) walk(k);
    for (const v of Object.values(el.pseudo ?? {})) ids.add((v as any).id);
  };
  if (pj?.root) walk(pj.root);
  for (const name of names) {
    const w = Number(name.split("@")[0]);
    const bf = join(dir, `boxes.chrome.${name}.json`);
    const sf = join(dir, `shot.chrome.${name}.png`);
    if (!existsSync(bf)) p.push(`missing boxes.chrome.${name}.json`);
    else {
      const b = JSON.parse(readFileSync(bf, "utf8"));
      if (b.width !== w || b.height !== vh || !isObj(b.boxes)) p.push(`boxes.chrome.${name}.json header`);
      else {
        for (const [id, r] of Object.entries(b.boxes)) {
          if (!ids.has(id)) p.push(`boxes.chrome.${name}: ${id} is no element of page.json`);
          if (!Array.isArray(r) || r.length !== 4 || r.some((x) => typeof x !== "number" || !Number.isFinite(x))) p.push(`boxes.chrome.${name}: ${id} is not [x,y,w,h]`);
        }
        if (!("e0" in b.boxes)) p.push(`boxes.chrome.${name}: no e0`);
      }
    }
    if (!existsSync(sf)) p.push(`missing shot.chrome.${name}.png`);
    else {
      const png = require("pngjs").PNG.sync.read(readFileSync(sf));
      if (png.width !== w || png.height !== vh) p.push(`shot.chrome.${name}.png is ${png.width}x${png.height}`);
    }
  }
  // (M5) the width sweep: {widths, height, boxes: {"<w>": {id: [x,y,w,h]}}}, boxes only
  const swf = join(dir, "boxes.chrome.sweep.json");
  if (!existsSync(swf)) {
    if (sweep) p.push("missing boxes.chrome.sweep.json");
  } else {
    const s = JSON.parse(readFileSync(swf, "utf8"));
    if (!Array.isArray(s.widths) || s.height !== vh || !isObj(s.boxes)) p.push("boxes.chrome.sweep.json header");
    else {
      if (sweep && s.widths.join() !== sweep.join()) p.push(`boxes.chrome.sweep.json widths ${s.widths[0]}…${s.widths[s.widths.length - 1]} (${s.widths.length})`);
      if (Object.keys(s.boxes).join() !== s.widths.join()) p.push("boxes.chrome.sweep.json: boxes not keyed by its widths");
      for (const [w, b] of Object.entries(s.boxes)) {
        if (!isObj(b) || !("e0" in (b as any))) { p.push(`boxes.chrome.sweep ${w}: no e0`); continue; }
        for (const [id, r] of Object.entries(b as Record<string, unknown>)) {
          if (!ids.has(id)) p.push(`boxes.chrome.sweep ${w}: ${id} is no element of page.json`);
          if (!Array.isArray(r) || r.length !== 4 || r.some((x) => typeof x !== "number" || !Number.isFinite(x))) p.push(`boxes.chrome.sweep ${w}: ${id} is not [x,y,w,h]`);
        }
      }
    }
  }
  return p;
}

function pageDirs(arg: string): string[] {
  if (existsSync(join(arg, "page.json"))) return [arg];
  return readdirSync(arg)
    .map((n) => join(arg, n))
    .filter((d) => statSync(d).isDirectory() && existsSync(join(d, "page.json")))
    .sort();
}

if (import.meta.main) {
  const args = process.argv.slice(2);
  const wi = args.indexOf("--widths");
  const widths = (wi >= 0 ? args[wi + 1]! : "375,390,430").split(",").map(Number);
  const oracle = !args.includes("--no-oracle");
  const si = args.indexOf("--sweep");
  const sweep = si >= 0 ? sweepWidths(args[si + 1]) : undefined;
  // (v2.4) each picture:<id> a file <pics>/<id>.<ext>; --pics <dir>, default the fixtures root's pics/ (<page>/../../pics)
  const pi = args.indexOf("--pics");
  const picsFlag = pi >= 0 ? args[pi + 1] : undefined;
  const folders = args.filter((a, i) => !a.startsWith("--") && !(i > 0 && (args[i - 1] === "--widths" || args[i - 1] === "--sweep" || args[i - 1] === "--pics")));
  // id -> its files' extensions; FORMAT v2.4 allows .png, .jpg, .gif, .webp and .svg (others are turned into png)
  const picFiles = new Map<string, Map<string, string[]>>();
  const picsIn = (d: string) => {
    if (!picFiles.has(d)) {
      const m = new Map<string, string[]>();
      if (existsSync(d)) for (const n of readdirSync(d)) {
        const x = /^(.+)\.([A-Za-z0-9]+)$/.exec(n);
        if (!x || n.endsWith(".tmp")) continue;
        if (!m.has(x[1]!)) m.set(x[1]!, []);
        m.get(x[1]!)!.push(x[2]!);
      }
      picFiles.set(d, m);
    }
    return picFiles.get(d)!;
  };
  let pages = 0, bad = 0, elements = 0;
  for (const f of folders) {
    for (const dir of pageDirs(f)) {
      pages++;
      let problems: Problem[];
      let pj: any = null;
      try {
        pj = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
        problems = validatePage(pj);
      } catch (e) {
        problems = [`page.json does not parse: ${e}`];
      }
      if (oracle) problems.push(...validateOracle(dir, pj, widths, sweep));
      if (pj) {
        const pd = picsFlag ?? join(dir, "..", "..", "pics");
        const have = picsIn(pd);
        const ids = new Set([...JSON.stringify(pj).matchAll(/picture:([0-9A-Za-z_-]+)/g)].map((m) => m[1]!));
        const missing = [...ids].filter((id) => !have.has(id));
        if (missing.length) problems.push(`${missing.length} picture(s) with no file in ${pd}: ${missing.slice(0, 5).join(", ")}`);
        const badExt = [...ids].filter((id) => have.has(id) && !have.get(id)!.some((e) => /^(png|jpg|gif|webp|svg)$/.test(e)));
        if (badExt.length) problems.push(`${badExt.length} picture(s) not .png/.jpg/.gif/.webp/.svg (v2.4): ${badExt.slice(0, 5).map((id) => id + "." + have.get(id)!.join("|")).join(", ")}`);
      }
      const count = (el: any): number => 1 + (el?.children ?? []).filter((k: any) => k.id).reduce((s: number, k: any) => s + count(k), 0);
      if (pj?.root) elements += count(pj.root);
      if (problems.length) {
        bad++;
        console.log(`FAIL ${dir}: ${problems.length} problems\n  ${problems.slice(0, 12).join("\n  ")}`);
      }
    }
  }
  console.log(`validated ${pages} pages (${elements} elements): ${pages - bad} pass, ${bad} fail${oracle ? `, oracle widths ${widths.join(",")}` : ""}`);
  if (bad || !pages) process.exitCode = 1;
}
