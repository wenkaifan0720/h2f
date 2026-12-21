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
  for (let i = 0; i < src.length; i++) {
    const s = src[i]!;
    if (s.name.toLowerCase() === "symbol" || (s.parent && inSymbol.has(s.parent as Element))) {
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
  width: ["rect", "image", "svg", "foreignobject", "use"], height: ["rect", "image", "svg", "foreignobject", "use"] };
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
function svgAuthor(src: Element[], clone: Element, dst: Element[], tracks: Set<string>[], ctx: Required<SvgCtx>) {
  const bare = clone.cloneNode(true) as Element;
  const bs = inOrder(bare);
  for (const b of bs) {
    delete b.attribs.style;
    if (b.name.toLowerCase() === "style") b.children = [];
  }
  const bareCs = new Map<Element, Style>();
  for (const b of bs) bareCs.set(b, ctx.bare(b, b === bare ? null : bareCs.get(b.parent as Element) ?? null));
  // If author CSS overrode the root `<svg>`'s `opacity` presentation attribute (e.g. `<svg opacity="0" style="opacity:1">`),
  // drop the stale attribute so flutter_svg does not hide or double-dim a glyph whose opacity is applied on the outer widget.
  if ("opacity" in dst[0]!.attribs && ctx.cs(src[0]!).resolved("opacity") !== bareCs.get(bs[0]!)!.resolved("opacity")) {
    delete dst[0]!.attribs.opacity;
  }
  // If author CSS overrode a zero root `<svg width="0" height="0">` attribute to a positive size (e.g. Tailwind `size-10`),
  // replace the stale zero attribute so flutter_svg does not clip the glyph to 0x0.
  for (const dim of ["width", "height"] as const) {
    const rawAttr = dst[0]!.attribs[dim];
    if (rawAttr === undefined || parseFloat(rawAttr) > 0) continue;
    const v = ctx.cs(src[0]!).resolved(dim);
    const m = /^(?:calc\(\s*)?([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)px(?:\s*\))?$/i.exec(v.trim());
    if (m && parseFloat(m[1]!) > 0) dst[0]!.attribs[dim] = m[1]!;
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
    if (undrawn || SVG_NO_TRANSFORM.has(tag)) continue;
    const moved = ["transform", "translate", "rotate", "scale"].some((p) => cs.get(p) !== "none" && cs.get(p) !== bcs.get(p));
    if (moved) ctx.note("svg <" + tag + ">: a CSS transform is not written into the markup yet (the resolver writes it as a matrix)");
  }
}
