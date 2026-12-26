// Selectors: css-what parses, css-select matches on the parsed DOM. A pseudo-class the page's state at rest decides
// (:hover, :focus, :modal ...) is false; the ones that read the DOM are answered from it. Pseudo-elements are taken off
// the end of a selector and kept as the part the rule styles.
import { parse as cssWhatParse, stringify as cssWhatStringify, type Selector } from "css-what";
import { compile } from "css-select";
import * as DomUtils from "domutils";
import { isTag } from "domhandler";
import type { Element } from "./parse.ts";
import { type Element, attr, elementChildren, isElement, isText, ownLang, parentElement, tagOf } from "./parse.ts";

/** The pseudo-elements page.json keeps (FORMAT: ::before, ::after, ::marker, ::placeholder, ::backdrop). */
export const KEPT_PSEUDO = new Set(["before", "after", "marker", "placeholder", "backdrop"]);
/** (v2.5) A control's standard parts (FORMAT: parts), by the pseudo-elements that select them, prefixed or standard.
 *  A selector ending in one has the pseudo "part:<name>". */
export const PART_OF: Record<string, string> = {
  "-webkit-file-upload-button": "file-selector-button", "file-selector-button": "file-selector-button",
  "-webkit-slider-runnable-track": "slider-track", "-webkit-slider-thumb": "slider-thumb",
  "-webkit-progress-bar": "progress-bar", "-webkit-progress-value": "progress-value",
  "-webkit-meter-bar": "meter-bar", "-webkit-meter-optimum-value": "meter-optimum",
  "-webkit-meter-suboptimum-value": "meter-suboptimum", "-webkit-meter-even-less-good-value": "meter-even-less-good",
  "-webkit-color-swatch": "color-swatch", "-webkit-calendar-picker-indicator": "calendar-picker-indicator",
  "-webkit-search-cancel-button": "search-cancel-button",
};
const LEGACY_PSEUDO_EL = new Set(["before", "after", "first-line", "first-letter"]);

export type SelKey = { kind: "id" | "class" | "tag" | "any"; value: string };
export type Compiled = {
  test: (el: Element) => boolean;
  spec: number;
  pseudo: string | null;
  text: string;
  key: SelKey;
  tokens: Selector[];
  ns: string | null;
};
export type CompileResult = { ok: Compiled[]; dropped: { text: string; why: string }[] };

const SUBSELECT = new Set(["is", "where", "not", "has", "matches", "-webkit-any"]);
/** Pseudo-classes false at rest (no pointer, no focus, nothing open by script). */
const AT_REST_FALSE = new Set(["hover", "active", "focus", "focus-visible", "focus-within", "visited", "autofill", "-webkit-autofill",
  "-internal-autofill-previewed", "-internal-autofill-selected", "modal", "fullscreen", "-webkit-full-screen", "picture-in-picture", "user-invalid", "user-valid", "-moz-ui-invalid",
  "playing", "seeking", "buffering", "stalled", "muted", "volume-locked", "xr-overlay", "past", "current", "future", "drop", "-webkit-drag", "local-link", "interest-source",
  "interest-target", "has-slotted", "-internal-is-html", "-internal-modal", "-internal-shadow-host-has-non-auto-appearance",
  "-internal-multi-select-focus", "-internal-spatial-navigation-focus", "-internal-video-persistent", "-internal-video-persistent-ancestor",
  "-internal-html-document-fullscreen", "-internal-uses-overlay-scrollbars", "-internal-has-datalist", "-internal-is-html", "-webkit-full-page-media", "-internal-starting-style",
  "-internal-select-has-child-button", "-internal-select-autofill-preview", "-internal-select-autofill-preview-option", "-internal-reveal-password-button-is-disabled",
  "-internal-has-attr-element", "target-current", "-internal-filled", "-internal-presentational-select", "-internal-select-picker-open", "-internal-uses-select-popup",
  "-webkit-any-link-visited", "window-inactive", "corner-present", "decrement", "increment", "horizontal", "vertical", "start", "end", "double-button", "single-button", "no-button", "-internal-is-modal",
  "-internal-has-overlay-scrollbars", "paused-and-ended", "popover-open"]);

/** (step 4) A condition's forced states, as the resolver makes them: a pseudo-class forced on an element (CDP
 *  CSS.forcePseudoState: hover, active, focus, focus-visible, focus-within; and the open kinds popover-open, modal), a
 *  checkbox or radio's checkedness, a field's placeholder shown or not (its value). Toggles that reflect as attributes
 *  (disabled, open) are made on the element itself. null: the page at rest. */
export type Force = { states: Map<Element, Set<string>>; checked: Map<Element, boolean>; placeholderShown: Map<Element, boolean> };
let FORCE: Force | null = null;
export function setForce(f: Force | null) { FORCE = f; }
/** The pseudo-classes a condition can force (false at rest). */
const FORCEABLE = new Set(["hover", "active", "focus", "focus-visible", "focus-within", "target", "target-within", "popover-open", "modal", "-internal-dialog-in-top-layer", "-internal-popover-in-top-layer"]);
/** :checked at rest, as css-select's alias reads it: a checkbox or radio with the checked attribute, or an option's
 *  selectedness: its selected attribute, else (HTML 4.10.7, "selectedness setting algorithm") the first option that is
 *  not disabled, of a select without multiple whose display size is 1, when none is selected. */
function checkedAtRest(el: Element): boolean {
  const t = tagOf(el);
  if (t === "input") return /^(checkbox|radio)$/i.test(attr(el, "type") ?? "") && attr(el, "checked") !== null;
  if (t !== "option") return false;
  if (attr(el, "selected") !== null) return true;
  let p = parentElement(el);
  if (p && tagOf(p) === "optgroup") p = parentElement(p);
  if (!p || !menuSelect(p)) return false;
  const opts = elementChildren(p).flatMap((k) => (tagOf(k) === "option" ? [k] : tagOf(k) === "optgroup" ? elementChildren(k).filter((o) => tagOf(o) === "option") : []));
  const ownDisabled = (o: Element) => { const g = parentElement(o); return attr(o, "disabled") !== null || (!!g && tagOf(g) === "optgroup" && attr(g, "disabled") !== null); };
  return !opts.some((o) => attr(o, "selected") !== null) && opts.find((o) => !ownDisabled(o)) === el;
}

/** The answer for each pseudo-class this module reads from the DOM (arity: argument or not). */
const DOM_PSEUDOS: Record<string, ((el: Element, arg?: string | null) => boolean)> = {
  "-h2f-checked": (el) => FORCE?.checked.get(el) ?? checkedAtRest(el),
  "-h2f-disabled": (el) => disabledEl(el),
  // Blink's MatchesListBoxPseudoClass: a select that is not a drop-down (UsesMenuList: no multiple, a size of 1 or less)
  "-internal-list-box": (el) => tagOf(el) === "select" && !menuSelect(el),
  "-h2f-enabled": (el) => DISABLEABLE_TAGS.test(tagOf(el)) && !disabledEl(el),
  "-h2f-ns": (el, arg) => (NS_KEY[(el as any).namespace ?? "http://www.w3.org/1999/xhtml"] ?? "") === arg,
  "open": (el) => attr(el, "open") !== null && /^(details|dialog)$/.test(tagOf(el)),
  "closed": (el) => attr(el, "open") === null && /^(details|dialog)$/.test(tagOf(el)),
  "defined": (el) => !tagOf(el).includes("-"),
  "paused": (el) => /^(video|audio)$/.test(tagOf(el)),
  "placeholder-shown": (el) => FORCE?.placeholderShown.get(el) ?? placeholderShownAtRest(el),
  "read-only": (el) => !isEditable(el),
  "read-write": (el) => isEditable(el),
  "-webkit-any-link": (el) => /^(a|area)$/.test(tagOf(el)) && attr(el, "href") !== null,
  "any-link": (el) => /^(a|area)$/.test(tagOf(el)) && attr(el, "href") !== null,
  "link": (el) => /^(a|area)$/.test(tagOf(el)) && attr(el, "href") !== null,
  "default": (el) => (tagOf(el) === "option" && attr(el, "selected") !== null) || (tagOf(el) === "input" && /^(checkbox|radio)$/i.test(attr(el, "type") ?? "") && attr(el, "checked") !== null),
  "indeterminate": (el) => tagOf(el) === "progress" && attr(el, "value") === null,
  "valid": (el) => /^(input|textarea|select|form|fieldset)$/.test(tagOf(el)) && !invalid(el),
  "invalid": (el) => /^(input|textarea|select)$/.test(tagOf(el)) && invalid(el),
  "in-range": (el) => false,
  "out-of-range": (el) => false,
  "blank": (el) => false,
  "-internal-is-html": () => true,
  "lang": (el, arg) => { const l = langOf(el); const want = String(arg ?? "").replace(/^["']|["']$/g, "").toLowerCase(); return !!l && (l === want || l.startsWith(want + "-")); },
  "dir": (el, arg) => (String(arg ?? "").trim().toLowerCase() === "rtl") === dirRtl(el),
  "state": () => false,
  "host": () => false,
  "-h2f-never": () => false,
  "-h2f-attr-tok": (el, arg) => {
    const sep = String(arg ?? "").indexOf("\0");
    if (sep < 0) return false;
    const name = String(arg).slice(0, sep);
    const rest = String(arg).slice(sep + 1);
    const ig = rest.startsWith("1\0");
    const want = ig ? rest.slice(2).toLowerCase() : rest.slice(2);
    const raw = attrValue(el, name);
    if (!raw) return false;
    const trimmed = raw.replace(/^[ \t\r\n\f]+|[ \t\r\n\f]+$/g, "");
    if (!trimmed) return false;
    for (const tok of trimmed.split(/[ \t\r\n\f]+/)) {
      if ((ig ? tok.toLowerCase() : tok) === want) return true;
    }
    return false;
  },
  "-internal-shadow-host-has-appearance": () => false,
};
/** (HTML 4.10.18.5, Selectors 4 :disabled) a button, input, select, textarea or fieldset with the disabled attribute, or
 *  inside a disabled fieldset and not inside its first legend; an optgroup with it; an option with it, in a disabled
 *  optgroup, or in a disabled select (Blink 156's OptionDisablednessCheckAncestors: HTMLOptionElement::
 *  MatchesDisabledPseudoClass, probed). :enabled is one of those elements that is not disabled. */
const DISABLEABLE_TAGS = /^(button|input|select|textarea|optgroup|option|fieldset)$/;
export function disabledEl(el: Element): boolean {
  const t = tagOf(el);
  if (!DISABLEABLE_TAGS.test(t)) return false;
  if (attr(el, "disabled") !== null) return true;
  if (t === "optgroup") return false;
  if (t === "option") {
    let group = false;
    for (let a = parentElement(el); a; a = parentElement(a)) {
      const at = tagOf(a);
      if (at === "optgroup" && !group) { group = true; if (attr(a, "disabled") !== null) return true; }
      if (at === "select") return disabledEl(a);
    }
    return false;
  }
  for (let c: Element = el, a = parentElement(el); a; c = a, a = parentElement(a)) {
    if (tagOf(a) !== "fieldset" || attr(a, "disabled") === null) continue;
    const legend = elementChildren(a).find((k) => tagOf(k) === "legend");
    if (c !== legend) return true;
  }
  return false;
}
export function menuSelect(el: Element): boolean {
  return tagOf(el) === "select" && attr(el, "multiple") === null && selectSize(el) <= 1;
}
/** a select's size attribute, as HTML parses a non-negative integer (0 when absent or not a number) */
export function selectSize(el: Element): number {
  const m = /^[\t\n\f\r ]*\+?(\d+)/.exec(attr(el, "size") ?? "");
  return m ? parseInt(m[1]!, 10) : 0;
}
function placeholderShownAtRest(el: Element): boolean {
  return /^(input|textarea)$/.test(tagOf(el)) && (attr(el, "placeholder") ?? "") !== "" && (tagOf(el) === "textarea" ? !elementTextOf(el) : (attr(el, "value") ?? "") === "");
}
function elementTextOf(el: Element): string { return (el.children as any[]).map((k) => (k.type === "text" ? k.data : "")).join(""); }
function isEditable(el: Element): boolean {
  const t = tagOf(el);
  if (t === "textarea") return attr(el, "readonly") === null && attr(el, "disabled") === null;
  if (t === "input") return !/^(hidden|checkbox|radio|button|submit|reset|image|range|color|file)$/i.test(attr(el, "type") ?? "text") && attr(el, "readonly") === null && attr(el, "disabled") === null;
  const ce = attr(el, "contenteditable");
  return ce !== null && ce.toLowerCase() !== "false";
}
function invalid(el: Element): boolean {
  if (attr(el, "required") === null) return false;
  const t = tagOf(el);
  if (t === "input" && /^(checkbox|radio)$/i.test(attr(el, "type") ?? "")) return attr(el, "checked") === null;
  if (t === "textarea") return elementTextOf(el) === "";
  if (t === "select") return false;
  return (attr(el, "value") ?? "") === "";
}
export function langOf(el: Element): string | null {
  for (let e: Element | null = el; e; e = parentElement(e)) { const l = ownLang(e); if (l !== null) return l.toLowerCase(); }
  return null;
}
function firstStrongDir(el: Element): "rtl" | "ltr" | null {
  const first = (text: string): "rtl" | "ltr" | null => {
    const strong = /[\p{L}\u200e\u200f]/u.exec(text)?.[0];
    if (!strong) return null;
    return /[\u0590-\u08ff\u200f\ufb1d-\ufdff\ufe70-\ufeff\u{10800}-\u{10fff}\u{1e800}-\u{1efff}]/u.test(strong) ? "rtl" : "ltr";
  };
  if (tagOf(el) === "input") return first(attr(el, "value") ?? "");
  for (const child of el.children) {
    if (isElement(child) && (attr(child, "dir") !== null || /^(bdi|script|style|textarea)$/.test(tagOf(child)))) continue;
    const dir = isText(child) ? first(child.data) : isElement(child) ? firstStrongDir(child) : null;
    if (dir) return dir;
  }
  return null;
}

export function dirRtl(el: Element): boolean {
  for (let e: Element | null = el; e; e = parentElement(e)) {
    const d = attr(e, "dir")?.trim().toLowerCase();
    if (d === "rtl") return true;
    if (d === "ltr") return false;
    if (d === "auto") return firstStrongDir(e) === "rtl";
  }
  return false;
}

function specOf(sel: Selector[]): number {
  let a = 0, b = 0, c = 0;
  for (const t of sel) {
    if (t.type === "attribute") { if (t.name === "id" && t.action === "equals" && t.ignoreCase === "quirks") a++; else b++; }
    else if (t.type === "tag") c++;
    else if (t.type === "pseudo-element") c++;
    else if (t.type === "pseudo") {
      if (t.name === "where") continue;
      if (Array.isArray(t.data) && SUBSELECT.has(t.name)) { b += 0; const m = Math.max(0, ...t.data.map(specOf)); a += Math.floor(m / 1e6); b += Math.floor(m / 1e3) % 1e3; c += m % 1e3; continue; }
      if (LEGACY_PSEUDO_EL.has(t.name) && t.data === null) { c++; continue; }
      b++;
    }
  }
  return a * 1e6 + b * 1e3 + c;
}

/** Whether every pseudo-class/element in a rewritten branch is supported. */
function branchSupported(sel: Selector[]): boolean {
  for (const t of sel) {
    if (t.type === "pseudo-element") return false;
    if (t.type !== "pseudo") continue;
    if (Array.isArray(t.data)) {
      if (t.name === "is" || t.name === "where") continue;
      if (!t.data.every(branchSupported)) return false;
      continue;
    }
    if (BUILTIN.has(t.name) && !DOM_PSEUDOS[t.name]) continue;
    if (!pseudoFor(t.name, t.data !== null && t.data !== undefined)) return false;
  }
  return true;
}

/** Rewrites a parsed selector for css-select; drops unsupported branches inside forgiving :is()/:where(). */
function rewrite(sel: Selector[], names: Set<string>): Selector[] {
  return sel.map((t) => {
    if (t.type === "pseudo") {
      if (t.name === "-webkit-any" || t.name === "is" || t.name === "where") {
        const rawList = typeof t.data === "string" ? cssWhatParse(t.data) : (t.data as Selector[][]);
        const targetName = t.name === "-webkit-any" ? "is" : t.name;
        const kept: Selector[][] = [];
        for (const branch of rawList) {
          try {
            const subNames = new Set<string>();
            const rwBranch = rewrite(branch, subNames);
            if (branchSupported(rwBranch)) {
              kept.push(rwBranch);
              for (const n of subNames) names.add(n);
            }
          } catch {
            // Forgiving selector list: ignore unparseable/unsupported branch.
          }
        }
        if (kept.length === 0) {
          names.add("-h2f-never");
          return { type: "pseudo", name: "-h2f-never", data: null } as unknown as Selector;
        }
        return { ...t, name: targetName, data: kept } as Selector;
      }
      if (Array.isArray(t.data)) return { ...t, data: t.data.map((s) => rewrite(s, names)) } as Selector;
      // css-select's alias for :checked wins over a pseudo function of that name: a state probe forces checkedness, so
      // :checked is read under another name
      if (t.name === "checked" && t.data == null) { names.add("-h2f-checked"); return { ...t, name: "-h2f-checked" } as Selector; }
      // and its :disabled and :enabled leave out what a disabled fieldset disables (and :enabled matches any element)
      if ((t.name === "disabled" || t.name === "enabled") && t.data == null) { names.add("-h2f-" + t.name); return { ...t, name: "-h2f-" + t.name } as Selector; }
      names.add(t.name);
    } else if (
      t.type === "attribute" &&
      t.action === "element" &&
      t.value &&
      !/[ \t\r\n\f]/.test(t.value) &&
      /\s/.test(t.value)
    ) {
      // css-select rejects any JS `\s` (e.g. U+00A0, U+2003) inside `~=` / `.class`,
      // whereas HTML splits token lists on ASCII whitespace `[ \t\r\n\f]` only.
      names.add("-h2f-attr-tok");
      const ig = t.ignoreCase === true ? "1" : "0";
      return { type: "pseudo", name: "-h2f-attr-tok", data: `${t.name}\0${ig}\0${t.value}` } as unknown as Selector;
    }
    return t;
  });
}

const pseudoFns: Record<string, any> = {};
function pseudoFor(name: string, hasArg: boolean): any {
  const key = name + (hasArg ? "(" : "");
  if (pseudoFns[key]) return pseudoFns[key];
  const dom = DOM_PSEUDOS[name];
  let fn: any;
  if (hasArg) fn = dom ? (el: Element, v: string) => dom(el, v) : (_el: Element, _v: string) => false;
  else if (dom) fn = (el: Element) => dom(el);
  else if (FORCEABLE.has(name)) fn = (el: Element) => !!FORCE?.states.get(el)?.has(name);
  else if (AT_REST_FALSE.has(name) || name.startsWith("-internal-") || name.startsWith("-webkit-")) fn = (_el: Element) => false;
  else return null;
  pseudoFns[key] = fn;
  return fn;
}
const BUILTIN = new Set(["empty", "first-child", "last-child", "only-child", "first-of-type", "last-of-type", "only-of-type", "nth-child", "nth-last-child", "nth-of-type",
  "nth-last-of-type", "root", "scope", "checked", "disabled", "enabled", "required", "optional", "selected", "contains", "icontains"]);

/** (Selectors 4, HTML "case-sensitivity of selectors") css-select lowercases an attribute selector's name in an HTML
 *  document. An HTML element's attribute names are lowercase already. A foreign (SVG, MathML) element keeps parse5's
 *  adjusted names (viewBox, preserveAspectRatio), and Chrome compares the name ASCII case-insensitively for it
 *  (Blink's AnyAttributeMatches; probed, Chrome 156): the exact name first, then any case. Values keep their own rule. */
const XHTML_NS = "http://www.w3.org/1999/xhtml";
export function attrValue(el: Element, name: string): string | undefined {
  const a = (el as any).attribs as Record<string, string> | undefined;
  if (!a) return undefined;
  const v = a[name];
  const ns = (el as any).namespace;
  if (v !== undefined || !ns || ns === XHTML_NS) return v;
  const want = name.toLowerCase();
  for (const k in a) if (k.toLowerCase() === want) return a[k];
  return undefined;
}
/** Type selectors likewise: css-select lowercases the selector's name, and Chrome matches a foreign element's name
 *  (foreignObject, linearGradient) in any case in an HTML document. */
export function nameOf(el: Element): string {
  const ns = (el as any).namespace;
  return ns && ns !== XHTML_NS ? el.name.toLowerCase() : el.name;
}
function findOneFast(isMatch: (el: any) => boolean, nodes: any, shouldRecurse = true): any {
  const list = Array.isArray(nodes) ? nodes : [nodes];
  for (let i = 0; i < list.length; i++) {
    const node = list[i];
    if (isTag(node) && isMatch(node)) return node;
    if (shouldRecurse && node && node.children && node.children.length > 0) {
      const found = findOneFast(isMatch, node.children, true);
      if (found) return found;
    }
  }
  return null;
}
function existsOneFast(isMatch: (el: any) => boolean, nodes: any): boolean {
  return findOneFast(isMatch, nodes, true) !== null;
}
const ADAPTER = {
  isTag, existsOne: existsOneFast, getChildren: DomUtils.getChildren, getName: nameOf,
  getParent: DomUtils.getParent, getSiblings: DomUtils.getSiblings, prevElementSibling: DomUtils.prevElementSibling,
  getText: DomUtils.getText, removeSubsets: DomUtils.removeSubsets, findAll: DomUtils.findAll, findOne: findOneFast,
  getAttributeValue: attrValue, hasAttrib: (el: Element, name: string) => attrValue(el, name) !== undefined,
};

/** Compiles one selector list. Selectors with a pseudo-element page.json doesn't keep, or a pseudo-class not read here, are dropped (with why). */
const NS_KEY: Record<string, string> = { "http://www.w3.org/1999/xhtml": "html", "http://www.w3.org/2000/svg": "svg", "http://www.w3.org/1998/Math/MathML": "math" };
/** A sheet's default namespace (@namespace "url"): every compound, the implied universal selector too, matches only
 * elements in it (Selectors 4 6.2), inside :not() and :is() as well. */
function withNamespace(sel: Selector[], key: string): Selector[] {
  const mark = { type: "pseudo", name: "-h2f-ns", data: key } as unknown as Selector;
  const out: Selector[] = [];
  for (const t of sel) {
    if (isCombinator(t)) { out.push(mark, t); continue; }
    if (t.type === "pseudo" && Array.isArray(t.data)) { out.push({ ...t, data: t.data.map((s) => withNamespace(s, key)) } as Selector); continue; }
    out.push(t);
  }
  out.push(mark);
  return out;
}
function keyOfRightmost(sel: Selector[]): SelKey {
  let start = 0;
  for (let i = sel.length - 1; i >= 0; i--) {
    if (isCombinator(sel[i]!)) { start = i + 1; break; }
  }
  let id: string | null = null;
  let cls: string | null = null;
  let tag: string | null = null;
  for (let i = start; i < sel.length; i++) {
    const t = sel[i]!;
    if (t.type === "attribute" && t.ignoreCase !== true && t.value) {
      if (t.name === "id" && t.action === "equals") { id = t.value; break; }
      if (t.name === "class" && t.action === "element") {
        if (!cls || t.value.length > cls.length) cls = t.value;
      }
    } else if (t.type === "tag" && t.name) {
      tag = t.name.toLowerCase();
    }
  }
  if (id) return { kind: "id", value: id };
  if (cls) return { kind: "class", value: cls };
  if (tag) return { kind: "tag", value: tag };
  return { kind: "any", value: "" };
}

const COMPILE_CACHE = new Map<string, CompileResult>();
const COMPILE_CACHE_MAX = 50000;

function compileSingle(
  sel0: Selector[],
  ns: string | null = null,
): { ok?: Compiled; dropped?: { text: string; why: string } } {
  const one = stringifyish(sel0);
  let sel = sel0;
  let pseudo: string | null = null;
  const last = sel[sel.length - 1];
  if (last && (last.type === "pseudo-element" || (last.type === "pseudo" && LEGACY_PSEUDO_EL.has(last.name) && last.data === null))) {
    // ::-webkit-input-placeholder is Chrome's name for ::placeholder (one pseudo-element, either selector)
    pseudo = last.name === "-webkit-input-placeholder" ? "placeholder" : PART_OF[last.name] ? "part:" + PART_OF[last.name] : last.name;
    sel = sel.slice(0, -1);
    if (!sel.length || isCombinator(sel[sel.length - 1]!)) sel = [...sel, { type: "universal", namespace: null } as Selector];
  }
  if (sel.some((t) => t.type === "pseudo-element")) return { dropped: { text: one, why: "pseudo-element inside a selector" } };
  if (pseudo && !KEPT_PSEUDO.has(pseudo) && !pseudo.startsWith("part:")) {
    return { dropped: { text: one, why: "::" + pseudo + " is not a part page.json keeps" } };
  }
  const names = new Set<string>();
  let rw: Selector[];
  try { rw = rewrite(sel, names); } catch (e) { return { dropped: { text: one, why: "selector not parsed: " + (e as Error).message } }; }
  // Compute specificity after forgiving :is()/:where() filtering so dropped branches do not inflate specificity.
  const spec = specOf(pseudo ? [...rw, { type: "pseudo-element", name: pseudo } as unknown as Selector] : rw);
  if (ns) rw = withNamespace(rw, NS_KEY[ns] ?? ns);
  const pseudos: Record<string, any> = {};
  let unknown: string | null = null;
  collectPseudos(rw, (name, hasArg) => {
    if (BUILTIN.has(name) && !DOM_PSEUDOS[name]) return;
    const fn = pseudoFor(name, hasArg);
    if (fn) pseudos[name] = fn;
    else unknown = name;
  });
  if (unknown) return { dropped: { text: one, why: ":" + unknown + " is not read" } };
  try {
    const test = compile([rw], { pseudos, xmlMode: false, cacheResults: false, adapter: ADAPTER as any }) as unknown as (el: Element) => boolean;
    return { ok: { test, spec, pseudo, text: one, key: keyOfRightmost(rw), tokens: sel0, ns } };
  } catch (e) {
    return { dropped: { text: one, why: (e as Error).message } };
  }
}

export function compileTokens(sel0: Selector[], ns: string | null = null): Compiled | null {
  return compileSingle(sel0, ns).ok ?? null;
}

export function compileList(text: string, ns: string | null = null): CompileResult {
  const cacheKey = (ns ?? "") + "\0" + text;
  const cached = COMPILE_CACHE.get(cacheKey);
  if (cached !== undefined) return cached;
  const out: CompileResult = { ok: [], dropped: [] };
  let list: Selector[][];
  try { list = cssWhatParse(text); } catch (e) { out.dropped.push({ text, why: "selector not parsed: " + (e as Error).message }); return out; }
  for (const sel0 of list) {
    const res = compileSingle(sel0, ns);
    if (res.ok) out.ok.push(res.ok);
    else if (res.dropped) out.dropped.push(res.dropped);
  }
  if (COMPILE_CACHE.size >= COMPILE_CACHE_MAX) COMPILE_CACHE.clear();
  COMPILE_CACHE.set(cacheKey, out);
  return out;
}
function collectPseudos(sel: Selector[], f: (name: string, hasArg: boolean) => void) {
  for (const t of sel) {
    if (t.type !== "pseudo") continue;
    if (Array.isArray(t.data)) { for (const s of t.data) collectPseudos(s, f); continue; }
    f(t.name, t.data !== null && t.data !== undefined);
  }
}
export const isCombinator = (t: Selector): boolean =>
  ["descendant", "child", "sibling", "adjacent", "parent", "column-combinator"].includes(t.type);
function escapeCssIdent(value: string): string {
  let out = "";
  for (let i = 0; i < value.length; i++) {
    const ch = value[i]!;
    const code = value.charCodeAt(i);
    if (code === 0) {
      out += "\uFFFD";
    } else if (
      (code >= 0x01 && code <= 0x1f) ||
      code === 0x7f ||
      (code >= 0x80 && /\s/.test(ch)) ||
      (i === 0 && code >= 0x30 && code <= 0x39) ||
      (i === 1 && code >= 0x30 && code <= 0x39 && value.charCodeAt(0) === 0x2d)
    ) {
      out += `\\${code.toString(16)} `;
    } else if (i === 0 && value.length === 1 && ch === "-") {
      out += "\\-";
    } else if (
      code >= 0x80 ||
      ch === "-" ||
      ch === "_" ||
      (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5a) ||
      (code >= 0x61 && code <= 0x7a)
    ) {
      out += ch;
    } else {
      out += `\\${ch}`;
    }
  }
  return out;
}

function escapeQuoted(value: string, extra?: Set<string>): string {
  let out = "";
  for (let i = 0; i < value.length; i++) {
    const ch = value[i]!;
    const code = value.charCodeAt(i);
    if (code === 0) out += "\uFFFD";
    else if ((code >= 0x01 && code <= 0x1f) || code === 0x7f) out += `\\${code.toString(16)} `;
    else if (ch === "\\" || ch === '"' || (extra && extra.has(ch))) out += `\\${ch}`;
    else out += ch;
  }
  return out;
}

const PSEUDO_VALUE_EXTRA = new Set(["(", ")"]);

function nsPrefix(ns: string | null | undefined): string {
  if (ns === null || ns === undefined) return "";
  if (ns === "*") return "*|";
  return `${escapeCssIdent(ns)}|`;
}

function stringifyToken(token: Selector, index: number, array: Selector[]): string {
  switch (token.type) {
    case "child": return index === 0 ? "> " : " > ";
    case "parent": return index === 0 ? "< " : " < ";
    case "sibling": return index === 0 ? "~ " : " ~ ";
    case "adjacent": return index === 0 ? "+ " : " + ";
    case "descendant": return " ";
    case "column-combinator": return index === 0 ? "|| " : " || ";
    case "universal":
      return `${nsPrefix(token.namespace)}*`;
    case "tag":
      return `${nsPrefix(token.namespace)}${escapeCssIdent(token.name)}`;
    case "pseudo-element":
      return `::${escapeCssIdent(token.name)}${token.data === null ? "" : `(${escapeQuoted(token.data, PSEUDO_VALUE_EXTRA)})`}`;
    case "pseudo":
      return `:${escapeCssIdent(token.name)}${
        token.data === null
          ? ""
          : `(${typeof token.data === "string" ? escapeQuoted(token.data, PSEUDO_VALUE_EXTRA) : token.data.map(stringifySel).join(", ")})`
      }`;
    case "attribute": {
      if (token.name === "id" && token.action === "equals" && token.ignoreCase === "quirks" && !token.namespace) {
        return `#${escapeCssIdent(token.value)}`;
      }
      if (token.name === "class" && token.action === "element" && token.ignoreCase === "quirks" && !token.namespace) {
        return `.${escapeCssIdent(token.value)}`;
      }
      const name = `${nsPrefix(token.namespace)}${escapeCssIdent(token.name)}`;
      if (token.action === "exists") return `[${name}]`;
      const op: Record<string, string> = {
        equals: "=", element: "~=", start: "^=", end: "$=", any: "*=", not: "!=", hyphen: "|=",
      };
      const ig = token.ignoreCase === true ? " i" : token.ignoreCase === false ? " s" : "";
      return `[${name}${op[token.action] ?? "="}"${escapeQuoted(token.value)}"${ig}]`;
    }
    default:
      return cssWhatStringify([[token]]);
  }
}

export function stringifySel(sel: Selector[]): string {
  return sel.map((t, i, arr) => stringifyToken(t, i, arr)).join("");
}

function stringifyish(sel: Selector[]): string {
  try { return stringifySel(sel); } catch { return "?"; }
}
export { isElement, elementChildren };
