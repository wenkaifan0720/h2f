// Pure UI-JSX attribute, inline style, and HTML serialization helpers.

const UNITLESS_PROPS = new Set([
  "animation-iteration-count",
  "aspect-ratio",
  "border-image-outset",
  "border-image-slice",
  "border-image-width",
  "box-flex",
  "column-count",
  "fill-opacity",
  "flex",
  "flex-grow",
  "flex-shrink",
  "flood-opacity",
  "font-weight",
  "grid-area",
  "grid-column",
  "grid-column-end",
  "grid-column-start",
  "grid-row",
  "grid-row-end",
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
  "-webkit-line-clamp",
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

export function styleObjectToCss(obj: Record<string, unknown>): string {
  const decls: string[] = [];
  for (const [rawKey, rawVal] of Object.entries(obj)) {
    if (rawVal === null || rawVal === undefined || rawVal === false) continue;
    const prop = cssPropName(rawKey);
    if (typeof rawVal === "number") {
      if (!Number.isFinite(rawVal)) continue;
      if (rawVal === 0 || prop.startsWith("--") || UNITLESS_PROPS.has(prop)) {
        decls.push(`${prop}: ${rawVal}`);
      } else {
        decls.push(`${prop}: ${rawVal}px`);
      }
    } else if (typeof rawVal === "string") {
      const trimmed = rawVal.trim();
      if (trimmed !== "") decls.push(`${prop}: ${trimmed}`);
    }
  }
  return decls.join("; ");
}

export function jsxAttrToHtml(name: string, inSvg: boolean): string | null {
  if (name === "key" || name === "ref" || name === "children" || name === "dangerouslySetInnerHTML") {
    return null;
  }
  if (inSvg) {
    if (name in SVG_ATTR_RENAMES) return SVG_ATTR_RENAMES[name]!;
    if (SVG_PRESERVE_CASE.has(name)) return name;
    if (name.startsWith("data-") || name.startsWith("aria-")) return name.toLowerCase();
    return name.replace(/[A-Z]/g, (ch) => `-${ch.toLowerCase()}`);
  }
  if (name in HTML_ATTR_RENAMES) return HTML_ATTR_RENAMES[name]!;
  if (name.startsWith("data-") || name.startsWith("aria-")) return name.toLowerCase();
  return name.toLowerCase();
}

export function escapeHtmlText(text: string): string {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

export function escapeHtmlAttr(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/"/g, "&quot;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}
