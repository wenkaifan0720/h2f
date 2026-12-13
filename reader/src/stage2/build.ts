// Stage 1-2 builder: HTML/CSS -> h2f.styled-source/0.2 without browser or width sampling.
// Implements R/p0/STAGE2.md and R/p0/stage2.schema.json.

import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { dirname, resolve as resolvePath } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { decodeHTMLStrict } from "entities";
import postcss, { type AtRule, type ChildNode as CssNode, type Declaration, type Root, type Rule as CssRule } from "postcss";

import { INHERITED, initialOf } from "../computed.ts";
import { expand } from "../expand.ts";
import INITIAL from "../initial.json" with { type: "json" };
import UA_CSS_TEXT from "../ua.css" with { type: "text" };
import { Messages } from "../messages.ts";
import { type AnyNode, type Document, type Element, attr, isElement, isText, isXhtmlPath, parseHtml, parseXhtml, tagOf } from "../parse.ts";
import { validRegistration } from "../registered.ts";
import { compileList, type Compiled } from "../selectors.ts";
import { LAYER_NONE, splitTop } from "../sheets.ts";
import type {
  ComparisonOp,
  ConditionRecord,
  DeclarationRecord,
  DefaultsTable,
  ElementAttribute,
  EnvironmentInput,
  LayoutRequest,
  NodeOrigin,
  Predicate,
  PropertyCandidates,
  PropertyRegistration,
  ProvisionalUse,
  PseudoContentItem,
  PseudoRecord,
  Resource,
  RuleRecord,
  SheetOrigin,
  Span,
  Stage2Node,
  StyleCandidate,
  StyleRecord,
  StyleSheetRecord,
  StyledSource,
  TextSegment,
  ValueExpression,
  ValueRecord,
  VariableBinding,
} from "./types.ts";

const UA_CSS_PATH = resolvePath(dirname(fileURLToPath(import.meta.url)), "..", "ua.css");
const HTML_NS = "http://www.w3.org/1999/xhtml";
const SVG_NS = "http://www.w3.org/2000/svg";
const MATHML_NS = "http://www.w3.org/1998/Math/MathML";

const STATE_PSEUDOS = new Set([
  "hover",
  "active",
  "focus",
  "focus-visible",
  "focus-within",
  "checked",
  "disabled",
  "enabled",
  "visited",
  "link",
  "target",
  "open",
  "popover-open",
  "placeholder-shown",
  "valid",
  "invalid",
  "indeterminate",
]);

const DEFAULT_KEY_INPUTS = {
  styleVersion: "style.version",
  overlayVersions: "overlay.versions",
  availableInline: "layout.availableInline",
  availableBlock: "layout.availableBlock",
  axes: "layout.axes",
  percentageBasis: "layout.percentageBasis",
  exclusionSpace: "layout.exclusionSpace",
  exclusions: "layout.exclusions",
  fragmentainer: "layout.fragmentainer",
  sizingPass: "layout.sizingPass",
  environmentSnapshot: "env.snapshot",
  historyVersions: "history.versions",
  dependencyVersions: "dep.versions",
};

export interface Stage2Options {
  siteRoot?: string;
  uaCssPath?: string;
}

export interface Stage2Result {
  styledSource: StyledSource;
  defaults: DefaultsTable;
  messages: Messages;
}

function sha256Hex(buf: Buffer | string): string {
  return createHash("sha256").update(buf).digest("hex");
}

/** Build the complete defaults table ({ initial, inherits }) from initial.json + INHERITED. */
export function buildDefaultsTable(): DefaultsTable {
  const out: DefaultsTable = {};
  const initRecord = INITIAL as Record<string, string>;
  for (const prop of Object.keys(initRecord).sort()) {
    out[prop] = {
      initial: initialOf(prop),
      inherits: INHERITED.has(prop),
    };
  }
  return out;
}

/** Precompute UTF-16 code-unit index -> UTF-8 byte offset table for exact source byte spans. */
function buildUtf16ToByteTable(src: string): Uint32Array {
  const table = new Uint32Array(src.length + 1);
  let bytePos = 0;
  for (let i = 0; i < src.length; i++) {
    table[i] = bytePos;
    const cp = src.charCodeAt(i);
    if (cp < 0x80) {
      bytePos += 1;
    } else if (cp < 0x800) {
      bytePos += 2;
    } else if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < src.length) {
      const next = src.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        // Surrogate pair: 4 UTF-8 bytes across 2 UTF-16 code units.
        table[i + 1] = bytePos;
        bytePos += 4;
        i++;
        continue;
      }
      bytePos += 3;
    } else {
      bytePos += 3;
    }
  }
  table[src.length] = bytePos;
  return table;
}

/** Map decoded UTF-16 text back to exact UTF-8 byte spans in the raw HTML resource. */
function buildTextSegments(
  rawHtml: string,
  utf16ToByte: Uint32Array,
  rawStartU16: number,
  rawEndU16: number,
  decoded: string,
  resourceId: string,
  rawTextElement: boolean,
): TextSegment[] {
  if (decoded.length === 0) return [];
  const clampStart = Math.max(0, Math.min(rawStartU16, rawHtml.length));
  const clampEnd = Math.max(clampStart, Math.min(rawEndU16, rawHtml.length));

  if (rawTextElement) {
    return [
      {
        utf16: [0, decoded.length],
        source: {
          resource: resourceId,
          bytes: [utf16ToByte[clampStart]!, utf16ToByte[clampEnd]!],
        },
      },
    ];
  }

  // Scan raw slice token by token (entity references &...; or single code points) and match decoded text.
  const rawSlice = rawHtml.slice(clampStart, clampEnd);
  const segments: TextSegment[] = [];
  let r = 0;
  let d = 0;
  let failed = false;

  while (d < decoded.length && r < rawSlice.length) {
    if (rawSlice[r] === "&") {
      const m = /^&(?:#x[0-9a-fA-F]+;|#[0-9]+;|[a-zA-Z][a-zA-Z0-9]+;)/.exec(rawSlice.slice(r));
      if (m) {
        const entity = m[0];
        const unescaped = decodeHTMLStrict(entity);
        if (decoded.startsWith(unescaped, d)) {
          segments.push({
            utf16: [d, d + unescaped.length],
            source: {
              resource: resourceId,
              bytes: [utf16ToByte[clampStart + r]!, utf16ToByte[clampStart + r + entity.length]!],
            },
          });
          r += entity.length;
          d += unescaped.length;
          continue;
        }
      }
    }
    // Handle CRLF -> LF normalization done by HTML parser.
    if (rawSlice[r] === "\r" && rawSlice[r + 1] === "\n" && decoded[d] === "\n") {
      segments.push({
        utf16: [d, d + 1],
        source: {
          resource: resourceId,
          bytes: [utf16ToByte[clampStart + r]!, utf16ToByte[clampStart + r + 2]!],
        },
      });
      r += 2;
      d += 1;
      continue;
    }
    const chLen = rawSlice.charCodeAt(r) >= 0xd800 && rawSlice.charCodeAt(r) <= 0xdbff && r + 1 < rawSlice.length ? 2 : 1;
    if (rawSlice.slice(r, r + chLen) === decoded.slice(d, d + chLen)) {
      segments.push({
        utf16: [d, d + chLen],
        source: {
          resource: resourceId,
          bytes: [utf16ToByte[clampStart + r]!, utf16ToByte[clampStart + r + chLen]!],
        },
      });
      r += chLen;
      d += chLen;
    } else {
      failed = true;
      break;
    }
  }

  if (failed || d !== decoded.length) {
    return [
      {
        utf16: [0, decoded.length],
        source: {
          resource: resourceId,
          bytes: [utf16ToByte[clampStart]!, utf16ToByte[clampEnd]!],
        },
      },
    ];
  }

  return segments;
}

/** Specificity triple [a, b, c] from selector text (Selectors Level 4). */
function computeSpecificityTuple(sel: string): [number, number, number] {
  let s = sel.replace(/"(?:\\.|[^"])*"|'(?:\\.|[^'])*'/g, '""');
  // Remove functional pseudo-classes we don't double-count inside simple regex pass.
  let a = 0;
  let b = 0;
  let c = 0;

  // ID selectors (#foo)
  s = s.replace(/#[a-zA-Z_-][\w-]*/g, () => {
    a++;
    return "";
  });
  // Attribute selectors ([...])
  s = s.replace(/\[[^\]]*\]/g, () => {
    b++;
    return "";
  });
  // Pseudo-elements (::before, ::after, etc.)
  s = s.replace(/::[a-zA-Z_-][\w-]*(?:\([^)]*\))?/g, () => {
    c++;
    return "";
  });
  // Pseudo-classes (:hover, :root, :nth-child(...))
  s = s.replace(/:[a-zA-Z_-][\w-]*(?:\([^)]*\))?/g, (m) => {
    const lower = m.toLowerCase();
    if (lower.startsWith(":where(")) return "";
    b++;
    return "";
  });
  // Class selectors (.foo)
  s = s.replace(/\.[a-zA-Z_-][\w-]*/g, () => {
    b++;
    return "";
  });
  // Type selectors (div, main, span; exclude universal *)
  s = s.replace(/(?:^|[\s>+~,(])([a-zA-Z_][\w-]*)/g, () => {
    c++;
    return " ";
  });

  return [a, b, c];
}

/** Extract trailing/inline state pseudo-classes from a single selector while preserving base matching selector. */
function splitStatePseudos(singleSelector: string): { baseSelector: string; states: string[] } {
  const states: string[] = [];
  const base = singleSelector.replace(/:([a-z-]+)(?![(\w-])/gi, (whole, name: string) => {
    const lower = name.toLowerCase();
    if (STATE_PSEUDOS.has(lower)) {
      if (!states.includes(lower)) states.push(lower);
      return "";
    }
    return whole;
  });
  return { baseSelector: base.trim() || "*", states };
}

interface ParsedRule {
  ruleId: string;
  sheetId: string;
  origin: SheetOrigin;
  layer: string | null;
  layerIndex: number;
  srcOrder: number;
  ruleSpan: Span;
  selectorText: string;
  compiled: {
    text: string;
    base: Compiled;
    states: string[];
    specificity: [number, number, number];
  }[];
  decls: {
    rawName: string;
    rawValue: string;
    important: boolean;
    span: Span;
    tokens: string;
  }[];
  enclosingCondIds: string[];
  containerSpecs: {
    name: string | null;
    feature: string;
    comparison: ComparisonOp;
    operandCss: string | null;
    span: Span;
  }[];
}

function classifyDimension(val: string, prop: string): { dimension: string; percentageBasis: string | null } {
  const v = val.trim();
  if (/^-?(?:\d+\.?\d*|\.\d+)%$/.test(v)) {
    const basis =
      /width|left|right|inline|margin|padding/.test(prop)
        ? "containing-block-inline-size"
        : /height|top|bottom|block/.test(prop)
          ? "containing-block-block-size"
          : prop === "font-size"
            ? "parent-font-size"
            : "property-defined";
    return { dimension: "percentage", percentageBasis: basis };
  }
  if (/^-?(?:\d+\.?\d*|\.\d+)(?:px|em|rem|ch|ex|vw|vh|vmin|vmax|svw|svh|lvw|lvh|dvw|dvh|cqw|cqh|cqi|cqb|cqmin|cqmax|cm|mm|in|pt|pc)$/i.test(v)) {
    return { dimension: "length", percentageBasis: null };
  }
  if (/^#[0-9a-fA-F]{3,8}$|^rgba?\(|^hsla?\(|^oklch\(|^oklab\(|^color\(|^color-mix\(/i.test(v)) {
    return { dimension: "color", percentageBasis: null };
  }
  if (/^-?(?:\d+\.?\d*|\.\d+)$/.test(v)) {
    return { dimension: "number", percentageBasis: null };
  }
  if (/^["'].*["']$/.test(v)) {
    return { dimension: "string", percentageBasis: null };
  }
  if (/^[a-zA-Z_-][a-zA-Z0-9_-]*$/.test(v)) {
    return { dimension: "keyword", percentageBasis: null };
  }
  return { dimension: "other", percentageBasis: null };
}

/** Find top-level var(--name[, fallback]) calls with character offsets inside a value string. */
function findVarCalls(val: string): { name: string; fallback: string | null; start: number; end: number }[] {
  const out: { name: string; fallback: string | null; start: number; end: number }[] = [];
  const lower = val.toLowerCase();
  let i = 0;
  while (i < val.length) {
    const idx = lower.indexOf("var(", i);
    if (idx < 0) break;
    let depth = 1;
    let j = idx + 4;
    let comma = -1;
    let quote: string | null = null;
    while (j < val.length && depth > 0) {
      const ch = val[j]!;
      if (quote) {
        if (ch === "\\") j++;
        else if (ch === quote) quote = null;
      } else if (ch === '"' || ch === "'") {
        quote = ch;
      } else if (ch === "(") {
        depth++;
      } else if (ch === ")") {
        depth--;
        if (depth === 0) break;
      } else if (ch === "," && depth === 1 && comma < 0) {
        comma = j;
      }
      j++;
    }
    if (depth === 0) {
      const inner = val.slice(idx + 4, j);
      const name = (comma >= 0 ? val.slice(idx + 4, comma) : inner).trim();
      const fallback = comma >= 0 ? val.slice(comma + 1, j).trim() : null;
      if (name.startsWith("--")) {
        out.push({ name, fallback, start: idx, end: j + 1 });
      }
      i = j + 1;
    } else {
      break;
    }
  }
  return out;
}

/** Read HTML/CSS source into a complete h2f.styled-source/0.2 Stage 2 document. */
export function readStyledSource(htmlPath: string, opts: Stage2Options = {}): Stage2Result {
  const absHtml = resolvePath(htmlPath);
  const rawBuf = readFileSync(absHtml);
  const rawHtml = rawBuf.toString("utf8");
  const htmlSha = sha256Hex(rawBuf);
  const utf16ToByte = buildUtf16ToByteTable(rawHtml);

  const uaPath = opts.uaCssPath ? resolvePath(opts.uaCssPath) : UA_CSS_PATH;
  const uaBuf = opts.uaCssPath ? readFileSync(uaPath) : Buffer.from(UA_CSS_TEXT, "utf8");
  const uaCss = uaBuf.toString("utf8");
  const uaSha = sha256Hex(uaBuf);
  const uaUtf16ToByte = buildUtf16ToByteTable(uaCss);

  const defaults = buildDefaultsTable();
  const defaultsJson = JSON.stringify(defaults, null, 1) + "\n";
  const defaultsSha = sha256Hex(defaultsJson);

  const msgs = new Messages();
  const doc = isXhtmlPath(absHtml) ? parseXhtml(rawHtml) : parseHtml(rawHtml);

  const resources: Resource[] = [
    {
      id: "src",
      uri: pathToFileURL(absHtml).href,
      sha256: htmlSha,
      mediaType: isXhtmlPath(absHtml) ? "application/xhtml+xml" : "text/html",
      state: "ready",
      intrinsics: null,
    },
    {
      id: "ua",
      uri: pathToFileURL(uaPath).href,
      sha256: uaSha,
      mediaType: "text/css",
      state: "ready",
      intrinsics: null,
    },
    {
      id: "defaults",
      uri: "urn:h2f:defaults:chrome-156",
      sha256: defaultsSha,
      mediaType: "application/json",
      state: "ready",
      intrinsics: null,
    },
  ];

  const scopes = [{ id: "light", root: "n0", host: null, parent: null }];
  const nodes: Stage2Node[] = [];
  const domToNodeId = new Map<AnyNode, string>();
  const nodeIdToDom = new Map<string, AnyNode>();
  const styleTextNodes: { nodeId: string; text: string; startU16: number; endU16: number }[] = [];
  const linkedSheets: { href: string; media: string | null; span: Span }[] = [];

  let nextNodeSeq = 0;
  let documentMode: "no-quirks" | "limited-quirks" | "quirks" = "quirks";
  let docLang = "en";

  const makeHtmlSpan = (startU16: number, endU16: number): Span => {
    const s = Math.max(0, Math.min(startU16, rawHtml.length));
    const e = Math.max(s, Math.min(endU16, rawHtml.length));
    return { resource: "src", bytes: [utf16ToByte[s]!, utf16ToByte[e]!] };
  };

  function visitDom(node: AnyNode, parentId: string | null, ns: string): string | null {
    const anyN = node as any;
    const loc = anyN.sourceCodeLocation;
    const hasLoc = loc && typeof loc.startOffset === "number" && typeof loc.endOffset === "number";
    const span: Span = hasLoc
      ? makeHtmlSpan(loc.startOffset, loc.endOffset)
      : { resource: "src", bytes: [0, rawBuf.length] };
    const origin: NodeOrigin = hasLoc
      ? { kind: "source", span }
      : { kind: "parser", rule: "html-tree-construction", anchor: span };

    if (node.type === "root") {
      const id = `n${nextNodeSeq++}`;
      domToNodeId.set(node, id);
      nodeIdToDom.set(id, node);
      const docNode: Stage2Node = {
        kind: "document",
        id,
        treeScope: "light",
        parent: null,
        children: [],
        composedParent: null,
        composedChildren: [],
        origin: { kind: "source", span: { resource: "src", bytes: [0, rawBuf.length] } },
      };
      nodes.push(docNode);
      for (const ch of (node as Document).children as AnyNode[]) {
        const cid = visitDom(ch, id, HTML_NS);
        if (cid) {
          docNode.children.push(cid);
          docNode.composedChildren.push(cid);
        }
      }
      return id;
    }

    if (node.type === "directive") {
      const rawDir = String(anyN.data ?? "");
      if (/^!doctype\b/i.test(rawDir)) {
        documentMode = "no-quirks";
        const id = `n${nextNodeSeq++}`;
        domToNodeId.set(node, id);
        nodeIdToDom.set(id, node);
        const nameMatch = /^!doctype\s+([^\s>]+)/i.exec(rawDir);
        nodes.push({
          kind: "doctype",
          id,
          treeScope: "light",
          parent: parentId,
          children: [],
          composedParent: parentId,
          composedChildren: [],
          origin,
          name: (nameMatch?.[1] ?? "html").toLowerCase(),
        });
        return id;
      }
      return null;
    }

    if (node.type === "comment") {
      const id = `n${nextNodeSeq++}`;
      domToNodeId.set(node, id);
      nodeIdToDom.set(id, node);
      nodes.push({
        kind: "comment",
        id,
        treeScope: "light",
        parent: parentId,
        children: [],
        composedParent: parentId,
        composedChildren: [],
        origin,
        text: String(anyN.data ?? ""),
      });
      return id;
    }

    if (isText(node)) {
      const id = `n${nextNodeSeq++}`;
      domToNodeId.set(node, id);
      nodeIdToDom.set(id, node);
      const parentEl = node.parent && isElement(node.parent) ? tagOf(node.parent) : "";
      const rawTextEl = parentEl === "style" || parentEl === "script";
      const startU16 = hasLoc ? loc.startOffset : 0;
      const endU16 = hasLoc ? loc.endOffset : 0;
      const map = buildTextSegments(rawHtml, utf16ToByte, startU16, endU16, node.data, "src", rawTextEl);
      nodes.push({
        kind: "text",
        id,
        treeScope: "light",
        parent: parentId,
        children: [],
        composedParent: parentId,
        composedChildren: [],
        origin,
        text: node.data,
        map,
      });
      if (parentEl === "style") {
        styleTextNodes.push({ nodeId: id, text: node.data, startU16, endU16 });
      }
      return id;
    }

    if (isElement(node)) {
      const id = `n${nextNodeSeq++}`;
      domToNodeId.set(node, id);
      nodeIdToDom.set(id, node);
      const tag = tagOf(node);
      const elNs = tag === "svg" ? SVG_NS : tag === "math" ? MATHML_NS : ns;
      if (tag === "html") {
        const lang = attr(node, "lang");
        if (lang) docLang = lang;
      }
      const attrs: ElementAttribute[] = [];
      const attrLocs = loc?.attrs ?? {};
      for (const [k, v] of Object.entries(node.attribs ?? {})) {
        const aloc = attrLocs[k] ?? attrLocs[k.toLowerCase()];
        const aSpan: Span =
          aloc && typeof aloc.startOffset === "number" && typeof aloc.endOffset === "number"
            ? makeHtmlSpan(aloc.startOffset, aloc.endOffset)
            : span;
        attrs.push({ namespace: null, name: k, value: v, span: aSpan });
      }
      const elNode: Stage2Node = {
        kind: "element",
        id,
        treeScope: "light",
        parent: parentId,
        children: [],
        composedParent: parentId,
        composedChildren: [],
        origin,
        namespace: elNs,
        name: elNs === HTML_NS ? tag : node.name,
        attributes: attrs,
      };
      nodes.push(elNode);
      if (tag === "link" && (attr(node, "rel") ?? "").toLowerCase().split(/\s+/).includes("stylesheet")) {
        const href = attr(node, "href");
        if (href) linkedSheets.push({ href, media: attr(node, "media"), span });
      }
      for (const ch of (node.children ?? []) as AnyNode[]) {
        const cid = visitDom(ch, id, elNs);
        if (cid) {
          elNode.children.push(cid);
          elNode.composedChildren.push(cid);
        }
      }
      return id;
    }
    return null;
  }

  const rootDocId = visitDom(doc, null, HTML_NS) ?? "n0";
  scopes[0]!.root = rootDocId;

  // --- Shared tables for conditions, inputs, values, requests, registrations, sheets, rules, declarations ---
  const inputs: EnvironmentInput[] = [];
  const inputByKey = new Map<string, string>();
  const ensureInput = (family: string, name: string, origin: string | null = null, snapshot: string | number | boolean | null = null): string => {
    const key = `${family}|${name}|${origin ?? ""}`;
    const existing = inputByKey.get(key);
    if (existing) return existing;
    const id = `in${inputs.length}`;
    inputs.push({ id, family, name, origin, snapshot });
    inputByKey.set(key, id);
    return id;
  };

  const values: ValueRecord[] = [];
  const literalValueCache = new Map<string, string>();
  const addValue = (dimension: string, percentageBasis: string | null, expression: ValueExpression): string => {
    if (expression.kind === "literal") {
      const k = `${dimension}|${percentageBasis ?? ""}|${expression.css}`;
      const hit = literalValueCache.get(k);
      if (hit) return hit;
      const id = `v${values.length}`;
      values.push({ id, dimension, percentageBasis, expression });
      literalValueCache.set(k, id);
      return id;
    }
    const id = `v${values.length}`;
    values.push({ id, dimension, percentageBasis, expression });
    return id;
  };

  const conditions: ConditionRecord[] = [
    { id: "always", test: { kind: "constant", value: true }, span: null, reads: [] },
  ];
  const condByKey = new Map<string, string>([["always", "always"]]);
  const addCondition = (key: string, test: Predicate, span: Span | null, reads: string[]): string => {
    const hit = condByKey.get(key);
    if (hit) return hit;
    const id = `c${conditions.length}`;
    conditions.push({ id, test, span, reads });
    condByKey.set(key, id);
    return id;
  };

  const combineConditions = (ids: string[]): string => {
    const filtered = [...new Set(ids.filter((x) => x !== "always"))];
    if (filtered.length === 0) return "always";
    if (filtered.length === 1) return filtered[0]!;
    filtered.sort();
    const reads = [...new Set(filtered.flatMap((id) => conditions.find((c) => c.id === id)?.reads ?? []))];
    return addCondition(`all:${filtered.join("&")}`, { kind: "all", operands: filtered }, null, reads);
  };

  const parseMediaCondition = (params: string, span: Span): string => {
    const q = params.trim();
    if (!q || q.toLowerCase() === "all" || q.toLowerCase() === "screen") return "always";
    const branches = splitTop(q);
    if (branches.length > 1) {
      const subs = branches.map((b) => parseMediaCondition(b, span));
      const reads = [...new Set(subs.flatMap((id) => conditions.find((c) => c.id === id)?.reads ?? []))];
      return addCondition(`any:${subs.join("|")}`, { kind: "any", operands: subs }, span, reads);
    }
    let s = q;
    let negated = false;
    if (/^not\s+/i.test(s)) {
      negated = true;
      s = s.slice(4).trim();
    }
    if (/^only\s+/i.test(s)) s = s.slice(5).trim();
    const typeMatch = /^(all|screen|print|speech)\b\s*(?:and\s+)?/i.exec(s);
    if (typeMatch) {
      const mt = typeMatch[1]!.toLowerCase();
      if (mt === "print" || mt === "speech") {
        const res = negated ? "always" : addCondition(`const:false:${mt}`, { kind: "constant", value: false }, span, []);
        return res;
      }
      s = s.slice(typeMatch[0].length).trim();
    }
    if (!s) return negated ? addCondition("const:false", { kind: "constant", value: false }, span, []) : "always";

    // Split top-level `and` clauses
    const parts: string[] = [];
    let d = 0;
    let start = 0;
    for (let i = 0; i < s.length; i++) {
      const ch = s[i];
      if (ch === "(") d++;
      else if (ch === ")") d--;
      else if (d === 0) {
        const m = /^\s+and\s+/i.exec(s.slice(i));
        if (m) {
          parts.push(s.slice(start, i).trim());
          i += m[0].length - 1;
          start = i + 1;
        }
      }
    }
    parts.push(s.slice(start).trim());

    const subIds: string[] = [];
    for (const part of parts) {
      const inner = part.startsWith("(") && part.endsWith(")") ? part.slice(1, -1).trim() : part;
      // Range syntax: width >= 600px
      const rangeM = /^(width|height)\s*(<=|<|>=|>|=)\s*([^\s)]+)$/i.exec(inner);
      if (rangeM) {
        const feat = rangeM[1]!.toLowerCase();
        const op = rangeM[2]! as ComparisonOp;
        const opVal = rangeM[3]!;
        const inId = ensureInput("viewport", feat, null, null);
        const vId = addValue("length", null, { kind: "literal", css: opVal });
        subIds.push(addCondition(`media:${feat}:${op}:${opVal}`, { kind: "media", feature: feat, comparison: op, operand: vId }, span, [inId]));
        continue;
      }
      // Classic min-/max- syntax: min-width: 600px
      const featM = /^([a-z-]+)\s*(?::\s*(.+))?$/i.exec(inner);
      if (featM) {
        const rawFeat = featM[1]!.toLowerCase();
        const valText = featM[2]?.trim() ?? null;
        if (rawFeat === "min-width" || rawFeat === "max-width" || rawFeat === "width") {
          const op: ComparisonOp = rawFeat === "min-width" ? ">=" : rawFeat === "max-width" ? "<=" : valText ? "=" : "boolean";
          const inId = ensureInput("viewport", "width", null, null);
          const vId = valText ? addValue("length", null, { kind: "literal", css: valText }) : null;
          subIds.push(addCondition(`media:width:${op}:${valText ?? ""}`, { kind: "media", feature: "width", comparison: op, operand: vId }, span, [inId]));
          continue;
        }
        if (rawFeat === "min-height" || rawFeat === "max-height" || rawFeat === "height") {
          const op: ComparisonOp = rawFeat === "min-height" ? ">=" : rawFeat === "max-height" ? "<=" : valText ? "=" : "boolean";
          const inId = ensureInput("viewport", "height", null, null);
          const vId = valText ? addValue("length", null, { kind: "literal", css: valText }) : null;
          subIds.push(addCondition(`media:height:${op}:${valText ?? ""}`, { kind: "media", feature: "height", comparison: op, operand: vId }, span, [inId]));
          continue;
        }
        const inId = ensureInput("media", rawFeat, null, null);
        const vId = valText ? addValue("keyword", null, { kind: "literal", css: valText }) : null;
        const op: ComparisonOp = valText ? "=" : "boolean";
        subIds.push(addCondition(`media:${rawFeat}:${op}:${valText ?? ""}`, { kind: "media", feature: rawFeat, comparison: op, operand: vId }, span, [inId]));
        continue;
      }
      msgs.add(`${absHtml}`, `unparsed media clause kept symbolic: ${part}`);
      subIds.push(addCondition(`media:raw:${part}`, { kind: "media", feature: part, comparison: "matches", operand: null }, span, []));
    }

    const baseId = combineConditions(subIds);
    if (!negated) return baseId;
    const reads = conditions.find((c) => c.id === baseId)?.reads ?? [];
    return addCondition(`not:${baseId}`, { kind: "negation", operand: baseId }, span, reads);
  };

  const parseContainerSpec = (params: string, span: Span) => {
    const s = params.trim();
    const m = /^(?:([a-zA-Z_-][\w-]*)\s+)?\(\s*([a-z-]+)\s*:\s*([^)]+)\s*\)$/i.exec(s);
    if (m) {
      const name = m[1] ?? null;
      const rawFeat = m[2]!.toLowerCase();
      const val = m[3]!.trim();
      const feature = rawFeat.replace(/^(?:min-|max-)/, "");
      const comparison: ComparisonOp = rawFeat.startsWith("min-") ? ">=" : rawFeat.startsWith("max-") ? "<=" : "=";
      return { name, feature, comparison, operandCss: val, span };
    }
    return { name: null, feature: s, comparison: "matches" as ComparisonOp, operandCss: null, span };
  };

  const sheets: StyleSheetRecord[] = [];
  const rules: RuleRecord[] = [];
  const declarations: DeclarationRecord[] = [];
  const registrations: PropertyRegistration[] = [];
  const requests: LayoutRequest[] = [];
  const provisionalUses: ProvisionalUse[] = [];
  const parsedRules: ParsedRule[] = [];

  let ruleSeq = 0;
  let declSeq = 0;

  function parseStylesheetText(
    cssText: string,
    resourceId: string,
    baseOffsetU16: number,
    resUtf16ToByte: Uint32Array,
    sheetOrigin: SheetOrigin,
    baseURI: string,
    initialCondIds: string[],
  ) {
    const sheetId = `sh${sheets.length}`;
    const sheetSpan: Span = {
      resource: resourceId,
      bytes: [
        resUtf16ToByte[baseOffsetU16]!,
        resUtf16ToByte[Math.min(baseOffsetU16 + cssText.length, resUtf16ToByte.length - 1)]!,
      ],
    };
    const layerOrder: string[] = [];
    const sheetRec: StyleSheetRecord = {
      id: sheetId,
      resource: resourceId,
      span: sheetSpan,
      baseURI,
      scope: "light",
      origin: sheetOrigin,
      order: sheets.length,
      layerOrder,
    };
    sheets.push(sheetRec);

    let root: Root;
    try {
      root = postcss.parse(cssText, { from: baseURI });
    } catch (e) {
      msgs.add(baseURI, `CSS parse error: ${(e as Error).message}`);
      return;
    }

    const cssNodeSpan = (n: { source?: { start?: { offset?: number }; end?: { offset?: number } } }): Span => {
      const sOff = n.source?.start?.offset;
      const eOff = n.source?.end?.offset;
      if (typeof sOff === "number" && typeof eOff === "number") {
        // PostCSS end.offset is inclusive in some versions or exclusive in others; clamp cleanly.
        const start = baseOffsetU16 + sOff;
        const end = Math.max(start, baseOffsetU16 + eOff);
        return {
          resource: resourceId,
          bytes: [
            resUtf16ToByte[Math.min(start, resUtf16ToByte.length - 1)]!,
            resUtf16ToByte[Math.min(end, resUtf16ToByte.length - 1)]!,
          ],
        };
      }
      return sheetSpan;
    };

    const ensureLayer = (name: string): number => {
      let idx = layerOrder.indexOf(name);
      if (idx < 0) {
        layerOrder.push(name);
        idx = layerOrder.length - 1;
      }
      return idx;
    };

    function walkCss(
      cssNodes: CssNode[] | undefined,
      condIds: string[],
      containerSpecs: ParsedRule["containerSpecs"],
      layerPrefix: string | null,
      parentSel: string | null,
    ) {
      for (const n of cssNodes ?? []) {
        if (n.type === "rule") {
          const r = n as CssRule;
          const rawSel = r.selector;
          const selText = parentSel
            ? splitTop(rawSel)
                .map((x) => (x.includes("&") ? x.replace(/&/g, `:is(${parentSel})`) : `:is(${parentSel}) ${x}`))
                .join(", ")
            : rawSel;
          const rSpan = cssNodeSpan(r);
          const ruleId = `r${ruleSeq++}`;
          rules.push({ id: ruleId, sheet: sheetId, span: rSpan, selectorText: selText });

          const compiledEntries: ParsedRule["compiled"] = [];
          for (const single of splitTop(selText)) {
            const { baseSelector, states } = splitStatePseudos(single);
            const comp = compileList(baseSelector);
            for (const c of comp.ok) {
              compiledEntries.push({
                text: single,
                base: c,
                states,
                specificity: computeSpecificityTuple(single),
              });
            }
          }

          const rawDecls: ParsedRule["decls"] = [];
          for (const ch of r.nodes ?? []) {
            if (ch.type !== "decl") continue;
            const d = ch as Declaration;
            const dSpan = cssNodeSpan(d);
            // Clamp declaration span strictly inside rule span (required by stage2_verify.py).
            const clampedSpan: Span = {
              resource: resourceId,
              bytes: [
                Math.max(rSpan.bytes[0], dSpan.bytes[0]),
                Math.min(rSpan.bytes[1], Math.max(dSpan.bytes[1], Math.max(rSpan.bytes[0], dSpan.bytes[0]) + 1)),
              ],
            };
            rawDecls.push({
              rawName: d.prop.startsWith("--") ? d.prop : d.prop.toLowerCase(),
              rawValue: d.value.trim(),
              important: !!d.important,
              span: clampedSpan,
              tokens: `${d.prop}: ${d.value}${d.important ? " !important" : ""}`,
            });
          }

          if (compiledEntries.length && rawDecls.length) {
            parsedRules.push({
              ruleId,
              sheetId,
              origin: sheetOrigin,
              layer: layerPrefix,
              layerIndex: layerPrefix !== null ? ensureLayer(layerPrefix) : LAYER_NONE,
              srcOrder: parsedRules.length,
              ruleSpan: rSpan,
              selectorText: selText,
              compiled: compiledEntries,
              decls: rawDecls,
              enclosingCondIds: condIds,
              containerSpecs,
            });
          }

          const nested = (r.nodes ?? []).filter((x) => x.type !== "decl" && x.type !== "comment");
          if (nested.length) walkCss(nested, condIds, containerSpecs, layerPrefix, selText);
          continue;
        }

        if (n.type !== "atrule") continue;
        const a = n as AtRule;
        const name = a.name.toLowerCase();
        const aSpan = cssNodeSpan(a);

        if (name === "media") {
          const cid = parseMediaCondition(a.params, aSpan);
          walkCss(a.nodes, [...condIds, cid], containerSpecs, layerPrefix, parentSel);
          continue;
        }
        if (name === "container") {
          const spec = parseContainerSpec(a.params, aSpan);
          walkCss(a.nodes, condIds, [...containerSpecs, spec], layerPrefix, parentSel);
          continue;
        }
        if (name === "supports") {
          const cid = addCondition(`supports:${a.params.trim()}`, { kind: "supports", test: a.params.trim(), profile: "profile" }, aSpan, []);
          walkCss(a.nodes, [...condIds, cid], containerSpecs, layerPrefix, parentSel);
          continue;
        }
        if (name === "layer") {
          const names = a.params.split(",").map((x) => x.trim()).filter(Boolean);
          if (!a.nodes) {
            for (const nm of names) ensureLayer(layerPrefix ? `${layerPrefix}.${nm}` : nm);
            continue;
          }
          const nm = names[0] ?? `(anonymous-${layerOrder.length})`;
          const full = layerPrefix ? `${layerPrefix}.${nm}` : nm;
          ensureLayer(full);
          walkCss(a.nodes, condIds, containerSpecs, full, parentSel);
          continue;
        }
        if (name === "property") {
          const pname = a.params.trim();
          const ds = (a.nodes ?? []).filter((x): x is Declaration => x.type === "decl");
          const get = (k: string) => ds.find((d) => d.prop.toLowerCase() === k)?.value.trim();
          const syntax = get("syntax")?.replace(/^["']|["']$/g, "");
          const inh = get("inherits")?.toLowerCase();
          const init = get("initial-value") ?? null;
          if (pname.startsWith("--") && syntax !== undefined && (inh === "true" || inh === "false") && validRegistration(syntax, init)) {
            registrations.push({
              id: `reg${registrations.length}`,
              name: pname,
              scope: "light",
              span: aSpan,
              syntax,
              inherits: inh === "true",
              initial: init !== null ? addValue("other", null, { kind: "literal", css: init }) : null,
            });
          }
          continue;
        }
      }
    }

    walkCss(root.nodes, initialCondIds, [], null, null);
  }

  // 1. Parse UA sheet first.
  parseStylesheetText(uaCss, "ua", 0, uaUtf16ToByte, "ua", pathToFileURL(uaPath).href, []);

  // 2. Parse linked stylesheets and inline <style> blocks in document order.
  const siteRoot = resolvePath(opts.siteRoot ?? dirname(absHtml));
  for (const link of linkedSheets) {
    if (/^[a-z]+:/i.test(link.href)) continue;
    const resolved = link.href.startsWith("/") ? resolvePath(siteRoot, link.href.slice(1)) : resolvePath(dirname(absHtml), link.href);
    if (!existsSync(resolved)) {
      msgs.add(absHtml, `linked stylesheet missing: ${link.href}`);
      continue;
    }
    const buf = readFileSync(resolved);
    const text = buf.toString("utf8");
    const resId = `res${resources.length}`;
    resources.push({
      id: resId,
      uri: pathToFileURL(resolved).href,
      sha256: sha256Hex(buf),
      mediaType: "text/css",
      state: "ready",
      intrinsics: null,
    });
    const initConds = link.media ? [parseMediaCondition(link.media, link.span)] : [];
    parseStylesheetText(text, resId, 0, buildUtf16ToByteTable(text), "author", pathToFileURL(resolved).href, initConds);
  }
  for (const st of styleTextNodes) {
    parseStylesheetText(st.text, "src", st.startU16, utf16ToByte, "author", pathToFileURL(absHtml).href, []);
  }

  // --- Cascade per element & pseudo-element, top-down for CSS variable inheritance ---
  const styles: StyleRecord[] = [];
  const bindings: VariableBinding[] = [];
  const pseudos: PseudoRecord[] = [];
  const regByName = new Map(registrations.map((r) => [r.name, r]));

  // Map elementId -> Map<varName, VariableBinding> (topmost winning binding for inheritance)
  const inheritedBindings = new Map<string, Map<string, VariableBinding>>();

  interface MatchedDecl {
    declId: string;
    property: string;
    rawValue: string;
    important: boolean;
    origin: SheetOrigin;
    layerIndex: number;
    specificity: [number, number, number];
    srcOrder: number;
    declOrder: number;
    isInline: boolean;
    condId: string;
    span: Span;
  }

  const cascadeRank = (m: MatchedDecl): number => {
    // Higher number = higher precedence (CSS Cascading 5).
    if (m.important) {
      if (m.origin === "ua") return 60;
      if (m.isInline) return 50;
      return 40;
    }
    if (m.isInline) return 30;
    if (m.origin === "author") return 20;
    if (m.origin === "hint") return 10;
    return 0;
  };

  const comparePrecedenceDesc = (a: MatchedDecl, b: MatchedDecl): number => {
    const ra = cascadeRank(a);
    const rb = cascadeRank(b);
    if (ra !== rb) return rb - ra;
    if (a.origin === "author" && !a.isInline && !b.isInline && a.layerIndex !== b.layerIndex) {
      // Unlayered beats layered for normal declarations; reversed for !important.
      return a.important ? a.layerIndex - b.layerIndex : b.layerIndex - a.layerIndex;
    }
    for (let i = 0; i < 3; i++) {
      if (a.specificity[i]! !== b.specificity[i]!) return b.specificity[i]! - a.specificity[i]!;
    }
    if (a.srcOrder !== b.srcOrder) return b.srcOrder - a.srcOrder;
    return b.declOrder - a.declOrder;
  };

  const emitInlineStyleDecls = (el: Element, elId: string, elNode: Extract<Stage2Node, { kind: "element" }>): MatchedDecl[] => {
    const styleAttr = elNode.attributes.find((a) => a.name.toLowerCase() === "style");
    if (!styleAttr || !styleAttr.value.trim()) return [];
    const sheetId = `sh_inline_${elId}`;
    const ruleId = `r_inline_${elId}`;
    sheets.push({
      id: sheetId,
      resource: styleAttr.span.resource,
      span: styleAttr.span,
      baseURI: pathToFileURL(absHtml).href,
      scope: "light",
      origin: "author",
      order: sheets.length,
      layerOrder: [],
    });
    rules.push({ id: ruleId, sheet: sheetId, span: styleAttr.span, selectorText: "@inline" });

    const out: MatchedDecl[] = [];
    let root: Root;
    try {
      root = postcss.parse(styleAttr.value);
    } catch {
      return out;
    }
    let idx = 0;
    for (const ch of root.nodes ?? []) {
      if (ch.type !== "decl") continue;
      const d = ch as Declaration;
      const rawName = d.prop.startsWith("--") ? d.prop : d.prop.toLowerCase();
      const rawValue = d.value.trim();
      const parentDeclId = `d${declSeq++}`;
      const tokens = `${d.prop}: ${d.value}${d.important ? " !important" : ""}`;
      declarations.push({
        id: parentDeclId,
        sheet: sheetId,
        rule: ruleId,
        span: styleAttr.span,
        tokens,
        property: rawName,
        selector: "@inline",
        specificity: [1, 0, 0],
        important: !!d.important,
        encapsulation: "light",
        layer: null,
        scopeRoot: null,
        scopeProximity: null,
        attached: elId,
        order: declarations.length,
        when: "always",
        expandedFrom: null,
      });

      const expanded = rawName.startsWith("--") ? [[rawName, rawValue] as [string, string]] : expand(rawName, rawValue);
      if (expanded.length === 1 && expanded[0]![0] === rawName) {
        out.push({
          declId: parentDeclId,
          property: rawName,
          rawValue: expanded[0]![1],
          important: !!d.important,
          origin: "author",
          layerIndex: LAYER_NONE,
          specificity: [1, 0, 0],
          srcOrder: 1e9,
          declOrder: idx++,
          isInline: true,
          condId: "always",
          span: styleAttr.span,
        });
      } else {
        for (const [lp, lv] of expanded) {
          const childDeclId = `d${declSeq++}`;
          declarations.push({
            id: childDeclId,
            sheet: sheetId,
            rule: ruleId,
            span: styleAttr.span,
            tokens,
            property: lp,
            selector: "@inline",
            specificity: [1, 0, 0],
            important: !!d.important,
            encapsulation: "light",
            layer: null,
            scopeRoot: null,
            scopeProximity: null,
            attached: elId,
            order: declarations.length,
            when: "always",
            expandedFrom: parentDeclId,
          });
          out.push({
            declId: childDeclId,
            property: lp,
            rawValue: lv,
            important: !!d.important,
            origin: "author",
            layerIndex: LAYER_NONE,
            specificity: [1, 0, 0],
            srcOrder: 1e9,
            declOrder: idx++,
            isInline: true,
            condId: "always",
            span: styleAttr.span,
          });
        }
      }
    }
    return out;
  };

  function collectMatchedFor(el: Element, targetId: string, pseudoName: string | null): MatchedDecl[] {
    const out: MatchedDecl[] = [];
    for (const pr of parsedRules) {
      for (const comp of pr.compiled) {
        if (comp.base.pseudo !== pseudoName) continue;
        if (!comp.base.test(el)) continue;

        const condIds = [...pr.enclosingCondIds];
        for (const st of comp.states) {
          const inId = ensureInput("state", st, targetId, false);
          const cid = addCondition(
            `state:${targetId}:${st}`,
            { kind: "state", owner: targetId, name: st, argument: null },
            pr.ruleSpan,
            [inId],
          );
          condIds.push(cid);
        }
        for (const cspec of pr.containerSpecs) {
          const reqId = `req${requests.length}`;
          const axis = cspec.feature.includes("height") || cspec.feature.includes("block") ? "block" : "inline";
          const inId = ensureInput("container", `${cspec.feature}:${targetId}`, targetId, null);
          requests.push({
            id: reqId,
            environment: "default",
            origin: targetId,
            operation: "container-size-query",
            basis: {
              search: "nearest-eligible-ancestor",
              name: cspec.name,
              type: "size",
              edge: "content box",
              axis,
            },
            pass: "layout",
            absent: "unknown",
            reads: [inId],
            keyInputs: { ...DEFAULT_KEY_INPUTS },
          });
          const opValId = cspec.operandCss ? addValue("length", null, { kind: "literal", css: cspec.operandCss }) : null;
          const cid = addCondition(
            `container:${targetId}:${cspec.name ?? ""}:${cspec.feature}:${cspec.comparison}:${cspec.operandCss ?? ""}`,
            {
              kind: "container",
              feature: cspec.feature,
              comparison: cspec.comparison,
              operand: opValId,
              subject: targetId,
              name: cspec.name,
              type: "size",
              axes: [axis],
              request: reqId,
            },
            cspec.span,
            [inId],
          );
          condIds.push(cid);
        }

        const whenId = combineConditions(condIds);

        let dIdx = 0;
        for (const rawD of pr.decls) {
          const baseDeclId = `d${declSeq++}`;
          declarations.push({
            id: baseDeclId,
            sheet: pr.sheetId,
            rule: pr.ruleId,
            span: rawD.span,
            tokens: rawD.tokens,
            property: rawD.rawName,
            selector: comp.text,
            specificity: comp.specificity,
            important: rawD.important,
            encapsulation: "light",
            layer: pr.layer,
            scopeRoot: null,
            scopeProximity: null,
            attached: targetId,
            order: declarations.length,
            when: whenId,
            expandedFrom: null,
          });

          const expanded = rawD.rawName.startsWith("--")
            ? [[rawD.rawName, rawD.rawValue] as [string, string]]
            : rawD.rawValue.includes("var(")
              ? [[rawD.rawName, rawD.rawValue] as [string, string]]
              : expand(rawD.rawName, rawD.rawValue);

          if (expanded.length === 0) {
            // Rejected by grammar (keep declaration record for audit, do not add candidate).
            provisionalUses.push({
              rowId: `css-syntax:${rawD.rawName}`,
              stage: 1,
              origin: targetId,
              span: rawD.span,
              field: rawD.rawName,
              action: "rejected-declaration",
              dependencyPath: [pr.ruleId, baseDeclId],
            });
            continue;
          }

          if (expanded.length === 1 && expanded[0]![0] === rawD.rawName) {
            out.push({
              declId: baseDeclId,
              property: rawD.rawName,
              rawValue: expanded[0]![1],
              important: rawD.important,
              origin: pr.origin,
              layerIndex: pr.layerIndex,
              specificity: comp.specificity,
              srcOrder: pr.srcOrder,
              declOrder: dIdx++,
              isInline: false,
              condId: whenId,
              span: rawD.span,
            });
          } else {
            for (const [lp, lv] of expanded) {
              const expDeclId = `d${declSeq++}`;
              declarations.push({
                id: expDeclId,
                sheet: pr.sheetId,
                rule: pr.ruleId,
                span: rawD.span,
                tokens: rawD.tokens,
                property: lp,
                selector: comp.text,
                specificity: comp.specificity,
                important: rawD.important,
                encapsulation: "light",
                layer: pr.layer,
                scopeRoot: null,
                scopeProximity: null,
                attached: targetId,
                order: declarations.length,
                when: whenId,
                expandedFrom: baseDeclId,
              });
              out.push({
                declId: expDeclId,
                property: lp,
                rawValue: lv,
                important: rawD.important,
                origin: pr.origin,
                layerIndex: pr.layerIndex,
                specificity: comp.specificity,
                srcOrder: pr.srcOrder,
                declOrder: dIdx++,
                isInline: false,
                condId: whenId,
                span: rawD.span,
              });
            }
          }
        }
      }
    }
    return out;
  }

  /** Convert a matched declaration value into a symbolic ValueRecord, linking variable bindings & uses. */
  function buildValueForDecl(
    m: MatchedDecl,
    originId: string,
    activeVars: Map<string, VariableBinding>,
  ): { specifiedId: string; computedId: string; usedBindingIds: string[] } {
    const raw = m.rawValue.trim();
    const { dimension, percentageBasis } = classifyDimension(raw, m.property);
    const specifiedId = addValue(dimension, percentageBasis, { kind: "literal", css: raw });

    // Check for CSS variable references: var(--name[, fallback]).
    const varCalls = findVarCalls(raw);
    if (varCalls.length > 0) {
      const usedBindingIds: string[] = [];
      // Locate exact byte span of `var(--name...)` inside declaration span when possible.
      const declRec = declarations.find((d) => d.id === m.declId);
      const declResBuf = declRec?.span.resource === "src" ? rawBuf : declRec?.span.resource === "ua" ? uaBuf : null;

      const findUseSpan = (call: { start: number; end: number }): Span => {
        if (declRec && declResBuf) {
          const declSlice = declResBuf.subarray(declRec.span.bytes[0], declRec.span.bytes[1]).toString("utf8");
          const snippet = raw.slice(call.start, call.end);
          const pos = declSlice.indexOf(snippet);
          if (pos >= 0) {
            const preBytes = Buffer.byteLength(declSlice.slice(0, pos), "utf8");
            const lenBytes = Buffer.byteLength(snippet, "utf8");
            return {
              resource: declRec.span.resource,
              bytes: [declRec.span.bytes[0] + preBytes, declRec.span.bytes[0] + preBytes + lenBytes],
            };
          }
        }
        return m.span;
      };

      // Single pure `var(--name[, fallback])` expression: emit typed `variable` ValueExpression.
      if (varCalls.length === 1 && varCalls[0]!.start === 0 && varCalls[0]!.end === raw.length) {
        const call = varCalls[0]!;
        const binding = activeVars.get(call.name);
        const useSpan = findUseSpan(call);
        if (binding) {
          usedBindingIds.push(binding.id);
          binding.uses.push({ origin: originId, property: m.property, span: useSpan });
          const fbId = call.fallback !== null ? addValue("other", null, { kind: "literal", css: call.fallback }) : null;
          const computedId = addValue(dimension, percentageBasis, {
            kind: "variable",
            binding: binding.id,
            useSpan,
            fallback: fbId,
          });
          return { specifiedId, computedId, usedBindingIds };
        }
      } else {
        for (const call of varCalls) {
          const binding = activeVars.get(call.name);
          if (binding) {
            usedBindingIds.push(binding.id);
            binding.uses.push({ origin: originId, property: m.property, span: findUseSpan(call) });
          }
        }
      }
      return { specifiedId, computedId: specifiedId, usedBindingIds };
    }

    // Check for CSS math functions: calc(...), min(...), max(...), clamp(...).
    const fnMatch = /^(calc|min|max|clamp)\((.*)\)$/i.exec(raw);
    if (fnMatch) {
      const op = fnMatch[1]!.toLowerCase();
      const args = splitTop(fnMatch[2]!).map((a) => {
        const c = classifyDimension(a, m.property);
        return addValue(c.dimension, c.percentageBasis, { kind: "literal", css: a });
      });
      const computedId = addValue("length", percentageBasis, { kind: "function", operator: op, args });
      return { specifiedId, computedId, usedBindingIds: [] };
    }

    // Check for viewport units (vw, vh, svw, etc.) -> symbolic read expression.
    const vpUnit = /^(-?(?:\d+\.?\d*|\.\d+))(vw|vh|vmin|vmax|svw|svh|lvw|lvh|dvw|dvh)$/i.exec(raw);
    if (vpUnit) {
      const unit = vpUnit[2]!.toLowerCase();
      const inId = ensureInput("viewport", unit, null, null);
      const computedId = addValue("length", null, { kind: "read", input: inId, axis: unit.includes("h") ? "block" : "inline", fallback: specifiedId });
      return { specifiedId, computedId, usedBindingIds: [] };
    }

    // Check CSS-wide keywords.
    if (raw.toLowerCase() === "inherit") {
      const computedId = addValue("keyword", null, { kind: "inherit", origin: originId, property: m.property });
      return { specifiedId, computedId, usedBindingIds: [] };
    }
    if (raw.toLowerCase() === "initial") {
      const computedId = addValue("keyword", null, { kind: "initial", property: m.property, profile: "profile" });
      return { specifiedId, computedId, usedBindingIds: [] };
    }

    return { specifiedId, computedId: specifiedId, usedBindingIds: [] };
  }

  function buildStyleFor(
    originId: string,
    inheritFrom: string | null,
    matched: MatchedDecl[],
    parentVars: Map<string, VariableBinding>,
  ): Map<string, VariableBinding> {
    // Group matched declarations by property name and sort highest-to-lowest precedence.
    const byProp = new Map<string, MatchedDecl[]>();
    for (const m of matched) {
      let list = byProp.get(m.property);
      if (!list) {
        list = [];
        byProp.set(m.property, list);
      }
      list.push(m);
    }
    for (const list of byProp.values()) {
      list.sort(comparePrecedenceDesc);
    }

    // 1. Resolve custom property bindings first (inheriting from parent unless @property inherits:false).
    const activeVars = new Map<string, VariableBinding>();
    for (const [k, v] of parentVars) {
      const reg = regByName.get(k);
      if (!reg || reg.inherits) activeVars.set(k, v);
    }

    const propEntries: PropertyCandidates[] = [];

    for (const [prop, list] of [...byProp.entries()].sort(([a], [b]) => (a < b ? -1 : 1))) {
      if (!prop.startsWith("--")) continue;
      const candidates: StyleCandidate[] = [];
      let topBinding: VariableBinding | null = null;
      for (const m of list) {
        const reg = regByName.get(prop) ?? null;
        const parentBind = parentVars.get(prop) ?? null;
        const { specifiedId, computedId, usedBindingIds } = buildValueForDecl(m, originId, activeVars);
        const bindId = `b${bindings.length}`;
        const binding: VariableBinding = {
          id: bindId,
          scope: "light",
          element: originId,
          name: prop,
          declaration: m.declId,
          condition: m.condId,
          registration: reg?.id ?? null,
          inheritsFrom: parentBind?.id ?? null,
          computed: computedId,
          dependsOn: usedBindingIds,
          uses: [],
          failure: null,
        };
        bindings.push(binding);
        if (!topBinding) topBinding = binding;
        candidates.push({
          when: m.condId,
          declaration: m.declId,
          specified: specifiedId,
          computed: computedId,
          bindings: [bindId],
          rowIds: ["css-variables:custom-property"],
        });
      }
      if (topBinding) activeVars.set(prop, topBinding);
      propEntries.push({ name: prop, candidates });
    }

    // 2. Build regular property candidates.
    for (const [prop, list] of [...byProp.entries()].sort(([a], [b]) => (a < b ? -1 : 1))) {
      if (prop.startsWith("--")) continue;
      const candidates: StyleCandidate[] = [];
      for (const m of list) {
        const { specifiedId, computedId, usedBindingIds } = buildValueForDecl(m, originId, activeVars);
        const rowIds = [`css-syntax:${prop}`];
        if (usedBindingIds.length > 0) rowIds.push("css-variables:var");
        if (m.condId !== "always") rowIds.push("css-conditional:rule");
        candidates.push({
          when: m.condId,
          declaration: m.declId,
          specified: specifiedId,
          computed: computedId,
          bindings: usedBindingIds,
          rowIds,
        });
        provisionalUses.push({
          rowId: `css-syntax:${prop}`,
          stage: 2,
          origin: originId,
          span: m.span,
          field: prop,
          action: "cascade-candidate",
          dependencyPath: [m.declId],
        });
      }
      propEntries.push({ name: prop, candidates });
    }

    styles.push({
      origin: originId,
      inheritFrom,
      properties: propEntries,
    });

    return activeVars;
  }

  // Walk element nodes in preorder to compute styles and pseudo-elements.
  const nodeById = new Map(nodes.map((n) => [n.id, n]));
  function walkStyles(nodeId: string, parentStyleOrigin: string | null, parentVars: Map<string, VariableBinding>) {
    const node = nodeById.get(nodeId);
    if (!node) return;
    if (node.kind === "element") {
      const domEl = nodeIdToDom.get(nodeId) as Element;
      const matched = [...collectMatchedFor(domEl, nodeId, null), ...emitInlineStyleDecls(domEl, nodeId, node)];
      const activeVars = buildStyleFor(nodeId, parentStyleOrigin, matched, parentVars);
      inheritedBindings.set(nodeId, activeVars);

      // Pseudo-elements (::before, ::after, ::marker)
      for (const pseudoSlot of ["before", "after", "marker"] as const) {
        const pMatched = collectMatchedFor(domEl, `${nodeId}::${pseudoSlot}`, pseudoSlot);
        if (pMatched.length === 0) continue;
        const contentDecls = pMatched.filter((d) => d.property === "content");
        if (pseudoSlot !== "marker" && contentDecls.length === 0) continue;
        const pseudoId = `${nodeId}::${pseudoSlot}`;
        const eligibleCond = contentDecls.length > 0 ? contentDecls[0]!.condId : "always";
        const contentItems: PseudoContentItem[] = [];
        if (contentDecls.length > 0) {
          const rawC = contentDecls[0]!.rawValue;
          const strM = /^["'](.*)["']$/.exec(rawC);
          if (strM) {
            const vId = addValue("string", null, { kind: "literal", css: strM[1]! });
            contentItems.push({ kind: "text", value: vId, span: contentDecls[0]!.span });
          } else {
            const vId = addValue("other", null, { kind: "literal", css: rawC });
            contentItems.push({ kind: "other", value: vId, span: contentDecls[0]!.span });
          }
        }
        pseudos.push({
          id: pseudoId,
          origin: nodeId,
          name: `::${pseudoSlot}`,
          arguments: [],
          eligible: eligibleCond,
          slot: pseudoSlot,
          content: contentItems,
        });
        buildStyleFor(pseudoId, nodeId, pMatched, activeVars);
      }

      for (const chId of node.composedChildren) {
        walkStyles(chId, nodeId, activeVars);
      }
      return;
    }

    for (const chId of node.composedChildren) {
      walkStyles(chId, parentStyleOrigin, parentVars);
    }
  }

  walkStyles(rootDocId, null, new Map());

  const styledSource: StyledSource = {
    format: "h2f.styled-source/0.2",
    profile: {
      id: "profile",
      defaults: "defaults",
      uaSheets: ["sh0"],
      environmentRegistry: "urn:h2f:env-registry:chrome-156",
      documentMode,
      language: docLang,
      timeline: "document-time",
      fonts: [],
    },
    document: rootDocId,
    resources,
    scopes,
    nodes,
    sheets,
    rules,
    declarations,
    conditions,
    values,
    styles,
    bindings,
    registrations,
    pseudos,
    inputs,
    requests,
    provisionalUses,
    rememberedOwners: [],
    overlays: [],
  };

  return { styledSource, defaults, messages: msgs };
}
