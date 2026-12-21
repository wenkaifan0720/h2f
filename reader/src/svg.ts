/**
 * svg markup (FORMAT: "svg"), as the resolver's svgMarkup writes it: the outer markup with the computed paint written
 * onto the shapes, text properties onto text, stop-color onto stops, and currentColor kept wherever a paint follows the
 * svg element's own color. Following the svg's color is found as the resolver finds it: the cascade again under the svg
 * with its color a probe value, and whatever comes out as the probe follows it.
 */
import { Element, type AnyNode } from "domhandler";
import { serializeOuter } from "parse5";
import { adapter } from "parse5-htmlparser2-tree-adapter";
import { parseHtml, parseXhtml } from "./parse.ts";
import type { Style } from "./computed";

export const SVG_NS = "http://www.w3.org/2000/svg";
const PROBE = "rgb(1, 2, 3)";
const TRACKED = ["fill", "stroke", "stop-color", "flood-color", "lighting-color", "color"];
const SVG_PAINT = ["fill", "fill-opacity", "fill-rule", "stroke", "stroke-width", "stroke-opacity", "stroke-linecap",
  "stroke-linejoin", "stroke-miterlimit", "stroke-dasharray", "stroke-dashoffset", "clip-rule", "visibility"];
const SVG_TEXT = ["font-family", "font-size", "font-weight", "font-style", "letter-spacing", "text-anchor", "dominant-baseline"];
const SVG_SHAPES = new Set(["path", "circle", "rect", "ellipse", "line", "polyline", "polygon", "text", "tspan", "textpath", "use", "image"]);

export type SvgCtx = {
  /** an element's computed style */
  cs: (el: Element) => Style;
  /** an element's computed style under another parent style (the probe pass) */
  under: (el: Element, parent: Style) => Style;
  /** the svg element's computed style with its color set (color: <probe> !important on it, as the resolver sets it) */
  withColor: (el: Element, color: string) => Style;
  /** (v2.5 svgAuthor) an element's computed style with no author CSS: the user-agent sheets and its attributes only,
   * under the given parent style (null: everything initial) */
  bare?: (el: Element, parent: Style | null) => Style;
  note?: (what: string) => void;
  /** Resolve a confined external SVG file (for <use href="sprite.svg#id">). */
  resolveExternalSvg?: (rawUrl: string, baseUrl?: string) => { text: string; url: string } | null;
  baseUrl?: string;
};

const isEl = (n: AnyNode): n is Element => n.type === "tag" || n.type === "script" || n.type === "style";
function inOrder(el: Element, out: Element[] = []): Element[] {
  out.push(el);
  for (const k of el.children) if (isEl(k)) inOrder(k, out);
  return out;
}
// setAttribute: an attribute already there keeps its place, a new one goes last
const setAttr = (el: Element, name: string, value: string) => { el.attribs[name] = value; };

export function svgMarkup(svg: Element, ctx: SvgCtx): string {
  const src = inOrder(svg);
  const clone = svg.cloneNode(true) as Element;
  const dst = inOrder(clone);
  // the probe pass: which of TRACKED come out as the svg's color
  const probe = new Map<Element, Style>([[svg, ctx.withColor(svg, PROBE)]]);
  const tracks = src.map((el) => {
    let p = probe.get(el);
    if (!p) { p = ctx.under(el, probe.get(el.parent as Element)!); probe.set(el, p); }
    return new Set(TRACKED.filter((t) => p!.resolved(t) === PROBE));
  });
  const inSymbol = new Set<Element>();
  const inDefs = new Set<Element>();
  for (let i = 0; i < src.length; i++) {
    const s = src[i]!;
    const sTag = s.name.toLowerCase();
    if (sTag === "defs" || (s.parent && inDefs.has(s.parent as Element))) inDefs.add(s);
    if (
      sTag === "symbol" ||
      (s !== svg && sTag === "svg" && inDefs.has(s)) ||
      (s.parent && inSymbol.has(s.parent as Element))
    ) {
      inSymbol.add(s);
    }
  }
  const svgColor = ctx.cs(svg).resolved("color");
  for (let i = 0; i < src.length; i++) {
    const s = src[i]!, d = dst[i]!;
    const cs = ctx.cs(s);
    const tag = s.name.toLowerCase();
    const track = tracks[i]!;
    const cur = track.has("color") ? "currentColor" : cs.resolved("color");
    for (const [k, v] of Object.entries(d.attribs)) if (/currentcolor/i.test(v)) d.attribs[k] = v.replace(/currentcolor/gi, cur);
    if (tag === "use" && cur && cur !== "currentColor" && cur !== svgColor && !("color" in d.attribs)) {
      setAttr(d, "color", cur);
    }
    if (SVG_SHAPES.has(tag)) {
      const symChild = inSymbol.has(s);
      for (const p of SVG_PAINT) {
        let v = cs.resolved(p);
        if (!v) continue;
        if (p === "visibility" && v === "visible") continue;
        if ((p === "fill-opacity" || p === "stroke-opacity") && v === "1") continue;
        if (p === "stroke-miterlimit" && v === "4") continue;
        if (p === "stroke-dasharray" && v === "none") continue;
        if (p === "stroke-dashoffset" && v === "0px") continue;
        if ((p === "clip-rule" || p === "fill-rule") && v === "nonzero" && !(p in d.attribs)) continue;
        // SVG 2 §5.6: shapes inside <symbol> inherit paint from <use>; do not freeze initial defaults.
        if (symChild && !(p in d.attribs)) {
          if (p === "fill" && v === "rgb(0, 0, 0)") continue;
          if (p === "stroke" && v === "none") continue;
          if (p === "stroke-width" && (v === "1px" || v === "1")) continue;
          if (p === "stroke-linecap" && v === "butt") continue;
          if (p === "stroke-linejoin" && v === "miter") continue;
        }
        v = v.replace(/url\("([^"]*)"\)/g, "url($1)");
        if (p === "stroke-width" || p === "stroke-dashoffset" || p === "stroke-dasharray") {
          v = v.replace(/calc\(\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)(?:px)?\s*\)/gi, "$1");
        }
        if (p === "stroke-width" || p === "stroke-dashoffset") v = v.replace(/px$/, "");
        if (p === "stroke-dasharray") v = v.replace(/px/g, "");
        if ((p === "fill" || p === "stroke") && track.has(p)) v = "currentColor";
        setAttr(d, p, v);
      }
      if (tag === "text" || tag === "tspan" || tag === "textpath") {
        for (const p of SVG_TEXT) {
          const v = cs.resolved(p);
          if (v) setAttr(d, p, p === "font-size" ? v.replace(/px$/, "") : v);
        }
        const tt = cs.resolved("text-transform");
        if (tt && tt !== "none") setAttr(d, "text-transform", tt);
      }
    }
    if (tag === "stop") {
      setAttr(d, "stop-color", track.has("stop-color") ? "currentColor" : cs.resolved("stop-color"));
      const so = cs.resolved("stop-opacity");
      if (so && so !== "1") setAttr(d, "stop-opacity", so);
    }
    const st = d.attribs.style;
    if (st !== undefined && /currentcolor/i.test(st)) d.attribs.style = st.replace(/currentcolor/gi, cur);
    if (d.attribs.style === "") delete d.attribs.style;
  }
  if (ctx.bare) svgAuthor(src, clone, dst, tracks, ctx as Required<SvgCtx>);
  // Clear root `<svg fill/stroke="currentColor">` to `"none"` when the SVG's own color is transparent or no
  // descendant shape/stop retained `currentColor`, so downstream Flutter `SvgTheme(currentColor: ...)` does not
  // hide explicitly colored descendants under a transparent ancestor.
  const rootTransparent = /^rgba?\([^)]*,\s*0(?:\.0+)?\s*\)$/i.test(svgColor.trim());
  const descendantUsesCurrentColor = dst.slice(1).some((el) =>
    Object.values(el.attribs).some((v) => /currentcolor/i.test(v)),
  );
  if (rootTransparent || !descendantUsesCurrentColor) {
    for (const attrName of ["fill", "stroke"] as const) {
      if (clone.attribs[attrName] && /^currentcolor$/i.test(clone.attribs[attrName]!.trim())) {
        clone.attribs[attrName] = "none";
      }
    }
  }
  // Strip CSS custom property declarations (`--foo: ...`) from inline style
  // attributes once computed paints/geometry have been materialized on the SVG
  // elements: Flutter's SVG renderer does not evaluate CSS variables.
  for (const d of dst) {
    const st = d.attribs.style;
    if (st === undefined) continue;
    const kept = st
      .split(";")
      .map((part) => part.trim())
      .filter((part) => part.length > 0 && !part.startsWith("--") && !/var\(/i.test(part));
    if (kept.length) d.attribs.style = kept.join("; ");
    else delete d.attribs.style;
  }
  function suppressPaint(el: Element, paint: "stroke" | "fill") {
    // Inline CSS takes precedence over presentation attributes.
    const kept = el.attribs.style?.split(";").filter(p => ![paint, "paint-order"].includes(p.split(":")[0]!.trim().toLowerCase()));
    if (kept?.length) el.attribs.style = kept.join(";").trim();
    else delete el.attribs.style;
    delete el.attribs["paint-order"];
    el.attribs[paint] = "none";
  }
  // flutter_svg paints the stroke last. Materialize the two paint passes
  // after the author pass so its parallel source/clone lists stay aligned.
  for (let i = 0; i < src.length; i++) {
    const text = dst[i]!;
    if (text.name.toLowerCase() !== "text" || !text.parent) continue;
    const order = ctx.cs(src[i]!).get("paint-order").split(/\s+/);
    if (!order.includes("stroke") || (order.includes("fill") && order.indexOf("fill") < order.indexOf("stroke"))) continue;
    const back = text.cloneNode(true) as Element;
    for (const n of inOrder(back)) {
      delete n.attribs.id;
      suppressPaint(n, "fill");
    }
    for (const n of inOrder(text)) suppressPaint(n, "stroke");
    back.attribs["aria-hidden"] = "true";
    back.parent = text.parent;
    back.parent.children.splice(back.parent.children.indexOf(text), 0, back);
  }
  if (ctx.resolveExternalSvg) resolveExternalUses(clone, ctx);
  if (!clone.attribs.xmlns) setAttr(clone, "xmlns", SVG_NS);
  clone.parent = null;
  return serializeOuter(clone as any, { treeAdapter: adapter } as any);
}

const MAX_EXTERNAL_USE_DEPTH = 4;
const MAX_EXTERNAL_USE_INLINES = 64;

function parseSvgDoc(text: string): Element | null {
  try {
    const doc = parseXhtml(text);
    const root = doc.children.find(isEl);
    if (root) return root;
  } catch {
    // Fall back to permissive HTML5 parser if external SVG has non-strict XML syntax.
  }
  const doc = parseHtml(text);
  const stack: AnyNode[] = [...doc.children];
  while (stack.length) {
    const cur = stack.shift()!;
    if (isEl(cur)) {
      if (cur.name.toLowerCase() === "svg") return cur;
      stack.push(...cur.children);
    }
  }
  return null;
}

function resolveExternalUses(rootSvg: Element, ctx: SvgCtx) {
  const resolver = ctx.resolveExternalSvg;
  if (!resolver) return;
  let counter = 0;
  let inlinedCount = 0;
  let hostDefs: Element | null = null;
  const importedFiles = new Map<string, { prefix: string; idMap: Map<string, string>; defsAdded: boolean; doc: Element }>();

  const getHostDefs = (): Element => {
    if (hostDefs) return hostDefs;
    const existing = rootSvg.children.find((c) => isEl(c) && c.name.toLowerCase() === "defs") as Element | undefined;
    if (existing) {
      hostDefs = existing;
      return existing;
    }
    const defs = new Element("defs", {}, []);
    defs.namespace = SVG_NS;
    defs.parent = rootSvg;
    rootSvg.children.unshift(defs);
    hostDefs = defs;
    return defs;
  };

  const rewriteRefs = (el: Element, idMap: Map<string, string>) => {
    for (const node of inOrder(el)) {
      const id = node.attribs.id;
      if (id && idMap.has(id)) node.attribs.id = idMap.get(id)!;
      for (const [k, v] of Object.entries(node.attribs)) {
        if (!v) continue;
        if (k === "href" || k === "xlink:href") {
          if (v.startsWith("#")) {
            const mapped = idMap.get(v.slice(1));
            if (mapped) node.attribs[k] = "#" + mapped;
          }
        } else if (v.includes("url(#")) {
          node.attribs[k] = v.replace(/url\(\s*['"]?#([^)'"\s]+)['"]?\s*\)/g, (whole, refId: string) => {
            const mapped = idMap.get(refId);
            return mapped ? `url(#${mapped})` : whole;
          });
        }
      }
    }
  };

  const expandTree = (container: Element, currentBase: string | undefined, depth: number, active: Set<string>) => {
    for (const el of inOrder(container)) {
      if (el.name.toLowerCase() !== "use") continue;
      const rawHref = (el.attribs.href ?? el.attribs["xlink:href"] ?? "").trim();
      const hashIdx = rawHref.indexOf("#");
      if (hashIdx <= 0) continue; // Internal `#id` or missing fragment — handled by emitter/flutter_svg.
      const filePart = rawHref.slice(0, hashIdx);
      const fragId = rawHref.slice(hashIdx + 1).trim();
      if (!fragId) continue;
      if (depth >= MAX_EXTERNAL_USE_DEPTH) {
        ctx.note?.("external svg <use> nested too deep: " + rawHref);
        continue;
      }
      if (inlinedCount >= MAX_EXTERNAL_USE_INLINES) {
        ctx.note?.("external svg <use> limit reached: " + rawHref);
        return;
      }
      const loaded = resolver(filePart, currentBase);
      if (!loaded) {
        ctx.note?.("external svg <use> file not found: " + rawHref);
        continue;
      }
      const cycleKey = `${loaded.url}#${fragId}`;
      if (active.has(cycleKey)) {
        ctx.note?.("external svg <use> cycle ignored: " + rawHref);
        continue;
      }
      let entry = importedFiles.get(loaded.url);
      if (!entry) {
        const extRoot = parseSvgDoc(loaded.text);
        if (!extRoot) {
          ctx.note?.("external svg <use> could not be parsed: " + rawHref);
          continue;
        }
        const prefix = `h2f_ext_${counter++}_`;
        const idMap = new Map<string, string>();
        for (const n of inOrder(extRoot)) {
          if (n.attribs.id && !idMap.has(n.attribs.id)) {
            idMap.set(n.attribs.id, prefix + n.attribs.id);
          }
        }
        entry = { prefix, idMap, defsAdded: false, doc: extRoot };
        importedFiles.set(loaded.url, entry);
      }
      const target = inOrder(entry.doc).find((n) => n.attribs.id === fragId);
      if (!target) {
        ctx.note?.(`external svg <use> target #${fragId} not found in ${filePart}`);
        continue;
      }
      inlinedCount++;
      const defs = getHostDefs();
      if (!entry.defsAdded) {
        entry.defsAdded = true;
        for (const n of inOrder(entry.doc)) {
          if (n.name.toLowerCase() === "defs") {
            for (const child of n.children) {
              if (!isEl(child)) continue;
              const clonedDef = child.cloneNode(true) as Element;
              rewriteRefs(clonedDef, entry.idMap);
              clonedDef.parent = defs;
              defs.children.push(clonedDef);
            }
          }
        }
      }
      const scopedTargetId = entry.idMap.get(fragId) ?? (entry.prefix + fragId);
      // Avoid duplicating the same target if referenced multiple times from the same SVG.
      const alreadyInDefs = defs.children.some((c) => isEl(c) && c.attribs.id === scopedTargetId);
      if (!alreadyInDefs) {
        const clonedTarget = target.cloneNode(true) as Element;
        rewriteRefs(clonedTarget, entry.idMap);
        clonedTarget.attribs.id = scopedTargetId;
        const nextActive = new Set(active);
        nextActive.add(cycleKey);
        expandTree(clonedTarget, loaded.url, depth + 1, nextActive);
        clonedTarget.parent = defs;
        defs.children.push(clonedTarget);
      }
      el.attribs.href = "#" + scopedTargetId;
      if ("xlink:href" in el.attribs) delete el.attribs["xlink:href"];
    }
  };

  expandTree(rootSvg, ctx.baseUrl, 0, new Set());
}

// (v2.5) svg markup carries author CSS, as the resolver's svgAuthor writes it: the markup as written so far, its style
// attributes and <style> text taken out, is read with no page CSS and nothing inherited; where the page's computed value
// differs from that one, the value is written as an attribute. Inherited paint is compared on the shapes, opacity and
// display (stop-color, stop-opacity on stops) on every element, geometry on the elements it belongs to.
const SVG_INHERITED = ["fill", "fill-opacity", "fill-rule", "stroke", "stroke-width", "stroke-opacity", "stroke-dasharray",
  "stroke-dashoffset", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "visibility"];
const SVG_OWN = ["opacity", "display", "stop-color", "stop-opacity"];
export const SVG_GEOMETRY: Record<string, string[]> = { cx: ["circle", "ellipse"], cy: ["circle", "ellipse"], r: ["circle"], rx: ["ellipse", "rect"], ry: ["ellipse", "rect"],
  x: ["rect", "image", "svg", "foreignobject", "use"], y: ["rect", "image", "svg", "foreignobject", "use"],
  width: ["rect", "image", "foreignobject", "use"], height: ["rect", "image", "foreignobject", "use"] };
const SVG_UNDRAWN = new Set(["defs", "symbol", "clippath", "mask", "pattern", "marker", "lineargradient", "radialgradient", "filter"]);
/** Text runs drawn directly inside an inline SVG. Definitions and descriptive markup do not draw in place. */
export function* svgTextRuns(el: Element, cs: (el: Element) => Style, inText = false): Generator<[Style, string]> {
  const tag = el.name.toLowerCase();
  if (el.namespace !== SVG_NS || SVG_UNDRAWN.has(tag) || ["title", "desc", "metadata", "style", "script"].includes(tag)) return;
  const style = cs(el);
  if (style.get("display") === "none") return;
  inText = inText || tag === "text";
  for (const child of el.children) {
    if (isEl(child)) yield* svgTextRuns(child, cs, inText);
    else if (inText && child.type === "text" && child.data.trim()) yield [style, child.data];
  }
}
const SVG_NO_TRANSFORM = new Set(["svg", "tspan", "textpath", "stop", "title", "desc", "metadata", "style", "script"]);
function svgValue(p: string, v: string, track: Set<string>): string {
  v = v.replace(/url\("([^"]*)"\)/g, "url($1)");
  if ((p === "fill" || p === "stroke") && track.has(p)) return "currentColor";
  if (p === "stroke-width" || p === "stroke-dashoffset" || p === "stroke-dasharray") {
    v = v.replace(/calc\(\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)(?:px)?\s*\)/gi, "$1");
  }
  if (p === "stroke-width" || p === "stroke-dashoffset") return v.replace(/px$/, "");
  if (p === "stroke-dasharray") return v.replace(/px/g, "");
  if (p in SVG_GEOMETRY) return /^-?[\d.e+-]+px$/.test(v) ? v.replace(/px$/, "") : v;
  return v;
}
function svgParseScalar(raw: string): number | null {
  const s = raw.trim();
  const m = /^(?:calc\(\s*)?([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(%)?(?:\s*\))?$/i.exec(s);
  if (!m) return null;
  const n = Number.parseFloat(m[1]!);
  if (!Number.isFinite(n)) return null;
  return m[2] ? n / 100 : n;
}

function svgSplitTopLevel(s: string, sep: "," | " "): string[] {
  const parts: string[] = [];
  let depth = 0;
  let start = -1;
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!;
    if (c === "(") {
      if (start < 0) start = i;
      depth++;
    } else if (c === ")") {
      depth = Math.max(0, depth - 1);
    } else if (depth === 0 && (sep === "," ? c === "," : /\s/.test(c))) {
      if (start >= 0) {
        const piece = s.slice(start, i).trim();
        if (piece) parts.push(piece);
        start = -1;
      }
    } else if (start < 0 && !/\s/.test(c)) {
      start = i;
    }
  }
  if (start >= 0) {
    const piece = s.slice(start).trim();
    if (piece) parts.push(piece);
  }
  return parts;
}

function svgEvalCalc(
  raw: string,
  parseUnit: (tok: string) => number | null,
  mode: "angle" | "px" | "scalar",
): number | null {
  const s = raw.trim();
  if (!s) return null;
  let pos = 0;
  const skipWs = () => { while (pos < s.length && /\s/.test(s[pos]!)) pos++; };
  type Val = { v: number; u: boolean };
  const parseExpr = (): Val | null => {
    let left = parseTerm();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "+" && ch !== "-") break;
      pos++;
      const right = parseTerm();
      if (!right) return null;
      if (left.u !== right.u && Math.abs(left.v) > 1e-12 && Math.abs(right.v) > 1e-12) return null;
      left = { v: ch === "+" ? left.v + right.v : left.v - right.v, u: left.u || right.u };
    }
    return left;
  };
  const parseTerm = (): Val | null => {
    let left = parseUnary();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "*" && ch !== "/") break;
      pos++;
      const right = parseUnary();
      if (!right) return null;
      if (ch === "*") {
        if (left.u && right.u) return null;
        left = { v: left.v * right.v, u: left.u || right.u };
      } else {
        if (right.u || Math.abs(right.v) <= 1e-12) return null;
        left = { v: left.v / right.v, u: left.u };
      }
    }
    return left;
  };
  const parseUnary = (): Val | null => {
    skipWs();
    if (s[pos] === "+") { pos++; return parseUnary(); }
    if (s[pos] === "-") { pos++; const inner = parseUnary(); return inner ? { v: -inner.v, u: inner.u } : null; }
    if (s.slice(pos, pos + 4).toLowerCase() === "calc") {
      let k = pos + 4;
      while (k < s.length && /\s/.test(s[k]!)) k++;
      if (s[k] === "(") {
        pos = k + 1;
        const inner = parseExpr();
        skipWs();
        if (!inner || s[pos] !== ")") return null;
        pos++;
        return inner;
      }
    }
    if (s[pos] === "(") {
      pos++;
      const inner = parseExpr();
      skipWs();
      if (!inner || s[pos] !== ")") return null;
      pos++;
      return inner;
    }
    const start = pos;
    while (pos < s.length && /[0-9a-zA-Z.%_-]/.test(s[pos]!)) {
      if (s[pos] === "-" && pos > start && s[pos - 1] !== "e" && s[pos - 1] !== "E") break;
      pos++;
    }
    const tok = s.slice(start, pos);
    if (!tok) return null;
    const uVal = parseUnit(tok);
    if (uVal !== null) return { v: uVal, u: true };
    const nVal = svgParseScalar(tok);
    if (nVal !== null) return { v: nVal, u: false };
    return null;
  };
  const res = parseExpr();
  skipWs();
  if (!res || pos !== s.length || !Number.isFinite(res.v)) return null;
  if (mode === "scalar") return res.u ? null : res.v;
  if (mode === "angle") return res.u || Math.abs(res.v) <= 1e-12 ? res.v : null;
  return res.v;
}

function svgParseAngleDeg(raw: string): number | null {
  return svgEvalCalc(raw, (tok) => {
    const m = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(deg|rad|grad|turn)$/i.exec(tok);
    if (!m) return null;
    const n = Number.parseFloat(m[1]!);
    if (!Number.isFinite(n)) return null;
    switch (m[2]!.toLowerCase()) {
      case "deg": return n;
      case "turn": return n * 360;
      case "grad": return n * 0.9;
      case "rad": return (n * 180) / Math.PI;
      default: return null;
    }
  }, "angle");
}

function svgParsePxLen(raw: string): number | null {
  return svgEvalCalc(raw, (tok) => {
    const m = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)px$/i.exec(tok);
    if (!m) return null;
    const n = Number.parseFloat(m[1]!);
    return Number.isFinite(n) ? n : null;
  }, "px");
}

function svgParseScalarExpr(raw: string): number | null {
  return svgEvalCalc(raw, () => null, "scalar");
}

type SvgAff3x4 = [
  number, number, number, number,
  number, number, number, number,
  number, number, number, number,
];

function mulAff(a: SvgAff3x4, b: SvgAff3x4): SvgAff3x4 {
  return [
    a[0] * b[0] + a[1] * b[4] + a[2] * b[8],
    a[0] * b[1] + a[1] * b[5] + a[2] * b[9],
    a[0] * b[2] + a[1] * b[6] + a[2] * b[10],
    a[0] * b[3] + a[1] * b[7] + a[2] * b[11] + a[3],
    a[4] * b[0] + a[5] * b[4] + a[6] * b[8],
    a[4] * b[1] + a[5] * b[5] + a[6] * b[9],
    a[4] * b[2] + a[5] * b[6] + a[6] * b[10],
    a[4] * b[3] + a[5] * b[7] + a[6] * b[11] + a[7],
    a[8] * b[0] + a[9] * b[4] + a[10] * b[8],
    a[8] * b[1] + a[9] * b[5] + a[10] * b[9],
    a[8] * b[2] + a[9] * b[6] + a[10] * b[10],
    a[8] * b[3] + a[9] * b[7] + a[10] * b[11] + a[11],
  ];
}

function svgAnalyzeCssTransform(tf: string): { collapsed: boolean; matrix2d: [number, number, number, number, number, number] | null } {
  if (!tf || tf.toLowerCase() === "none") return { collapsed: false, matrix2d: null };
  let mat: SvgAff3x4 = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0];
  let linearExact = true;
  let affineExact = true;
  const fnRe = /\b([a-z][a-z0-9]*)\s*\(/gi;
  let m: RegExpExecArray | null;
  while ((m = fnRe.exec(tf)) !== null) {
    const fn = m[1]!.toLowerCase();
    const open = m.index + m[0].length - 1;
    let depth = 1;
    let j = open + 1;
    while (j < tf.length && depth > 0) {
      if (tf[j] === "(") depth++;
      else if (tf[j] === ")") depth--;
      j++;
    }
    fnRe.lastIndex = j;
    if (depth !== 0) { linearExact = false; affineExact = false; continue; }
    const inner = tf.slice(open + 1, j - 1).trim();
    const commaArgs = svgSplitTopLevel(inner, ",");
    const args = commaArgs.length > 1 ? commaArgs : svgSplitTopLevel(inner, " ");
    if (fn === "perspective") {
      // Linear 3x3 is identity; perspective is projective rather than affine.
      affineExact = false;
    } else if (fn === "translate" || fn === "translatex" || fn === "translatey" || fn === "translatez" || fn === "translate3d") {
      const tx = fn === "translatey" || fn === "translatez" ? 0 : (args[0] ? svgParsePxLen(args[0]!) : 0);
      const ty = fn === "translatex" || fn === "translatez" ? 0 : fn === "translatey" ? (args[0] ? svgParsePxLen(args[0]!) : 0) : (args[1] ? svgParsePxLen(args[1]!) : 0);
      const tz = fn === "translatez" ? (args[0] ? svgParsePxLen(args[0]!) : 0) : fn === "translate3d" ? (args[2] ? svgParsePxLen(args[2]!) : 0) : 0;
      if (tx !== null && ty !== null && tz !== null) {
        mat = mulAff(mat, [1, 0, 0, tx, 0, 1, 0, ty, 0, 0, 1, tz]);
      } else {
        affineExact = false;
      }
    } else if (fn === "scale" || fn === "scalex" || fn === "scaley" || fn === "scalez" || fn === "scale3d") {
      const nums = args.map(svgParseScalarExpr);
      if (nums.some((n) => n !== null && Math.abs(n) <= 1e-6)) return { collapsed: true, matrix2d: null };
      if (nums.length >= 1 && nums.every((n): n is number => n !== null)) {
        const sx = fn === "scaley" || fn === "scalez" ? 1 : nums[0]!;
        const sy = fn === "scalex" || fn === "scalez" ? 1 : fn === "scaley" ? nums[0]! : (nums[1] ?? nums[0]!);
        const sz = fn === "scalez" ? nums[0]! : fn === "scale3d" ? (nums[2] ?? 1) : 1;
        mat = mulAff(mat, [sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, sz, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "matrix" && args.length >= 6) {
      const vals = args.slice(0, 6).map(svgParseScalarExpr);
      if (vals.every((v): v is number => v !== null)) {
        if (Math.abs(vals[0]! * vals[3]! - vals[1]! * vals[2]!) <= 1e-6) return { collapsed: true, matrix2d: null };
        mat = mulAff(mat, [vals[0]!, vals[2]!, 0, vals[4]!, vals[1]!, vals[3]!, 0, vals[5]!, 0, 0, 1, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "matrix" && args.length >= 4) {
      const vals = args.slice(0, 4).map(svgParseScalarExpr);
      if (vals.every((v): v is number => v !== null)) {
        if (Math.abs(vals[0]! * vals[3]! - vals[1]! * vals[2]!) <= 1e-6) return { collapsed: true, matrix2d: null };
        mat = mulAff(mat, [vals[0]!, vals[2]!, 0, 0, vals[1]!, vals[3]!, 0, 0, 0, 0, 1, 0]);
        affineExact = false;
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "matrix3d" && args.length >= 16) {
      const vals = args.slice(0, 16).map(svgParseScalarExpr);
      if (vals.every((v): v is number => v !== null)) {
        const det3 =
          vals[0]! * (vals[5]! * vals[10]! - vals[9]! * vals[6]!) -
          vals[4]! * (vals[1]! * vals[10]! - vals[9]! * vals[2]!) +
          vals[8]! * (vals[1]! * vals[6]! - vals[5]! * vals[2]!);
        if (Math.abs(det3) <= 1e-6) return { collapsed: true, matrix2d: null };
        const isAffine = Math.abs(vals[3]!) <= 1e-6 && Math.abs(vals[7]!) <= 1e-6 && Math.abs(vals[11]!) <= 1e-6 && Math.abs(vals[15]! - 1) <= 1e-6;
        if (!isAffine) affineExact = false;
        mat = mulAff(mat, [vals[0]!, vals[4]!, vals[8]!, vals[12]!, vals[1]!, vals[5]!, vals[9]!, vals[13]!, vals[2]!, vals[6]!, vals[10]!, vals[14]!]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if ((fn === "rotate" || fn === "rotatez") && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        mat = mulAff(mat, [c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0]);
        if (args.length >= 3) affineExact = false;
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotatex" && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        if (Math.abs(c) <= 1e-6) return { collapsed: true, matrix2d: null };
        mat = mulAff(mat, [1, 0, 0, 0, 0, c, -s, 0, 0, s, c, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotatey" && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        if (Math.abs(c) <= 1e-6) return { collapsed: true, matrix2d: null };
        mat = mulAff(mat, [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotate3d" && args.length >= 4) {
      const ux = svgParseScalarExpr(args[0]!), uy = svgParseScalarExpr(args[1]!), uz = svgParseScalarExpr(args[2]!);
      const deg = svgParseAngleDeg(args[3]!);
      if (ux !== null && uy !== null && uz !== null && deg !== null) {
        const len = Math.hypot(ux, uy, uz);
        if (len > 1e-9) {
          const nx = ux / len, ny = uy / len, nz = uz / len;
          const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r), t = 1 - c;
          mat = mulAff(mat, [
            t * nx * nx + c, t * nx * ny - s * nz, t * nx * nz + s * ny, 0,
            t * nx * ny + s * nz, t * ny * ny + c, t * ny * nz - s * nx, 0,
            t * nx * nz - s * ny, t * ny * nz + s * nx, t * nz * nz + c, 0,
          ]);
        }
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if ((fn === "skew" || fn === "skewx" || fn === "skewy") && args.length >= 1) {
      const ax = fn === "skewy" ? 0 : svgParseAngleDeg(args[0]!);
      const ay = fn === "skewx" ? 0 : fn === "skewy" ? svgParseAngleDeg(args[0]!) : (args[1] ? svgParseAngleDeg(args[1]!) : 0);
      if (ax !== null && ay !== null) {
        const rx = (ax * Math.PI) / 180, ry = (ay * Math.PI) / 180;
        if (Math.abs(Math.cos(rx)) <= 1e-6 || Math.abs(Math.cos(ry)) <= 1e-6) return { collapsed: true, matrix2d: null };
        mat = mulAff(mat, [1, Math.tan(rx), 0, 0, Math.tan(ry), 1, 0, 0, 0, 0, 1, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else {
      linearExact = false;
      affineExact = false;
    }
  }
  if (linearExact) {
    const det2 = mat[0] * mat[5] - mat[1] * mat[4];
    if (Math.abs(det2) <= 1e-6) return { collapsed: true, matrix2d: null };
  }
  return {
    collapsed: false,
    matrix2d: affineExact ? [mat[0], mat[4], mat[1], mat[5], mat[3], mat[7]] : null,
  };
}

function svgFmtMatNum(v: number): string {
  if (Math.abs(v) < 1e-9) return "0";
  const r = Math.round(v);
  if (Math.abs(v - r) < 1e-6) return String(r);
  return v.toFixed(6).replace(/0+$/, "").replace(/\.$/, "");
}

function svgCollapsedByCss(cs: Style): boolean {
  const scale = cs.resolved("scale").trim().toLowerCase();
  if (scale && scale !== "none") {
    for (const tok of svgSplitTopLevel(scale, " ")) {
      const n = svgParseScalarExpr(tok);
      if (n !== null && Math.abs(n) <= 1e-6) return true;
    }
  }
  const rotProp = cs.resolved("rotate").trim().toLowerCase();
  if (rotProp && rotProp !== "none") {
    const rotToks = svgSplitTopLevel(rotProp, " ");
    if (rotToks.length === 2 && (rotToks[0] === "x" || rotToks[0] === "y")) {
      const deg = svgParseAngleDeg(rotToks[1]!);
      if (deg !== null && Math.abs(Math.cos((deg * Math.PI) / 180)) <= 1e-6) return true;
    } else if (rotToks.length === 4) {
      const ax = svgParseScalarExpr(rotToks[0]!);
      const ay = svgParseScalarExpr(rotToks[1]!);
      const az = svgParseScalarExpr(rotToks[2]!);
      const deg = svgParseAngleDeg(rotToks[3]!);
      if (ax !== null && ay !== null && az !== null && deg !== null && Math.abs(az) <= 1e-6 && (Math.abs(ax) > 1e-6 || Math.abs(ay) > 1e-6)) {
        if (Math.abs(Math.cos((deg * Math.PI) / 180)) <= 1e-6) return true;
      }
    }
  }
  const tf = cs.resolved("transform").trim();
  if (svgAnalyzeCssTransform(tf).collapsed) return true;
  const filter = cs.resolved("filter").trim();
  if (filter && /\bopacity\(\s*(?:calc\(\s*)?(?:0(?:\.0+)?|\.0+)%?(?:\s*\))?\s*\)/i.test(filter)) return true;
  const clip = cs.resolved("clip-path").trim();
  if (clip && clip.toLowerCase() !== "none") {
    if (/^(?:circle\(\s*(?:calc\(\s*)?(?:0(?:\.0+)?|\.0+)(?:px|%)?(?:\s*\))?\s*(?:at\b[^)]*)?\)|ellipse\(\s*(?:(?:calc\(\s*)?(?:0(?:\.0+)?|\.0+)(?:px|%)?(?:\s*\))?\s+[^\s)]+|[^\s)]+\s+(?:calc\(\s*)?(?:0(?:\.0+)?|\.0+)(?:px|%)?(?:\s*\))?)\s*(?:at\b[^)]*)?\)|polygon\(\s*\))$/i.test(clip)) {
      return true;
    }
    const insetMatch = /^inset\(\s*([\s\S]+)\)$/i.exec(clip);
    if (insetMatch) {
      const beforeRound = insetMatch[1]!.split(/\bround\b/i)[0]!.trim();
      const toks = svgSplitTopLevel(beforeRound, " ");
      if (toks.length >= 1 && toks.length <= 4) {
        const pct = (t: string): number | null => {
          const s = t.trim();
          if (/^(?:calc\(\s*)?0(?:\.0+)?(?:px)?(?:\s*\))?$/i.test(s)) return 0;
          const pm = /^(?:calc\(\s*)?([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)%(?:\s*\))?$/i.exec(s);
          return pm ? Number.parseFloat(pm[1]!) : null;
        };
        const t = pct(toks[0]!);
        const r = pct(toks[1] ?? toks[0]!);
        const b = pct(toks[2] ?? toks[0]!);
        const l = pct(toks[3] ?? toks[1] ?? toks[0]!);
        if ((t !== null && b !== null && t + b >= 100 - 1e-6) || (l !== null && r !== null && l + r >= 100 - 1e-6)) {
          return true;
        }
      }
    }
  }
  return false;
}

function svgAuthor(src: Element[], clone: Element, dst: Element[], tracks: Set<string>[], ctx: Required<SvgCtx>) {
  const bare = clone.cloneNode(true) as Element;
  const bs = inOrder(bare);
  for (const b of bs) {
    delete b.attribs.style;
    if (b.name.toLowerCase() === "style") b.children = [];
  }
  const bareCs = new Map<Element, Style>();
  for (const b of bs) bareCs.set(b, ctx.bare(b, b === bare ? null : bareCs.get(b.parent as Element) ?? null));
  // If author CSS overrode the root `<svg>`'s `opacity`, `display`, or `visibility` presentation attribute,
  // drop the stale attribute so flutter_svg and downstream consumers observe the author CSS outcome.
  for (const rootAttr of ["opacity", "display", "visibility"] as const) {
    if (rootAttr in dst[0]!.attribs && ctx.cs(src[0]!).resolved(rootAttr) !== bareCs.get(bs[0]!)!.resolved(rootAttr)) {
      delete dst[0]!.attribs[rootAttr];
    }
  }
  // If author CSS overrode a zero root `<svg width="0" height="0">` attribute (e.g. Tailwind `size-10`, `size-auto`,
  // `w-full`, or `min-w-10 min-h-10`), update or drop the stale zero attribute so flutter_svg does not clip to 0x0.
  const posPx = (s: string): string | null => {
    const m = /^(?:calc\(\s*)?([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)px(?:\s*\))?$/i.exec(s.trim());
    return m && parseFloat(m[1]!) > 0 ? m[1]! : null;
  };
  for (const dim of ["width", "height"] as const) {
    const rawAttr = dst[0]!.attribs[dim];
    if (rawAttr === undefined || parseFloat(rawAttr) > 0) continue;
    const v = ctx.cs(src[0]!).resolved(dim).trim();
    const bv = bareCs.get(bs[0]!)!.resolved(dim).trim();
    const pPx = posPx(v);
    if (pPx) {
      dst[0]!.attribs[dim] = pPx;
    } else if (v && v !== bv && !/^(?:calc\(\s*)?0(?:\.0+)?(?:px|%)?(?:\s*\))?$/i.test(v)) {
      delete dst[0]!.attribs[dim];
    } else {
      const minPx = posPx(ctx.cs(src[0]!).resolved("min-" + dim));
      if (minPx) dst[0]!.attribs[dim] = minPx;
    }
  }
  for (let i = 1; i < src.length; i++) {
    const s = src[i]!, d = dst[i]!, b = bs[i]!;
    const tag = s.name.toLowerCase();
    let undrawn = false;
    for (let a: Element | null = s; a && a !== src[0]; a = a.parent as Element | null) if (SVG_UNDRAWN.has(a.name.toLowerCase())) { undrawn = true; break; }
    const cs = ctx.cs(s), bcs = bareCs.get(b)!;
    const props = [...(SVG_SHAPES.has(tag) ? SVG_INHERITED : []), ...SVG_OWN.filter((p) => tag === "stop" || !p.startsWith("stop-")), ...Object.keys(SVG_GEOMETRY).filter((p) => SVG_GEOMETRY[p]!.includes(tag))];
    for (const p of props) {
      const v = cs.resolved(p), bv = bcs.resolved(p);
      if (!v || v === bv) continue;
      if ((p === "display" || p === "visibility") && (v === "none") === (bv === "none") && (v === "visible") === (bv === "visible")) continue;
      if ((p === "fill" || p === "stroke") && tracks[i]!.has(p) && d.attribs[p] === "currentColor") continue;
      const w = svgValue(p, v, tracks[i]!);
      if (d.attribs[p] === w) continue;
      setAttr(d, p, w);
    }
    if (!SVG_UNDRAWN.has(tag) && svgCollapsedByCss(cs)) {
      setAttr(d, "display", "none");
      continue;
    }
    if (!SVG_NO_TRANSFORM.has(tag)) {
      const cssTf = cs.resolved("transform").trim();
      const hasOwnCssTf = cs.get("transform") !== "none" && cs.get("transform") !== bcs.get("transform");
      const noIndivTf =
        cs.resolved("translate").trim().toLowerCase() === "none" &&
        cs.resolved("rotate").trim().toLowerCase() === "none" &&
        cs.resolved("scale").trim().toLowerCase() === "none";
      if (hasOwnCssTf && noIndivTf) {
        const analyzed = svgAnalyzeCssTransform(cssTf);
        if (analyzed.matrix2d) {
          let [a, b2, c, d2, e, f] = analyzed.matrix2d;
          let originOk = true;
          if (cs.get("transform-origin") !== bcs.get("transform-origin")) {
            const oToks = svgSplitTopLevel(cs.resolved("transform-origin").trim(), " ");
            const ox = oToks[0] ? svgParsePxLen(oToks[0]!) : null;
            const oy = oToks[1] ? svgParsePxLen(oToks[1]!) : 0;
            const oz = oToks[2] ? svgParsePxLen(oToks[2]!) : 0;
            if (ox !== null && oy !== null && oz !== null && Math.abs(oz) <= 1e-6) {
              e = e + ox - (a * ox + c * oy);
              f = f + oy - (b2 * ox + d2 * oy);
            } else {
              originOk = false;
            }
          }
          if (originOk) {
            const isIdentity =
              Math.abs(a - 1) <= 1e-6 &&
              Math.abs(b2) <= 1e-6 &&
              Math.abs(c) <= 1e-6 &&
              Math.abs(d2 - 1) <= 1e-6 &&
              Math.abs(e) <= 1e-6 &&
              Math.abs(f) <= 1e-6;
            if (isIdentity) {
              delete d.attribs.transform;
            } else {
              setAttr(d, "transform", `matrix(${svgFmtMatNum(a)} ${svgFmtMatNum(b2)} ${svgFmtMatNum(c)} ${svgFmtMatNum(d2)} ${svgFmtMatNum(e)} ${svgFmtMatNum(f)})`);
            }
            const st = d.attribs.style;
            if (st && /\btransform\s*:/i.test(st)) {
              const kept = st
                .split(";")
                .map((p) => p.trim())
                .filter((p) => p.length > 0 && p.split(":")[0]!.trim().toLowerCase() !== "transform");
              if (kept.length) d.attribs.style = kept.join("; ");
              else delete d.attribs.style;
            }
            continue;
          }
        }
      }
    }
    if (undrawn || SVG_NO_TRANSFORM.has(tag)) continue;
    const moved = ["transform", "translate", "rotate", "scale"].some((p) => cs.get(p) !== "none" && cs.get(p) !== bcs.get(p));
    if (moved) ctx.note("svg <" + tag + ">: a CSS transform is not written into the markup yet (the resolver writes it as a matrix)");
  }
  // flutter_svg treats `visibility="hidden"` on an ancestor `<svg>` or `<g>` as hiding its entire subtree even when
  // a descendant restores `visibility="visible"`. Because every hidden shape already carries `visibility="hidden"`
  // directly, drop `visibility="hidden"` from any container that has a visible non-undrawn descendant shape.
  const hasVisibleDescendant = new Set<Element>();
  for (let i = 1; i < src.length; i++) {
    const s = src[i]!;
    const tag = s.name.toLowerCase();
    if (!SVG_SHAPES.has(tag)) continue;
    let undrawn = false;
    for (let a: Element | null = s; a && a !== src[0]; a = a.parent as Element | null) {
      if (SVG_UNDRAWN.has(a.name.toLowerCase())) { undrawn = true; break; }
    }
    if (undrawn) continue;
    if (ctx.cs(s).resolved("visibility") === "visible" && ctx.cs(s).resolved("display") !== "none") {
      for (let a: Element | null = s.parent as Element | null; a; a = a.parent as Element | null) {
        hasVisibleDescendant.add(a);
        if (a === src[0]) break;
      }
    }
  }
  for (let i = 0; i < src.length; i++) {
    if (!hasVisibleDescendant.has(src[i]!)) continue;
    const vis = (dst[i]!.attribs.visibility ?? "").trim().toLowerCase();
    if (vis === "hidden" || vis === "collapse") {
      delete dst[i]!.attribs.visibility;
    }
    const st = dst[i]!.attribs.style;
    if (st && /\bvisibility\s*:/i.test(st)) {
      const kept = st
        .split(";")
        .map((p) => p.trim())
        .filter((p) => p.length > 0 && p.split(":")[0]!.trim().toLowerCase() !== "visibility");
      if (kept.length) dst[i]!.attribs.style = kept.join("; ");
      else delete dst[i]!.attribs.style;
    }
  }
}
