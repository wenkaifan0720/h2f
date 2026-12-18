// Pure UI-JSX attribute, inline style, and HTML serialization helpers.

const UNITLESS_PROPS = new Set([
  "animation-iteration-count",
  "aspect-ratio",
  "border-image-outset",
  "border-image-slice",
  "border-image-width",
  "box-flex",
  "box-flex-group",
  "box-ordinal-group",
  "column-count",
  "fill-opacity",
  "flex",
  "flex-grow",
  "flex-negative",
  "flex-order",
  "flex-positive",
  "flex-shrink",
  "flood-opacity",
  "font-weight",
  "grid-area",
  "grid-column",
  "grid-column-end",
  "grid-column-span",
  "grid-column-start",
  "grid-row",
  "grid-row-end",
  "grid-row-span",
  "grid-row-start",
  "line-clamp",
  "line-height",
  "opacity",
  "order",
  "orphans",
  "scale",
  "stop-opacity",
  "stroke-miterlimit",
  "stroke-opacity",
  "tab-size",
  "widows",
  "z-index",
  "zoom",
]);

const VALID_CSS_PROP_RX = /^(?:--[a-zA-Z0-9_-]+|-?[a-z][a-z0-9-]*)$/;
export const VALID_HTML_ATTR_RX = /^[a-zA-Z_:][a-zA-Z0-9_.:-]*$/;
export const VALID_TAG_RX = /^[a-z][a-z0-9:-]*$/i;

export const FORBIDDEN_INTRINSIC_TAGS = new Set([
  "script",
  "object",
  "embed",
  "applet",
  "iframe",
  "frame",
  "frameset",
  "base",
]);

export const HTML_BOOLEAN_ATTRS = new Set([
  "allowfullscreen",
  "async",
  "autofocus",
  "autoplay",
  "checked",
  "controls",
  "default",
  "defer",
  "disabled",
  "formnovalidate",
  "hidden",
  "inert",
  "ismap",
  "itemscope",
  "loop",
  "multiple",
  "muted",
  "nomodule",
  "novalidate",
  "open",
  "playsinline",
  "readonly",
  "required",
  "reversed",
  "selected",
]);

export const ENUMERATED_BOOLEAN_ATTRS = new Set([
  "contenteditable",
  "draggable",
  "spellcheck",
  "focusable",
  "autocorrect",
]);

const HTML_ATTR_RENAMES: Record<string, string> = {
  className: "class",
  htmlFor: "for",
  tabIndex: "tabindex",
  readOnly: "readonly",
  colSpan: "colspan",
  rowSpan: "rowspan",
  maxLength: "maxlength",
  minLength: "minlength",
  autoComplete: "autocomplete",
  autoFocus: "autofocus",
  autoPlay: "autoplay",
  contentEditable: "contenteditable",
  crossOrigin: "crossorigin",
  dateTime: "datetime",
  encType: "enctype",
  formAction: "formaction",
  formEncType: "formenctype",
  formMethod: "formmethod",
  formNoValidate: "formnovalidate",
  formTarget: "formtarget",
  noValidate: "novalidate",
  playsInline: "playsinline",
  referrerPolicy: "referrerpolicy",
  spellCheck: "spellcheck",
  srcDoc: "srcdoc",
  srcSet: "srcset",
  useMap: "usemap",
  defaultValue: "value",
  defaultChecked: "checked",
  popoverTarget: "popovertarget",
  popoverTargetAction: "popovertargetaction",
  closedBy: "closedby",
};

const SVG_PRESERVE_CASE = new Set([
  "viewBox",
  "preserveAspectRatio",
  "gradientUnits",
  "gradientTransform",
  "patternUnits",
  "patternContentUnits",
  "patternTransform",
  "clipPathUnits",
  "maskUnits",
  "maskContentUnits",
  "filterUnits",
  "primitiveUnits",
  "markerUnits",
  "markerWidth",
  "markerHeight",
  "refX",
  "refY",
  "stdDeviation",
  "baseFrequency",
  "numOctaves",
  "surfaceScale",
  "specularConstant",
  "specularExponent",
  "diffuseConstant",
  "kernelMatrix",
  "targetX",
  "targetY",
  "edgeMode",
  "spreadMethod",
  "startOffset",
  "textLength",
  "lengthAdjust",
  "pathLength",
  "tableValues",
  "stitchTiles",
  "xChannelSelector",
  "yChannelSelector",
  "calcMode",
  "keyTimes",
  "keySplines",
  "repeatCount",
  "repeatDur",
]);

const SVG_ATTR_RENAMES: Record<string, string> = {
  className: "class",
  xlinkHref: "href",
  xmlLang: "xml:lang",
  xmlSpace: "xml:space",
  xmlnsXlink: "xmlns:xlink",
};

export const VOID_HTML_TAGS = new Set([
  "area",
  "base",
  "br",
  "col",
  "embed",
  "hr",
  "img",
  "input",
  "link",
  "meta",
  "param",
  "source",
  "track",
  "wbr",
]);

export function cssPropName(raw: string): string {
  if (raw.startsWith("--")) return raw;
  let kebab = raw.replace(/[A-Z]/g, (ch) => `-${ch.toLowerCase()}`);
  if (/^(?:webkit|moz|ms|o)-/.test(kebab)) kebab = `-${kebab}`;
  return kebab;
}

export function isUnitlessCssProp(prop: string): boolean {
  if (prop.startsWith("--")) return true;
  if (UNITLESS_PROPS.has(prop)) return true;
  const unprefixed = prop.replace(/^-(?:webkit|moz|ms|o)-/, "");
  return unprefixed !== prop && UNITLESS_PROPS.has(unprefixed);
}

/** Validates that a React style-object string value represents a single CSS
 *  declaration value (no unquoted `;`, `{`, `}`, comments, or newlines that
 *  could inject extra declarations), while preserving quoted strings and
 *  `url(...)` (including `url(data:image/svg+xml;base64,...)`). */
export function isSafeSingleCssValue(val: string): boolean {
  let quote = "";
  let inUrl = false;
  let parenDepth = 0;
  for (let i = 0; i < val.length; i++) {
    const c = val[i]!;
    if (c === "\0" || c === "\r" || c === "\n") return false;
    if (quote) {
      if (c === "\\") {
        i++;
        continue;
      }
      if (c === quote) quote = "";
      continue;
    }
    if (c === '"' || c === "'") {
      quote = c;
      continue;
    }
    if (c === "/" && val[i + 1] === "*") {
      // Disallow CSS comments in style object values to prevent comment-based injection.
      return false;
    }
    if (!inUrl && (c === "u" || c === "U") && /^url\(/i.test(val.slice(i, i + 4))) {
      inUrl = true;
      parenDepth = 1;
      i += 3;
      continue;
    }
    if (inUrl) {
      if (c === "(") parenDepth++;
      else if (c === ")") {
        parenDepth--;
        if (parenDepth === 0) inUrl = false;
      }
      continue;
    }
    if (c === ";" || c === "{" || c === "}") return false;
  }
  return quote === "" && !inUrl;
}

export function styleObjectToCss(obj: Record<string, unknown>): string {
  const decls: string[] = [];
  for (const [rawKey, rawVal] of Object.entries(obj)) {
    if (rawVal === null || rawVal === undefined || rawVal === false) continue;
    const prop = cssPropName(rawKey);
    if (!VALID_CSS_PROP_RX.test(prop)) continue;
    if (typeof rawVal === "number") {
      if (!Number.isFinite(rawVal)) continue;
      if (rawVal === 0 || isUnitlessCssProp(prop)) {
        decls.push(`${prop}: ${rawVal}`);
      } else {
        decls.push(`${prop}: ${rawVal}px`);
      }
    } else if (typeof rawVal === "string") {
      const trimmed = rawVal.trim();
      if (trimmed !== "" && isSafeSingleCssValue(trimmed)) {
        decls.push(`${prop}: ${trimmed}`);
      }
    }
  }
  return decls.join("; ");
}

export function jsxAttrToHtml(name: string, inSvg: boolean): string | null {
  if (name === "key" || name === "ref" || name === "children" || name === "dangerouslySetInnerHTML") {
    return null;
  }
  // Never emit raw inline HTML event attributes (`onclick`, `onload`, etc.).
  if (/^on[a-z]/i.test(name)) return null;
  let out: string;
  if (inSvg) {
    if (name in SVG_ATTR_RENAMES) out = SVG_ATTR_RENAMES[name]!;
    else if (SVG_PRESERVE_CASE.has(name)) out = name;
    else if (name.startsWith("data-") || name.startsWith("aria-")) out = name.toLowerCase();
    else out = name.replace(/[A-Z]/g, (ch) => `-${ch.toLowerCase()}`);
  } else if (name in HTML_ATTR_RENAMES) {
    out = HTML_ATTR_RENAMES[name]!;
  } else if (name.startsWith("data-") || name.startsWith("aria-")) {
    out = name.toLowerCase();
  } else {
    out = name.toLowerCase();
  }
  if (/^on[a-z]/i.test(out)) return null;
  if (!VALID_HTML_ATTR_RX.test(out)) return null;
  return out;
}

export function escapeHtmlText(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

/** Serializes raw CSS text placed inside a `<style>...</style>` element:
 *  preserves CSS combinators (`>`, `&`, `~`) while neutralizing any HTML5
 *  RAWTEXT `</style` closing tag sequence (case-insensitive). */
export function serializeRawStyleText(css: string): string {
  return css.replace(/<\/(?=style(?=[\s/>]|$))/gi, "<\\/");
}

export function escapeHtmlAttr(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/"/g, "&quot;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}
