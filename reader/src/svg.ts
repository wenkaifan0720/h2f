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
import { viewport, type Style } from "./computed";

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

type SvgContainerSize = { w: number; h: number };
let activeSvgContainer: SvgContainerSize | null = null;

function svgResolveContainerSize(svg: Element, ctx: SvgCtx): SvgContainerSize | null {
  const vp = viewport();
  if (!(vp.width > 0 && vp.height > 0)) return null;
  const px = (raw: string | undefined): number | null => {
    if (!raw) return null;
    const m = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)px$/i.exec(raw.trim());
    if (!m) return null;
    const n = Number.parseFloat(m[1]!);
    return Number.isFinite(n) ? n : null;
  };
  const evalLen = (raw: string | undefined, avail: number, cs: Style, cq: SvgContainerSize): number | null => {
    if (!raw) return null;
    const s = raw.trim();
    if (!s || /^(?:auto|none|normal|max-content|min-content|fit-content|stretch)$/i.test(s)) return null;
    const direct = px(s);
    if (direct !== null) return direct;
    const prev = activeSvgContainer;
    activeSvgContainer = cq;
    try {
      return svgEvalCalc(s, "px", avail, cs);
    } finally {
      activeSvgContainer = prev;
    }
  };
  const ancestors: Element[] = [];
  for (let p = svg.parent; p && isEl(p); p = p.parent) {
    ancestors.push(p);
  }
  ancestors.reverse();
  let availW = vp.width;
  let availH = vp.height;
  let cqW = vp.width;
  let cqH = vp.height;
  for (const anc of ancestors) {
    const tag = anc.name.toLowerCase();
    if (tag === "html" || tag === "body") continue;
    const pcs = ctx.cs(anc);
    const disp = pcs.resolved("display").trim().toLowerCase();
    if (disp === "contents") continue;
    const cq: SvgContainerSize = { w: cqW, h: cqH };
    const isContentBox = pcs.resolved("box-sizing").trim().toLowerCase() === "content-box";
    const padX = (evalLen(pcs.resolved("padding-left"), availW, pcs, cq) ?? 0) + (evalLen(pcs.resolved("padding-right"), availW, pcs, cq) ?? 0);
    const bL = /^(?:none|hidden)$/i.test(pcs.resolved("border-left-style")) ? 0 : (px(pcs.resolved("border-left-width")) ?? 0);
    const bR = /^(?:none|hidden)$/i.test(pcs.resolved("border-right-style")) ? 0 : (px(pcs.resolved("border-right-width")) ?? 0);
    const edgeX = padX + bL + bR;
    const mL = evalLen(pcs.resolved("margin-left"), availW, pcs, cq) ?? 0;
    const mR = evalLen(pcs.resolved("margin-right"), availW, pcs, cq) ?? 0;
    const toOuterW = (v: number): number => (isContentBox ? v + edgeX : v);
    const declW = evalLen(pcs.resolved("width"), availW, pcs, cq);
    let outerW: number | null = declW !== null ? toOuterW(declW) : null;
    if (outerW === null) {
      const parentEl = anc.parent && isEl(anc.parent) ? anc.parent : null;
      const parentCs = parentEl ? ctx.cs(parentEl) : null;
      const parentDisp = parentCs?.resolved("display").trim().toLowerCase() ?? "";
      const parentDir = parentCs?.resolved("flex-direction").trim().toLowerCase() ?? "row";
      const isFlexRow = (parentDisp === "flex" || parentDisp === "inline-flex") && !parentDir.startsWith("column");
      if (isFlexRow && parentEl) {
        const myGrow = Number.parseFloat(pcs.resolved("flex-grow")) || 0;
        if (myGrow > 0) {
          const gap = evalLen(parentCs!.resolved("column-gap"), availW, parentCs!, cq) ?? evalLen(parentCs!.resolved("gap"), availW, parentCs!, cq) ?? 0;
          const sibs = parentEl.children.filter((c): c is Element => isEl(c) && ctx.cs(c).resolved("display").trim().toLowerCase() !== "none");
          let fixedSum = Math.max(0, sibs.length - 1) * gap;
          let growSum = 0;
          let ok = true;
          for (const sib of sibs) {
            const scs = ctx.cs(sib);
            const g = Number.parseFloat(scs.resolved("flex-grow")) || 0;
            const sw = evalLen(scs.resolved("width"), availW, scs, cq);
            const sb = evalLen(scs.resolved("flex-basis"), availW, scs, cq);
            if (g > 0) {
              growSum += g;
              if (sb !== null && sb > 0) fixedSum += sb;
            } else if (sw !== null) {
              const sIsCb = scs.resolved("box-sizing").trim().toLowerCase() === "content-box";
              const sEdge = sIsCb
                ? (px(scs.resolved("padding-left")) ?? 0) + (px(scs.resolved("padding-right")) ?? 0) +
                  (/^(?:none|hidden)$/i.test(scs.resolved("border-left-style")) ? 0 : (px(scs.resolved("border-left-width")) ?? 0)) +
                  (/^(?:none|hidden)$/i.test(scs.resolved("border-right-style")) ? 0 : (px(scs.resolved("border-right-width")) ?? 0))
                : 0;
              fixedSum += sw + sEdge;
            } else {
              ok = false;
              break;
            }
          }
          if (ok && growSum > 0) {
            const myBasis = evalLen(pcs.resolved("flex-basis"), availW, pcs, cq) ?? 0;
            outerW = Math.max(0, myBasis + ((availW - fixedSum) * myGrow) / growSum - mL - mR);
          }
        }
      } else if (disp !== "inline" && disp !== "inline-block" && disp !== "inline-flex" && disp !== "inline-grid") {
        outerW = Math.max(0, availW - mL - mR);
      }
    }
    if (outerW !== null) {
      const maxW = evalLen(pcs.resolved("max-width"), availW, pcs, cq);
      const minW = evalLen(pcs.resolved("min-width"), availW, pcs, cq);
      if (maxW !== null) outerW = Math.min(outerW, toOuterW(maxW));
      if (minW !== null) outerW = Math.max(outerW, toOuterW(minW));
    }
    const contentW = outerW !== null ? Math.max(0, outerW - edgeX) : availW;

    const padY = (evalLen(pcs.resolved("padding-top"), availW, pcs, cq) ?? 0) + (evalLen(pcs.resolved("padding-bottom"), availW, pcs, cq) ?? 0);
    const bT = /^(?:none|hidden)$/i.test(pcs.resolved("border-top-style")) ? 0 : (px(pcs.resolved("border-top-width")) ?? 0);
    const bB = /^(?:none|hidden)$/i.test(pcs.resolved("border-bottom-style")) ? 0 : (px(pcs.resolved("border-bottom-width")) ?? 0);
    const edgeY = padY + bT + bB;
    const toOuterH = (v: number): number => (isContentBox ? v + edgeY : v);
    const declH = evalLen(pcs.resolved("height"), availH, pcs, cq);
    let outerH: number | null = declH !== null ? toOuterH(declH) : null;
    if (outerH !== null) {
      const maxH = evalLen(pcs.resolved("max-height"), availH, pcs, cq);
      const minH = evalLen(pcs.resolved("min-height"), availH, pcs, cq);
      if (maxH !== null) outerH = Math.min(outerH, toOuterH(maxH));
      if (minH !== null) outerH = Math.max(outerH, toOuterH(minH));
    }
    const contentH = outerH !== null ? Math.max(0, outerH - edgeY) : null;

    availW = contentW;
    if (contentH !== null) availH = contentH;
    const ct = pcs.resolved("container-type").trim().toLowerCase();
    if (ct && ct !== "normal") {
      if (ct.includes("inline-size") || ct === "size") cqW = contentW;
      if (ct === "size" && contentH !== null) cqH = contentH;
    }
  }
  return { w: cqW, h: cqH };
}

export function svgMarkup(svg: Element, ctx: SvgCtx): string {
  const prevContainer = activeSvgContainer;
  activeSvgContainer = svgResolveContainerSize(svg, ctx);
  try {
    return svgMarkupInner(svg, ctx);
  } finally {
    activeSvgContainer = prevContainer;
  }
}

function svgMarkupInner(svg: Element, ctx: SvgCtx): string {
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
        if ((p === "fill-opacity" || p === "stroke-opacity") && v.includes("(")) {
          const ev = svgEvalCalc(v, "scalar", undefined, cs);
          if (ev !== null) v = svgFmtMatNum(Math.max(0, Math.min(1, ev)));
        }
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
        if (p === "stroke-width" && v.trim().endsWith("%")) {
          const vb = svgNearestViewBox(s, svg, ctx as Required<SvgCtx>);
          if (vb) {
            const resolvedSw = svgParseSvgLen(v, Math.hypot(vb.w, vb.h) / Math.SQRT2, cs);
            if (resolvedSw !== null) v = svgFmtMatNum(resolvedSw);
          }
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
function svgValue(p: string, v: string, track: Set<string>, cs?: Style): string {
  v = v.replace(/url\("([^"]*)"\)/g, "url($1)");
  if ((p === "fill" || p === "stroke") && track.has(p)) return "currentColor";
  if ((p === "opacity" || p === "fill-opacity" || p === "stroke-opacity") && v.includes("(")) {
    const ev = svgEvalCalc(v, "scalar", undefined, cs);
    if (ev !== null) return svgFmtMatNum(Math.max(0, Math.min(1, ev)));
  }
  if (p === "stroke-width" || p === "stroke-dashoffset" || p === "stroke-dasharray") {
    v = v.replace(/calc\(\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)(?:px)?\s*\)/gi, "$1");
  }
  if (p === "stroke-width" || p === "stroke-dashoffset") return v.replace(/px$/, "");
  if (p === "stroke-dasharray") return v.replace(/px/g, "");
  if (p in SVG_GEOMETRY) return /^-?[\d.e+-]+px$/.test(v) ? v.replace(/px$/, "") : v;
  return v;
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

type SvgCalcDims = Map<string, number>;
type SvgCalcVal = { v: number; dims: SvgCalcDims };

function svgDimsOne(unit: string): SvgCalcDims {
  const m = new Map<string, number>();
  m.set(unit, 1);
  return m;
}

function svgDimsEqual(a: SvgCalcDims, b: SvgCalcDims): boolean {
  if (a.size !== b.size) return false;
  for (const [k, v] of a) if (b.get(k) !== v) return false;
  return true;
}

function svgDimsCombine(a: SvgCalcDims, b: SvgCalcDims, sign: 1 | -1): SvgCalcDims {
  const out = new Map(a);
  for (const [k, v] of b) {
    const next = (out.get(k) ?? 0) + sign * v;
    if (next === 0) out.delete(k);
    else out.set(k, next);
  }
  return out;
}

function svgParseCalcLeaf(tok: string, refBasis?: number, cs?: Style): SvgCalcVal | null {
  const numM = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.exec(tok);
  if (numM) {
    const n = Number.parseFloat(tok);
    return Number.isFinite(n) ? { v: n, dims: new Map() } : null;
  }
  const pctM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)%$/i.exec(tok);
  if (pctM) {
    const n = Number.parseFloat(pctM[1]!);
    if (!Number.isFinite(n)) return null;
    if (refBasis !== undefined) return { v: (n / 100) * refBasis, dims: svgDimsOne("len") };
    return { v: n, dims: svgDimsOne("pct") };
  }
  const angM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(deg|rad|grad|turn)$/i.exec(tok);
  if (angM) {
    const n = Number.parseFloat(angM[1]!);
    if (!Number.isFinite(n)) return null;
    switch (angM[2]!.toLowerCase()) {
      case "deg": return { v: n, dims: svgDimsOne("angle") };
      case "turn": return { v: n * 360, dims: svgDimsOne("angle") };
      case "grad": return { v: n * 0.9, dims: svgDimsOne("angle") };
      case "rad": return { v: (n * 180) / Math.PI, dims: svgDimsOne("angle") };
      default: return null;
    }
  }
  const lenM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px|in|cm|mm|pt|pc|q)$/i.exec(tok);
  if (lenM) {
    const n = Number.parseFloat(lenM[1]!);
    if (!Number.isFinite(n)) return null;
    switch (lenM[2]!.toLowerCase()) {
      case "px": return { v: n, dims: svgDimsOne("len") };
      case "in": return { v: n * 96, dims: svgDimsOne("len") };
      case "cm": return { v: (n * 96) / 2.54, dims: svgDimsOne("len") };
      case "mm": return { v: (n * 96) / 25.4, dims: svgDimsOne("len") };
      case "pt": return { v: (n * 96) / 72, dims: svgDimsOne("len") };
      case "pc": return { v: n * 16, dims: svgDimsOne("len") };
      case "q": return { v: (n * 96) / 101.6, dims: svgDimsOne("len") };
      default: return null;
    }
  }
  const timeM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(m?s)$/i.exec(tok);
  if (timeM) {
    const n = Number.parseFloat(timeM[1]!);
    if (!Number.isFinite(n)) return null;
    return { v: timeM[2]!.toLowerCase() === "ms" ? n : n * 1000, dims: svgDimsOne("time") };
  }
  const resM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(dpi|dpcm|dppx|x)$/i.exec(tok);
  if (resM) {
    const n = Number.parseFloat(resM[1]!);
    if (!Number.isFinite(n)) return null;
    switch (resM[2]!.toLowerCase()) {
      case "dppx":
      case "x":
        return { v: n, dims: svgDimsOne("res") };
      case "dpi":
        return { v: n / 96, dims: svgDimsOne("res") };
      case "dpcm":
        return { v: (n * 2.54) / 96, dims: svgDimsOne("res") };
      default:
        return null;
    }
  }
  const dimM = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(rem|em|vw|vh|vmin|vmax|vi|vb|svw|svh|svi|svb|svmin|svmax|lvw|lvh|lvi|lvb|lvmin|lvmax|dvw|dvh|dvi|dvb|dvmin|dvmax|cqw|cqh|cqi|cqb|cqmin|cqmax|ch|rch|ex|rex|cap|rcap|ic|ric|lh|rlh|k?hz)$/i.exec(tok);
  if (dimM) {
    const n = Number.parseFloat(dimM[1]!);
    if (!Number.isFinite(n)) return null;
    const u = dimM[2]!.toLowerCase();
    if (u === "khz") return { v: n * 1000, dims: svgDimsOne("freq") };
    if (u === "hz") return { v: n, dims: svgDimsOne("freq") };
    if (cs) {
      if (u === "rem" && cs.rootFontSize() > 0) return { v: n * cs.rootFontSize(), dims: svgDimsOne("len") };
      if (u === "em" && cs.fontSize() > 0) return { v: n * cs.fontSize(), dims: svgDimsOne("len") };
      const vp = viewport();
      if (vp.width > 0 && vp.height > 0) {
        if (u === "vw" || u === "svw" || u === "lvw" || u === "dvw" || u === "vi" || u === "svi" || u === "lvi" || u === "dvi") {
          return { v: (n * vp.width) / 100, dims: svgDimsOne("len") };
        }
        if (u === "vh" || u === "svh" || u === "lvh" || u === "dvh" || u === "vb" || u === "svb" || u === "lvb" || u === "dvb") {
          return { v: (n * vp.height) / 100, dims: svgDimsOne("len") };
        }
        if (u === "vmin" || u === "svmin" || u === "lvmin" || u === "dvmin") {
          return { v: (n * Math.min(vp.width, vp.height)) / 100, dims: svgDimsOne("len") };
        }
        if (u === "vmax" || u === "svmax" || u === "lvmax" || u === "dvmax") {
          return { v: (n * Math.max(vp.width, vp.height)) / 100, dims: svgDimsOne("len") };
        }
        const cq = activeSvgContainer ?? { w: vp.width, h: vp.height };
        if (u === "cqw" || u === "cqi") {
          return { v: (n * cq.w) / 100, dims: svgDimsOne("len") };
        }
        if (u === "cqh" || u === "cqb") {
          return { v: (n * cq.h) / 100, dims: svgDimsOne("len") };
        }
        if (u === "cqmin") {
          return { v: (n * Math.min(cq.w, cq.h)) / 100, dims: svgDimsOne("len") };
        }
        if (u === "cqmax") {
          return { v: (n * Math.max(cq.w, cq.h)) / 100, dims: svgDimsOne("len") };
        }
      }
    }
    return { v: n, dims: svgDimsOne(`u:${u}`) };
  }
  return null;
}

function svgEvalCalc(raw: string, mode: "angle" | "px" | "svgLen" | "scalar", refBasis?: number, cs?: Style): number | null {
  const s = raw.trim();
  if (!s) return null;
  let pos = 0;
  const skipWs = () => { while (pos < s.length && /\s/.test(s[pos]!)) pos++; };
  const addSub = (left: SvgCalcVal, right: SvgCalcVal, op: "+" | "-"): SvgCalcVal | null => {
    if (svgDimsEqual(left.dims, right.dims)) {
      return { v: op === "+" ? left.v + right.v : left.v - right.v, dims: left.dims };
    }
    if (left.dims.size === 0 && Math.abs(left.v) <= 1e-12) {
      return { v: op === "+" ? right.v : -right.v, dims: right.dims };
    }
    if (right.dims.size === 0 && Math.abs(right.v) <= 1e-12) {
      return { v: left.v, dims: left.dims };
    }
    return null;
  };
  const parseExpr = (): SvgCalcVal | null => {
    let left = parseTerm();
    if (!left) return null;
    while (true) {
      skipWs();
      const ch = s[pos];
      if (ch !== "+" && ch !== "-") break;
      pos++;
      const right = parseTerm();
      if (!right) return null;
      const next = addSub(left, right, ch);
      if (!next) return null;
      left = next;
    }
    return left;
  };
  const parseTerm = (): SvgCalcVal | null => {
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
        left = { v: left.v * right.v, dims: svgDimsCombine(left.dims, right.dims, 1) };
      } else {
        if (Math.abs(right.v) <= 1e-12) return null;
        left = { v: left.v / right.v, dims: svgDimsCombine(left.dims, right.dims, -1) };
      }
    }
    return left;
  };
  const parseMathFn = (fn: "calc" | "min" | "max" | "clamp" | "abs"): SvgCalcVal | null => {
    const args: SvgCalcVal[] = [];
    while (true) {
      const arg = parseExpr();
      if (!arg) return null;
      args.push(arg);
      skipWs();
      if (s[pos] === ",") { pos++; continue; }
      if (s[pos] === ")") { pos++; break; }
      return null;
    }
    if (fn === "calc") return args.length === 1 ? args[0]! : null;
    if (fn === "abs") return args.length === 1 ? { v: Math.abs(args[0]!.v), dims: args[0]!.dims } : null;
    if (fn === "clamp" && args.length !== 3) return null;
    if (args.length < 1) return null;
    let commonDims = args[0]!.dims;
    for (const a of args) {
      if (a.dims.size > 0) { commonDims = a.dims; break; }
    }
    for (const a of args) {
      if (!svgDimsEqual(a.dims, commonDims) && !(a.dims.size === 0 && Math.abs(a.v) <= 1e-12)) return null;
    }
    if (fn === "min") return { v: Math.min(...args.map((a) => a.v)), dims: commonDims };
    if (fn === "max") return { v: Math.max(...args.map((a) => a.v)), dims: commonDims };
    return { v: Math.max(args[0]!.v, Math.min(args[1]!.v, args[2]!.v)), dims: commonDims };
  };
  const parseUnary = (): SvgCalcVal | null => {
    skipWs();
    if (s[pos] === "+") { pos++; return parseUnary(); }
    if (s[pos] === "-") { pos++; const inner = parseUnary(); return inner ? { v: -inner.v, dims: inner.dims } : null; }
    const fnM = /^(calc|min|max|clamp|abs)\s*\(/i.exec(s.slice(pos));
    if (fnM) {
      pos += fnM[0].length;
      return parseMathFn(fnM[1]!.toLowerCase() as "calc" | "min" | "max" | "clamp" | "abs");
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
    while (pos < s.length && /[0-9a-zA-Z.%_+-]/.test(s[pos]!)) {
      if (
        (s[pos] === "+" || s[pos] === "-") &&
        !(pos >= start + 2 && (s[pos - 1] === "e" || s[pos - 1] === "E") && /[0-9.]/.test(s[pos - 2]!))
      ) {
        break;
      }
      pos++;
    }
    const tok = s.slice(start, pos);
    if (!tok) return null;
    return svgParseCalcLeaf(tok, mode === "px" || mode === "svgLen" ? refBasis : undefined, cs);
  };
  const res = parseExpr();
  skipWs();
  if (!res || pos !== s.length || !Number.isFinite(res.v)) return null;
  if (mode === "scalar") {
    if (res.dims.size === 0) return res.v;
    if (res.dims.size === 1 && res.dims.get("pct") === 1) return res.v / 100;
    return null;
  }
  if (mode === "angle") {
    if (res.dims.size === 1 && res.dims.get("angle") === 1) return res.v;
    if (res.dims.size === 0 && Math.abs(res.v) <= 1e-12) return 0;
    return null;
  }
  if (mode === "svgLen") {
    if (res.dims.size === 0) return res.v;
    if (res.dims.size === 1 && res.dims.get("len") === 1) return res.v;
    return null;
  }
  if (res.dims.size === 1 && res.dims.get("len") === 1) return res.v;
  if (res.dims.size === 0 && Math.abs(res.v) <= 1e-12) return 0;
  return null;
}

function svgParseAngleDeg(raw: string, cs?: Style): number | null {
  return svgEvalCalc(raw, "angle", undefined, cs);
}

function svgParsePxLen(raw: string, refBasis?: number, cs?: Style): number | null {
  return svgEvalCalc(raw, "px", refBasis, cs);
}

function svgParseSvgLen(raw: string, refBasis?: number, cs?: Style): number | null {
  return svgEvalCalc(raw, "svgLen", refBasis, cs);
}

function svgParseScalarExpr(raw: string, cs?: Style): number | null {
  return svgEvalCalc(raw, "scalar", undefined, cs);
}

type SvgRefBox = { x: number; y: number; w: number; h: number };

function svgParsePlainDim(raw: string | undefined): number | null {
  if (!raw) return null;
  const s = raw.trim();
  const m = /^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)(px)?$/i.exec(s);
  if (!m) return null;
  const n = Number.parseFloat(m[1]!);
  return Number.isFinite(n) ? n : null;
}

function svgFindById(root: Element, id: string): Element | null {
  for (const el of inOrder(root)) {
    if (el.attribs.id === id) return el;
  }
  return null;
}

function svgPathBBox(d: string): SvgRefBox | null {
  if (!d) return null;
  let pos = 0;
  const len = d.length;
  const skipSep = () => { while (pos < len && (d[pos] === "," || /\s/.test(d[pos]!))) pos++; };
  const readNum = (): number | null => {
    skipSep();
    const m = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?/i.exec(d.slice(pos));
    if (!m) return null;
    pos += m[0].length;
    const n = Number.parseFloat(m[0]);
    return Number.isFinite(n) ? n : null;
  };
  const readFlag = (): number | null => {
    skipSep();
    if (pos >= len) return null;
    const ch = d[pos];
    if (ch === "0" || ch === "1") { pos++; return ch === "1" ? 1 : 0; }
    return null;
  };
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  let hasPt = false;
  let moveMinX = Infinity, moveMinY = Infinity, moveMaxX = -Infinity, moveMaxY = -Infinity;
  let hasMovePt = false;
  const addPt = (x: number, y: number) => {
    if (!Number.isFinite(x) || !Number.isFinite(y)) return;
    hasPt = true;
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  };
  const addMovePt = (x: number, y: number) => {
    if (!Number.isFinite(x) || !Number.isFinite(y)) return;
    hasMovePt = true;
    if (x < moveMinX) moveMinX = x;
    if (x > moveMaxX) moveMaxX = x;
    if (y < moveMinY) moveMinY = y;
    if (y > moveMaxY) moveMaxY = y;
  };
  const addQuad = (x0: number, y0: number, x1: number, y1: number, x2: number, y2: number) => {
    addPt(x0, y0);
    addPt(x2, y2);
    const dx = x0 - 2 * x1 + x2;
    if (Math.abs(dx) > 1e-12) {
      const t = (x0 - x1) / dx;
      if (t > 0 && t < 1) {
        const mt = 1 - t;
        addPt(mt * mt * x0 + 2 * mt * t * x1 + t * t * x2, mt * mt * y0 + 2 * mt * t * y1 + t * t * y2);
      }
    }
    const dy = y0 - 2 * y1 + y2;
    if (Math.abs(dy) > 1e-12) {
      const t = (y0 - y1) / dy;
      if (t > 0 && t < 1) {
        const mt = 1 - t;
        addPt(mt * mt * x0 + 2 * mt * t * x1 + t * t * x2, mt * mt * y0 + 2 * mt * t * y1 + t * t * y2);
      }
    }
  };
  const addCubic = (x0: number, y0: number, x1: number, y1: number, x2: number, y2: number, x3: number, y3: number) => {
    addPt(x0, y0);
    addPt(x3, y3);
    const eval1 = (p0: number, p1: number, p2: number, p3: number, t: number) => {
      const mt = 1 - t;
      return mt * mt * mt * p0 + 3 * mt * mt * t * p1 + 3 * mt * t * t * p2 + t * t * t * p3;
    };
    const solveAxis = (p0: number, p1: number, p2: number, p3: number) => {
      const a = 3 * (-p0 + 3 * p1 - 3 * p2 + p3);
      const b = 6 * (p0 - 2 * p1 + p2);
      const c = 3 * (p1 - p0);
      const roots: number[] = [];
      if (Math.abs(a) < 1e-12) {
        if (Math.abs(b) > 1e-12) roots.push(-c / b);
      } else {
        const disc = b * b - 4 * a * c;
        if (disc >= 0) {
          const sq = Math.sqrt(disc);
          roots.push((-b + sq) / (2 * a), (-b - sq) / (2 * a));
        }
      }
      for (const t of roots) {
        if (t > 0 && t < 1) addPt(eval1(x0, x1, x2, x3, t), eval1(y0, y1, y2, y3, t));
      }
    };
    solveAxis(x0, x1, x2, x3);
    solveAxis(y0, y1, y2, y3);
  };
  const addArc = (x1: number, y1: number, rxIn: number, ryIn: number, phiDeg: number, largeArc: number, sweep: number, x2: number, y2: number) => {
    addPt(x1, y1);
    addPt(x2, y2);
    let rx = Math.abs(rxIn), ry = Math.abs(ryIn);
    if (rx < 1e-9 || ry < 1e-9 || (Math.abs(x1 - x2) < 1e-9 && Math.abs(y1 - y2) < 1e-9)) return;
    const phi = (phiDeg * Math.PI) / 180;
    const cosP = Math.cos(phi), sinP = Math.sin(phi);
    const dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2;
    const x1p = cosP * dx2 + sinP * dy2;
    const y1p = -sinP * dx2 + cosP * dy2;
    const lam = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
    if (lam > 1) { const sq = Math.sqrt(lam); rx *= sq; ry *= sq; }
    const rx2 = rx * rx, ry2 = ry * ry, x1p2 = x1p * x1p, y1p2 = y1p * y1p;
    const num = Math.max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2);
    const den = rx2 * y1p2 + ry2 * x1p2;
    if (den < 1e-12) return;
    const coef = (largeArc === sweep ? -1 : 1) * Math.sqrt(num / den);
    const cxp = (coef * rx * y1p) / ry;
    const cyp = (-coef * ry * x1p) / rx;
    const cx = cosP * cxp - sinP * cyp + (x1 + x2) / 2;
    const cy = sinP * cxp + cosP * cyp + (y1 + y2) / 2;
    const vecAngle = (ux: number, uy: number, vx: number, vy: number) => {
      const dot = ux * vx + uy * vy;
      const mag = Math.hypot(ux, uy) * Math.hypot(vx, vy);
      const a = Math.acos(Math.max(-1, Math.min(1, dot / mag)));
      return ux * vy - uy * vx < 0 ? -a : a;
    };
    const t1 = vecAngle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
    let dt = vecAngle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
    if (!sweep && dt > 0) dt -= 2 * Math.PI;
    else if (sweep && dt < 0) dt += 2 * Math.PI;
    const tx0 = Math.atan2(-ry * sinP, rx * cosP);
    const ty0 = Math.atan2(ry * cosP, rx * sinP);
    const tMin = Math.min(t1, t1 + dt), tMax = Math.max(t1, t1 + dt);
    for (const base of [tx0, ty0]) {
      for (let k = -4; k <= 4; k++) {
        const th = base + k * Math.PI;
        if (th >= tMin - 1e-9 && th <= tMax + 1e-9) {
          addPt(cx + rx * Math.cos(th) * cosP - ry * Math.sin(th) * sinP, cy + rx * Math.cos(th) * sinP + ry * Math.sin(th) * cosP);
        }
      }
    }
  };
  let cx = 0, cy = 0, sx = 0, sy = 0, lastCtrlX = 0, lastCtrlY = 0;
  let cmd = "";
  let prevCmd = "";
  let hasSubpath = false;
  let subpathStarted = false;
  const ensureStart = () => {
    if (hasSubpath && !subpathStarted) {
      addPt(sx, sy);
      subpathStarted = true;
    }
  };
  while (true) {
    skipSep();
    if (pos >= len) break;
    const ch = d[pos]!;
    if (/[a-zA-Z]/.test(ch)) {
      cmd = ch;
      pos++;
    } else if (!cmd) {
      return null;
    }
    const rel = cmd === cmd.toLowerCase();
    const u = cmd.toUpperCase();
    if (u === "Z") {
      ensureStart();
      if (hasSubpath) addPt(sx, sy);
      cx = sx; cy = sy;
      prevCmd = cmd;
      cmd = "";
      continue;
    }
    if (u === "M") {
      const x = readNum(), y = readNum();
      if (x === null || y === null) return null;
      cx = rel ? cx + x : x;
      cy = rel ? cy + y : y;
      sx = cx; sy = cy;
      addMovePt(cx, cy);
      hasSubpath = true;
      subpathStarted = false;
      prevCmd = cmd;
      cmd = rel ? "l" : "L";
    } else if (u === "L") {
      const x = readNum(), y = readNum();
      if (x === null || y === null) return null;
      ensureStart();
      cx = rel ? cx + x : x;
      cy = rel ? cy + y : y;
      addPt(cx, cy);
      prevCmd = cmd;
    } else if (u === "H") {
      const x = readNum();
      if (x === null) return null;
      ensureStart();
      cx = rel ? cx + x : x;
      addPt(cx, cy);
      prevCmd = cmd;
    } else if (u === "V") {
      const y = readNum();
      if (y === null) return null;
      ensureStart();
      cy = rel ? cy + y : y;
      addPt(cx, cy);
      prevCmd = cmd;
    } else if (u === "Q") {
      const x1 = readNum(), y1 = readNum(), x = readNum(), y = readNum();
      if (x1 === null || y1 === null || x === null || y === null) return null;
      ensureStart();
      const ax1 = rel ? cx + x1 : x1, ay1 = rel ? cy + y1 : y1;
      const ax = rel ? cx + x : x, ay = rel ? cy + y : y;
      addQuad(cx, cy, ax1, ay1, ax, ay);
      lastCtrlX = ax1; lastCtrlY = ay1;
      cx = ax; cy = ay;
      prevCmd = cmd;
    } else if (u === "T") {
      const x = readNum(), y = readNum();
      if (x === null || y === null) return null;
      ensureStart();
      const pu = prevCmd.toUpperCase();
      const ax1 = pu === "Q" || pu === "T" ? 2 * cx - lastCtrlX : cx;
      const ay1 = pu === "Q" || pu === "T" ? 2 * cy - lastCtrlY : cy;
      const ax = rel ? cx + x : x, ay = rel ? cy + y : y;
      addQuad(cx, cy, ax1, ay1, ax, ay);
      lastCtrlX = ax1; lastCtrlY = ay1;
      cx = ax; cy = ay;
      prevCmd = cmd;
    } else if (u === "C") {
      const x1 = readNum(), y1 = readNum(), x2 = readNum(), y2 = readNum(), x = readNum(), y = readNum();
      if (x1 === null || y1 === null || x2 === null || y2 === null || x === null || y === null) return null;
      ensureStart();
      const ax1 = rel ? cx + x1 : x1, ay1 = rel ? cy + y1 : y1;
      const ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
      const ax = rel ? cx + x : x, ay = rel ? cy + y : y;
      addCubic(cx, cy, ax1, ay1, ax2, ay2, ax, ay);
      lastCtrlX = ax2; lastCtrlY = ay2;
      cx = ax; cy = ay;
      prevCmd = cmd;
    } else if (u === "S") {
      const x2 = readNum(), y2 = readNum(), x = readNum(), y = readNum();
      if (x2 === null || y2 === null || x === null || y === null) return null;
      ensureStart();
      const pu = prevCmd.toUpperCase();
      const ax1 = pu === "C" || pu === "S" ? 2 * cx - lastCtrlX : cx;
      const ay1 = pu === "C" || pu === "S" ? 2 * cy - lastCtrlY : cy;
      const ax2 = rel ? cx + x2 : x2, ay2 = rel ? cy + y2 : y2;
      const ax = rel ? cx + x : x, ay = rel ? cy + y : y;
      addCubic(cx, cy, ax1, ay1, ax2, ay2, ax, ay);
      lastCtrlX = ax2; lastCtrlY = ay2;
      cx = ax; cy = ay;
      prevCmd = cmd;
    } else if (u === "A") {
      const rx = readNum(), ry = readNum(), rot = readNum(), la = readFlag(), sw = readFlag(), x = readNum(), y = readNum();
      if (rx === null || ry === null || rot === null || la === null || sw === null || x === null || y === null) return null;
      ensureStart();
      const ax = rel ? cx + x : x, ay = rel ? cy + y : y;
      addArc(cx, cy, rx, ry, rot, la, sw, ax, ay);
      cx = ax; cy = ay;
      prevCmd = cmd;
    } else {
      return null;
    }
  }
  if (hasPt) return { x: minX, y: minY, w: maxX - minX, h: maxY - minY };
  return hasMovePt ? { x: moveMinX, y: moveMinY, w: moveMaxX - moveMinX, h: moveMaxY - moveMinY } : null;
}

function svgTransformBBox(b: SvgRefBox, m: [number, number, number, number, number, number]): SvgRefBox {
  const [a, b2, c, d2, e, f] = m;
  const xs = [b.x, b.x + b.w];
  const ys = [b.y, b.y + b.h];
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  for (const x of xs) {
    for (const y of ys) {
      const nx = a * x + c * y + e;
      const ny = b2 * x + d2 * y + f;
      if (nx < minX) minX = nx;
      if (nx > maxX) maxX = nx;
      if (ny < minY) minY = ny;
      if (ny > maxY) maxY = ny;
    }
  }
  return { x: minX, y: minY, w: maxX - minX, h: maxY - minY };
}

function svgNearestViewBox(s: Element, rootSvg: Element, ctx: Required<SvgCtx>): SvgRefBox | null {
  for (let a: Element | null = s.parent as Element | null; a; a = a.parent as Element | null) {
    const at = a.name.toLowerCase();
    if (at === "svg" || at === "symbol") {
      const vb = a.attribs.viewBox ?? a.attribs.viewbox;
      if (vb) {
        const parts = vb.trim().split(/[\s,]+/).map(Number.parseFloat);
        if (parts.length === 4 && parts.every(Number.isFinite) && parts[2]! > 0 && parts[3]! > 0) {
          return { x: 0, y: 0, w: parts[2]!, h: parts[3]! };
        }
        return null;
      }
      if (at === "svg") {
        const acs = ctx.cs(a);
        // CSS `width`/`height` takes precedence over SVG `width`/`height` presentation attributes.
        let w = svgParsePxLen(acs.resolved("width"), undefined, acs);
        let h = svgParsePxLen(acs.resolved("height"), undefined, acs);
        if (w === null) w = svgParsePlainDim(a.attribs.width);
        if (h === null) h = svgParsePlainDim(a.attribs.height);
        if (w !== null && h !== null && w > 0 && h > 0) return { x: 0, y: 0, w, h };
      }
      return null;
    }
    if (a === rootSvg) break;
  }
  return null;
}

function svgGeomLen(el: Element, prop: string, cs: Style, basis: number | undefined, fallbackZero: boolean): number | null {
  if (cs.winners.get(prop)?.authored) {
    const raw = cs.resolved(prop).trim();
    if (raw && raw.toLowerCase() !== "auto") {
      const n = svgParseSvgLen(raw, basis, cs);
      if (n !== null) return n;
    }
  }
  const attrVal = el.attribs[prop];
  if (attrVal !== undefined) return svgParseSvgLen(attrVal, basis, cs);
  const raw = cs.resolved(prop).trim();
  if (raw && raw.toLowerCase() !== "auto") {
    const n = svgParseSvgLen(raw, basis, cs);
    if (n !== null) return n;
  }
  return fallbackZero ? 0 : null;
}

function svgIsElementSuppressed(el: Element, ctx: Required<SvgCtx>): boolean {
  const cs = ctx.cs(el);
  if (cs.resolved("display").trim().toLowerCase() === "none") return true;
  if ((el.attribs.display ?? "").trim().toLowerCase() === "none" && !cs.winners.get("display")?.authored) return true;
  return false;
}

type SvgFillBoxRes = { kind: "box"; box: SvgRefBox } | { kind: "empty" } | { kind: "unknown" };

function svgComputeElementMatrix2d(
  el: Element,
  rootSvg: Element,
  ctx: Required<SvgCtx>,
  seen: Set<string>,
  isUseShadowSvg = false,
): [number, number, number, number, number, number] | null | "unresolvable" {
  const tag = el.name.toLowerCase();
  if (SVG_NO_TRANSFORM.has(tag) && !(isUseShadowSvg && tag === "svg")) return null;
  const cs = ctx.cs(el);
  const hasAuthorCssTf = Boolean(cs.winners.get("transform")?.authored);
  const hasAuthorIndivTf = (["translate", "rotate", "scale"] as const).some((p) => Boolean(cs.winners.get(p)?.authored));
  const attrTf = el.attribs.transform;
  const hasEffectiveTf = hasAuthorCssTf || hasAuthorIndivTf || Boolean(attrTf?.trim());
  if (!hasEffectiveTf) return null;
  const cssTf = cs.resolved("transform").trim();
  const tbox = cs.resolved("transform-box").trim().toLowerCase() || "view-box";
  const hasAuthoredOrigin = Boolean(cs.winners.get("transform-origin")?.authored);
  const hasAttrOrigin = el.attribs["transform-origin"] !== undefined;
  const rawOrigin = isUseShadowSvg && tag === "svg" && !hasAuthoredOrigin && !hasAttrOrigin
    ? "50% 50%"
    : cs.resolved("transform-origin").trim();
  const originFromAttr = !hasAuthoredOrigin && hasAttrOrigin;
  const refBox = svgElementRefBox(el, rootSvg, cs, ctx, seen);
  const analyzed = svgAnalyzeCssTransform(
    hasAuthorCssTf ? cssTf : "none",
    refBox,
    {
      translate: cs.resolved("translate").trim(),
      rotate: cs.resolved("rotate").trim(),
      scale: cs.resolved("scale").trim(),
    },
    !hasAuthorCssTf ? attrTf : undefined,
    cs,
    hasAuthorCssTf,
  );
  if (!analyzed.matrix2d) return "unresolvable";
  let [a, b2, c, d2, e, f] = analyzed.matrix2d;
  const linearIsIdentity =
    Math.abs(a - 1) <= 1e-6 &&
    Math.abs(b2) <= 1e-6 &&
    Math.abs(c) <= 1e-6 &&
    Math.abs(d2 - 1) <= 1e-6;
  if (!linearIsIdentity) {
    const resolvedOrigin = svgResolveTransformOrigin(rawOrigin || "0px 0px", refBox, tbox, cs, originFromAttr);
    if (!resolvedOrigin) return "unresolvable";
    const { ox, oy } = resolvedOrigin;
    e = e + ox - (a * ox + c * oy);
    f = f + oy - (b2 * ox + d2 * oy);
  }
  return [a, b2, c, d2, e, f];
}

function svgChildrenFillBox(
  container: Element,
  rootSvg: Element,
  ctx: Required<SvgCtx>,
  seen: Set<string>,
): SvgFillBoxRes {
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  let found = false;
  for (const k of container.children) {
    if (!isEl(k)) continue;
    const kt = k.name.toLowerCase();
    if (SVG_UNDRAWN.has(kt) || kt === "style" || kt === "title" || kt === "desc") continue;
    if (svgIsElementSuppressed(k, ctx)) continue;
    const km = svgComputeElementMatrix2d(k, rootSvg, ctx, seen);
    if (km === "unresolvable") return { kind: "unknown" };
    const r = svgElementFillBox(k, rootSvg, ctx, seen);
    if (r.kind === "empty") continue;
    if (r.kind === "unknown") return r;
    let b = r.box;
    if (kt === "use") {
      // SVG 2 §5.6: `<use x y>` adds an inner `translate(x, y)` inside `<use>`'s own transform.
      const vb = svgNearestViewBox(k, rootSvg, ctx);
      const kcs = ctx.cs(k);
      const ux = svgGeomLen(k, "x", kcs, vb?.w, true);
      const uy = svgGeomLen(k, "y", kcs, vb?.h, true);
      if (ux === null || uy === null) return { kind: "unknown" };
      b = { x: b.x + ux, y: b.y + uy, w: b.w, h: b.h };
    }
    const tb = km ? svgTransformBBox(b, km) : b;
    found = true;
    if (tb.x < minX) minX = tb.x;
    if (tb.y < minY) minY = tb.y;
    if (tb.x + tb.w > maxX) maxX = tb.x + tb.w;
    if (tb.y + tb.h > maxY) maxY = tb.y + tb.h;
  }
  return found ? { kind: "box", box: { x: minX, y: minY, w: maxX - minX, h: maxY - minY } } : { kind: "empty" };
}

function svgElementFillBox(
  el: Element,
  rootSvg: Element,
  ctx: Required<SvgCtx>,
  seen = new Set<string>(),
): SvgFillBoxRes {
  const tag = el.name.toLowerCase();
  const a = el.attribs;
  const cs = ctx.cs(el);
  if (tag === "rect") {
    const vb = svgNearestViewBox(el, rootSvg, ctx);
    const x = svgGeomLen(el, "x", cs, vb?.w, true);
    const y = svgGeomLen(el, "y", cs, vb?.h, true);
    const w = svgGeomLen(el, "width", cs, vb?.w, false);
    const h = svgGeomLen(el, "height", cs, vb?.h, false);
    if (x === null || y === null || w === null || h === null || w < 0 || h < 0) return { kind: "unknown" };
    if (w <= 0 || h <= 0) return { kind: "empty" };
    return { kind: "box", box: { x, y, w, h } };
  }
  if (tag === "circle") {
    const vb = svgNearestViewBox(el, rootSvg, ctx);
    const diag = vb ? Math.hypot(vb.w, vb.h) / Math.SQRT2 : undefined;
    const cx = svgGeomLen(el, "cx", cs, vb?.w, true);
    const cy = svgGeomLen(el, "cy", cs, vb?.h, true);
    const r = svgGeomLen(el, "r", cs, diag, false);
    if (cx === null || cy === null || r === null || r < 0) return { kind: "unknown" };
    if (r <= 0) return { kind: "empty" };
    return { kind: "box", box: { x: cx - r, y: cy - r, w: 2 * r, h: 2 * r } };
  }
  if (tag === "ellipse") {
    const vb = svgNearestViewBox(el, rootSvg, ctx);
    const cx = svgGeomLen(el, "cx", cs, vb?.w, true);
    const cy = svgGeomLen(el, "cy", cs, vb?.h, true);
    const rx = svgGeomLen(el, "rx", cs, vb?.w, false);
    const ry = svgGeomLen(el, "ry", cs, vb?.h, false);
    if (cx === null || cy === null || rx === null || ry === null || rx < 0 || ry < 0) return { kind: "unknown" };
    if (rx <= 0 || ry <= 0) return { kind: "empty" };
    return { kind: "box", box: { x: cx - rx, y: cy - ry, w: 2 * rx, h: 2 * ry } };
  }
  if (tag === "line") {
    const vb = svgNearestViewBox(el, rootSvg, ctx);
    const x1 = a.x1 !== undefined ? svgParseSvgLen(a.x1, vb?.w, cs) : 0;
    const y1 = a.y1 !== undefined ? svgParseSvgLen(a.y1, vb?.h, cs) : 0;
    const x2 = a.x2 !== undefined ? svgParseSvgLen(a.x2, vb?.w, cs) : 0;
    const y2 = a.y2 !== undefined ? svgParseSvgLen(a.y2, vb?.h, cs) : 0;
    if (x1 === null || y1 === null || x2 === null || y2 === null) return { kind: "unknown" };
    return { kind: "box", box: { x: Math.min(x1, x2), y: Math.min(y1, y2), w: Math.abs(x2 - x1), h: Math.abs(y2 - y1) } };
  }
  if (tag === "polygon" || tag === "polyline") {
    const rawPts = (a.points ?? "").trim();
    if (!rawPts) return { kind: "empty" };
    const nums = rawPts.match(/[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?/gi);
    if (!nums || nums.length < 2) return { kind: "empty" };
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (let k = 0; k + 1 < nums.length; k += 2) {
      const px = Number.parseFloat(nums[k]!), py = Number.parseFloat(nums[k + 1]!);
      if (!Number.isFinite(px) || !Number.isFinite(py)) return { kind: "unknown" };
      if (px < minX) minX = px;
      if (px > maxX) maxX = px;
      if (py < minY) minY = py;
      if (py > maxY) maxY = py;
    }
    return { kind: "box", box: { x: minX, y: minY, w: maxX - minX, h: maxY - minY } };
  }
  if (tag === "path") {
    const rawD = (a.d ?? "").trim();
    if (!rawD) return { kind: "empty" };
    const b = svgPathBBox(rawD);
    return b ? { kind: "box", box: b } : { kind: "empty" };
  }
  if (tag === "use") {
    const href = (a.href ?? a["xlink:href"] ?? "").trim();
    if (!href.startsWith("#") || href.length <= 1) return { kind: "empty" };
    const refId = href.slice(1);
    if (seen.has(refId)) return { kind: "empty" };
    const target = svgFindById(rootSvg, refId);
    if (!target) return { kind: "empty" };
    if (svgIsElementSuppressed(target, ctx)) return { kind: "empty" };
    const tt = target.name.toLowerCase();
    const vb = svgNearestViewBox(el, rootSvg, ctx);
    seen.add(refId);
    let res: SvgFillBoxRes;
    if (tt === "symbol" || tt === "svg") {
      const inner = svgChildrenFillBox(target, rootSvg, ctx, seen);
      if (inner.kind !== "box") {
        res = inner;
      } else {
        let tb = inner.box;
        const tcs = ctx.cs(target);
        const tvbRaw = target.attribs.viewBox ?? target.attribs.viewbox;
        let ok = true;
        if (tvbRaw) {
          const parts = tvbRaw.trim().split(/[\s,]+/).map(Number.parseFloat);
          // Match emitter & SVG 2 §5.6 precedence: `<use>` width/height > target width/height > outer SVG viewport.
          const useW = svgGeomLen(el, "width", cs, vb?.w, false);
          const useH = svgGeomLen(el, "height", cs, vb?.h, false);
          const tgtW = svgGeomLen(target, "width", tcs, vb?.w, false);
          const tgtH = svgGeomLen(target, "height", tcs, vb?.h, false);
          const uw = useW ?? tgtW ?? vb?.w ?? null;
          const uh = useH ?? tgtH ?? vb?.h ?? null;
          if ((uw !== null && uw <= 0) || (uh !== null && uh <= 0)) {
            res = { kind: "empty" };
            ok = false;
          } else if (parts.length === 4 && parts.every(Number.isFinite) && parts[2]! > 0 && parts[3]! > 0 && uw !== null && uh !== null) {
            const [vx, vy, vw, vh] = parts as [number, number, number, number];
            const par = (target.attribs.preserveAspectRatio ?? target.attribs.preserveaspectratio ?? "xMidYMid meet").trim();
            if (par.toLowerCase() === "none") {
              const sx = uw / vw, sy = uh / vh;
              tb = svgTransformBBox(tb, [sx, 0, 0, sy, -vx * sx, -vy * sy]);
            } else {
              const slice = /\bslice\b/i.test(par);
              const sc = slice ? Math.max(uw / vw, uh / vh) : Math.min(uw / vw, uh / vh);
              const ax = /xmin/i.test(par) ? 0 : /xmax/i.test(par) ? 1 : 0.5;
              const ay = /ymin/i.test(par) ? 0 : /ymax/i.test(par) ? 1 : 0.5;
              const tx = (uw - vw * sc) * ax - vx * sc;
              const ty = (uh - vh * sc) * ay - vy * sc;
              tb = svgTransformBBox(tb, [sc, 0, 0, sc, tx, ty]);
            }
          } else {
            res = { kind: "unknown" };
            ok = false;
          }
        }
        if (ok) {
          // SVG 2 §5.6 & §8.2: target's own `x`/`y` positions the viewport inside target's own `transform`.
          const tgtX = svgGeomLen(target, "x", tcs, vb?.w, true);
          const tgtY = svgGeomLen(target, "y", tcs, vb?.h, true);
          if (tgtX === null || tgtY === null) {
            res = { kind: "unknown" };
          } else {
            if (tgtX !== 0 || tgtY !== 0) {
              tb = { x: tb.x + tgtX, y: tb.y + tgtY, w: tb.w, h: tb.h };
            }
            const tm = svgComputeElementMatrix2d(target, rootSvg, ctx, seen, tt === "svg");
            if (tm === "unresolvable") {
              res = { kind: "unknown" };
            } else {
              res = { kind: "box", box: tm ? svgTransformBBox(tb, tm) : tb };
            }
          }
        }
      }
    } else {
      const tm = svgComputeElementMatrix2d(target, rootSvg, ctx, seen);
      if (tm === "unresolvable") {
        res = { kind: "unknown" };
      } else {
        const inner = svgElementFillBox(target, rootSvg, ctx, seen);
        if (inner.kind === "box") {
          res = { kind: "box", box: tm ? svgTransformBBox(inner.box, tm) : inner.box };
        } else {
          res = inner;
        }
      }
    }
    seen.delete(refId);
    return res;
  }
  if (tag === "g" || tag === "a") {
    return svgChildrenFillBox(el, rootSvg, ctx, seen);
  }
  return { kind: "unknown" };
}

function svgElementRefBox(
  s: Element,
  rootSvg: Element,
  cs: Style,
  ctx: Required<SvgCtx>,
  seen = new Set<string>(),
): SvgRefBox | null {
  const tbox = cs.resolved("transform-box").trim().toLowerCase();
  if (tbox === "fill-box") {
    const r = svgElementFillBox(s, rootSvg, ctx, seen);
    return r.kind === "box" ? r.box : null;
  }
  if (tbox && tbox !== "view-box") return null;
  // CSS Transforms 1 §7.1: `view-box` uses the nearest ancestor SVG viewport with origin (0, 0).
  return svgNearestViewBox(s, rootSvg, ctx);
}

function svgResolveTransformOrigin(
  raw: string,
  refBox: SvgRefBox | null,
  tbox: string,
  cs?: Style,
  allowUnitless = false,
): { ox: number; oy: number } | null {
  const toks = svgSplitTopLevel(raw.trim(), " ");
  if (toks.length === 0 || toks.length > 3) return null;
  const kwPct = (t: string): { pct: number; axis: "x" | "y" | "any" } | null => {
    switch (t.toLowerCase()) {
      case "left": return { pct: 0, axis: "x" };
      case "right": return { pct: 100, axis: "x" };
      case "top": return { pct: 0, axis: "y" };
      case "bottom": return { pct: 100, axis: "y" };
      case "center": return { pct: 50, axis: "any" };
      default: return null;
    }
  };
  let xTok: string;
  let yTok: string;
  const zTok = toks[2];
  if (toks.length === 1) {
    const k = kwPct(toks[0]!);
    if (k && k.axis === "y") {
      xTok = "50%";
      yTok = toks[0]!;
    } else {
      xTok = toks[0]!;
      yTok = "50%";
    }
  } else {
    const k0 = kwPct(toks[0]!);
    const k1 = kwPct(toks[1]!);
    if ((k0 && k0.axis === "y") || (k1 && k1.axis === "x")) {
      if ((k0 && k0.axis === "x") || (k1 && k1.axis === "y")) return null;
      xTok = toks[1]!;
      yTok = toks[0]!;
    } else {
      xTok = toks[0]!;
      yTok = toks[1]!;
    }
  }
  const parseAxis = (tok: string, basis: number | undefined, axis: "x" | "y"): number | null => {
    const k = kwPct(tok);
    if (k) {
      if (k.axis !== "any" && k.axis !== axis) return null;
      return basis !== undefined ? (k.pct / 100) * basis : null;
    }
    return allowUnitless ? svgParseSvgLen(tok, basis, cs) : svgParsePxLen(tok, basis, cs);
  };
  const needsBoxOffset = tbox === "fill-box";
  if (needsBoxOffset && !refBox) return null;
  const xOff = parseAxis(xTok, refBox?.w, "x");
  const yOff = parseAxis(yTok, refBox?.h, "y");
  const zOff = zTok !== undefined ? (allowUnitless ? svgParseSvgLen(zTok, undefined, cs) : svgParsePxLen(zTok, undefined, cs)) : 0;
  if (xOff === null || yOff === null || zOff === null || Math.abs(zOff) > 1e-6) return null;
  const baseX = refBox ? refBox.x : 0;
  const baseY = refBox ? refBox.y : 0;
  return { ox: baseX + xOff, oy: baseY + yOff };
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

function svgParseAttrTransform(raw: string): SvgAff3x4 | null {
  const s = raw.trim();
  if (!s) return [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0];
  let mat: SvgAff3x4 = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0];
  const fnRe = /\b([a-z][a-z0-9]*)\s*\(([^)]*)\)/gi;
  let lastEnd = 0;
  let m: RegExpExecArray | null;
  while ((m = fnRe.exec(s)) !== null) {
    if (/[^\s,]/.test(s.slice(lastEnd, m.index))) return null;
    lastEnd = fnRe.lastIndex;
    const fn = m[1]!.toLowerCase();
    const nums = m[2]!.trim().match(/[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?/gi)?.map(Number.parseFloat) ?? [];
    if (nums.some((n) => !Number.isFinite(n))) return null;
    if (fn === "translate" && (nums.length === 1 || nums.length === 2)) {
      mat = mulAff(mat, [1, 0, 0, nums[0]!, 0, 1, 0, nums[1] ?? 0, 0, 0, 1, 0]);
    } else if (fn === "scale" && (nums.length === 1 || nums.length === 2)) {
      mat = mulAff(mat, [nums[0]!, 0, 0, 0, 0, nums[1] ?? nums[0]!, 0, 0, 0, 0, 1, 0]);
    } else if (fn === "rotate" && (nums.length === 1 || nums.length === 3)) {
      const r = (nums[0]! * Math.PI) / 180, c = Math.cos(r), sn = Math.sin(r);
      const cx = nums[1] ?? 0, cy = nums[2] ?? 0;
      mat = mulAff(mat, [c, -sn, 0, cx - c * cx + sn * cy, sn, c, 0, cy - sn * cx - c * cy, 0, 0, 1, 0]);
    } else if (fn === "skewx" && nums.length === 1) {
      const r = (nums[0]! * Math.PI) / 180;
      if (Math.abs(Math.cos(r)) <= 1e-6) return null;
      mat = mulAff(mat, [1, Math.tan(r), 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]);
    } else if (fn === "skewy" && nums.length === 1) {
      const r = (nums[0]! * Math.PI) / 180;
      if (Math.abs(Math.cos(r)) <= 1e-6) return null;
      mat = mulAff(mat, [1, 0, 0, 0, Math.tan(r), 1, 0, 0, 0, 0, 1, 0]);
    } else if (fn === "matrix" && nums.length === 6) {
      mat = mulAff(mat, [nums[0]!, nums[2]!, 0, nums[4]!, nums[1]!, nums[3]!, 0, nums[5]!, 0, 0, 1, 0]);
    } else {
      return null;
    }
  }
  if (/[^\s,]/.test(s.slice(lastEnd))) return null;
  return mat;
}

function svgAnalyzeCssTransform(
  tf: string,
  refBox: SvgRefBox | null = null,
  indiv?: { translate?: string; rotate?: string; scale?: string },
  attrTf?: string,
  cs?: Style,
  explicitNone = false,
): { collapsed: boolean; matrix2d: [number, number, number, number, number, number] | null } {
  const trRaw = indiv?.translate?.trim() ?? "";
  const rotRaw = indiv?.rotate?.trim() ?? "";
  const scRaw = indiv?.scale?.trim() ?? "";
  const tfRaw = tf.trim();
  const hasTr = Boolean(trRaw) && trRaw.toLowerCase() !== "none";
  const hasRot = Boolean(rotRaw) && rotRaw.toLowerCase() !== "none";
  const hasSc = Boolean(scRaw) && scRaw.toLowerCase() !== "none";
  const hasTf = Boolean(tfRaw) && tfRaw.toLowerCase() !== "none";
  const hasAttrTf = !hasTf && !explicitNone && Boolean(attrTf?.trim());
  if (!hasTr && !hasRot && !hasSc && !hasTf && !hasAttrTf) {
    return { collapsed: false, matrix2d: explicitNone ? [1, 0, 0, 1, 0, 0] : null };
  }
  let mat: SvgAff3x4 = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0];
  let linearExact = true;
  let affineExact = true;
  // CSS Transforms Level 2 §3: translate · rotate · scale · transform.
  if (hasTr) {
    const toks = svgSplitTopLevel(trRaw, " ");
    const tx = toks[0] ? svgParsePxLen(toks[0]!, refBox?.w, cs) : 0;
    const ty = toks[1] ? svgParsePxLen(toks[1]!, refBox?.h, cs) : 0;
    const tz = toks[2] ? svgParsePxLen(toks[2]!, undefined, cs) : 0;
    if (toks.length >= 1 && toks.length <= 3 && tx !== null && ty !== null && tz !== null) {
      mat = mulAff(mat, [1, 0, 0, tx, 0, 1, 0, ty, 0, 0, 1, tz]);
    } else {
      affineExact = false;
    }
  }
  let collapsed = false;
  if (hasRot) {
    const toks = svgSplitTopLevel(rotRaw, " ");
    let parsedRot = false;
    if (toks.length === 1) {
      const deg = svgParseAngleDeg(toks[0]!, cs);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), sn = Math.sin(r);
        mat = mulAff(mat, [c, -sn, 0, 0, sn, c, 0, 0, 0, 0, 1, 0]);
        parsedRot = true;
      }
    } else if (toks.length === 2) {
      const a0 = toks[0]!.toLowerCase(), a1 = toks[1]!.toLowerCase();
      const axis = a0 === "x" || a0 === "y" || a0 === "z" ? a0 : a1 === "x" || a1 === "y" || a1 === "z" ? a1 : null;
      const deg = axis ? svgParseAngleDeg(axis === a0 ? toks[1]! : toks[0]!, cs) : null;
      if (axis && deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), sn = Math.sin(r);
        if (axis === "x") {
          if (Math.abs(c) <= 1e-6) collapsed = true;
          mat = mulAff(mat, [1, 0, 0, 0, 0, c, -sn, 0, 0, sn, c, 0]);
        } else if (axis === "y") {
          if (Math.abs(c) <= 1e-6) collapsed = true;
          mat = mulAff(mat, [c, 0, sn, 0, 0, 1, 0, 0, -sn, 0, c, 0]);
        } else {
          mat = mulAff(mat, [c, -sn, 0, 0, sn, c, 0, 0, 0, 0, 1, 0]);
        }
        parsedRot = true;
      }
    } else if (toks.length === 4) {
      const parseAxisAngle = (aTok: string, xTok: string, yTok: string, zTok: string) => {
        const deg = svgParseAngleDeg(aTok, cs);
        const ux = svgParseScalarExpr(xTok, cs);
        const uy = svgParseScalarExpr(yTok, cs);
        const uz = svgParseScalarExpr(zTok, cs);
        if (deg === null || ux === null || uy === null || uz === null) return null;
        return { deg, ux, uy, uz };
      };
      const parsed4 =
        parseAxisAngle(toks[3]!, toks[0]!, toks[1]!, toks[2]!) ??
        parseAxisAngle(toks[0]!, toks[1]!, toks[2]!, toks[3]!);
      if (parsed4) {
        const { deg, ux, uy, uz } = parsed4;
        const len = Math.hypot(ux, uy, uz);
        if (len > 1e-9) {
          const nx = ux / len, ny = uy / len, nz = uz / len;
          const r = (deg * Math.PI) / 180, c = Math.cos(r), sn = Math.sin(r), t = 1 - c;
          if (Math.abs(nz) <= 1e-6 && Math.abs(c) <= 1e-6) collapsed = true;
          mat = mulAff(mat, [
            t * nx * nx + c, t * nx * ny - sn * nz, t * nx * nz + sn * ny, 0,
            t * nx * ny + sn * nz, t * ny * ny + c, t * ny * nz - sn * nx, 0,
            t * nx * nz - sn * ny, t * ny * nz + sn * nx, t * nz * nz + c, 0,
          ]);
        }
        parsedRot = true;
      }
    }
    if (!parsedRot) {
      linearExact = false;
      affineExact = false;
    }
  }
  if (hasSc) {
    const toks = svgSplitTopLevel(scRaw, " ");
    const nums = toks.map((t) => svgParseScalarExpr(t, cs));
    if (nums.some((n) => n !== null && Math.abs(n) <= 1e-6)) collapsed = true;
    if (nums.length >= 1 && nums.length <= 3 && nums.every((n): n is number => n !== null)) {
      const sx = nums[0]!, sy = nums[1] ?? nums[0]!, sz = nums[2] ?? 1;
      mat = mulAff(mat, [sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, sz, 0]);
    } else {
      linearExact = false;
      affineExact = false;
    }
  }
  if (hasAttrTf) {
    const am = svgParseAttrTransform(attrTf!);
    if (am) {
      mat = mulAff(mat, am);
    } else {
      linearExact = false;
      affineExact = false;
    }
  }
  const fnRe = /\b([a-z][a-z0-9]*)\s*\(/gi;
  let m: RegExpExecArray | null;
  while (hasTf && (m = fnRe.exec(tfRaw)) !== null) {
    const fn = m[1]!.toLowerCase();
    const open = m.index + m[0].length - 1;
    let depth = 1;
    let j = open + 1;
    while (j < tfRaw.length && depth > 0) {
      if (tfRaw[j] === "(") depth++;
      else if (tfRaw[j] === ")") depth--;
      j++;
    }
    fnRe.lastIndex = j;
    if (depth !== 0) { linearExact = false; affineExact = false; continue; }
    const inner = tfRaw.slice(open + 1, j - 1).trim();
    const commaArgs = svgSplitTopLevel(inner, ",");
    const args = commaArgs.length > 1 ? commaArgs : svgSplitTopLevel(inner, " ");
    if (fn === "perspective") {
      // Linear 3x3 is identity; perspective is projective rather than affine.
      affineExact = false;
    } else if (fn === "translate" || fn === "translatex" || fn === "translatey" || fn === "translatez" || fn === "translate3d") {
      const tx = fn === "translatey" || fn === "translatez" ? 0 : (args[0] ? svgParsePxLen(args[0]!, refBox?.w, cs) : 0);
      const ty = fn === "translatex" || fn === "translatez" ? 0 : fn === "translatey" ? (args[0] ? svgParsePxLen(args[0]!, refBox?.h, cs) : 0) : (args[1] ? svgParsePxLen(args[1]!, refBox?.h, cs) : 0);
      const tz = fn === "translatez" ? (args[0] ? svgParsePxLen(args[0]!, undefined, cs) : 0) : fn === "translate3d" ? (args[2] ? svgParsePxLen(args[2]!, undefined, cs) : 0) : 0;
      if (tx !== null && ty !== null && tz !== null) {
        mat = mulAff(mat, [1, 0, 0, tx, 0, 1, 0, ty, 0, 0, 1, tz]);
      } else {
        affineExact = false;
      }
    } else if (fn === "scale" || fn === "scalex" || fn === "scaley" || fn === "scalez" || fn === "scale3d") {
      const nums = args.map((t) => svgParseScalarExpr(t, cs));
      if (nums.some((n) => n !== null && Math.abs(n) <= 1e-6)) collapsed = true;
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
      const vals = args.slice(0, 6).map((t) => svgParseScalarExpr(t, cs));
      if (vals.every((v): v is number => v !== null)) {
        if (Math.abs(vals[0]! * vals[3]! - vals[1]! * vals[2]!) <= 1e-6) collapsed = true;
        mat = mulAff(mat, [vals[0]!, vals[2]!, 0, vals[4]!, vals[1]!, vals[3]!, 0, vals[5]!, 0, 0, 1, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "matrix" && args.length >= 4) {
      const vals = args.slice(0, 4).map((t) => svgParseScalarExpr(t, cs));
      if (vals.every((v): v is number => v !== null)) {
        if (Math.abs(vals[0]! * vals[3]! - vals[1]! * vals[2]!) <= 1e-6) collapsed = true;
        mat = mulAff(mat, [vals[0]!, vals[2]!, 0, 0, vals[1]!, vals[3]!, 0, 0, 0, 0, 1, 0]);
        affineExact = false;
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "matrix3d" && args.length >= 16) {
      const vals = args.slice(0, 16).map((t) => svgParseScalarExpr(t, cs));
      if (vals.every((v): v is number => v !== null)) {
        const det3 =
          vals[0]! * (vals[5]! * vals[10]! - vals[9]! * vals[6]!) -
          vals[4]! * (vals[1]! * vals[10]! - vals[9]! * vals[2]!) +
          vals[8]! * (vals[1]! * vals[6]! - vals[5]! * vals[2]!);
        if (Math.abs(det3) <= 1e-6) collapsed = true;
        const isAffine = Math.abs(vals[3]!) <= 1e-6 && Math.abs(vals[7]!) <= 1e-6 && Math.abs(vals[11]!) <= 1e-6 && Math.abs(vals[15]! - 1) <= 1e-6;
        if (!isAffine) affineExact = false;
        mat = mulAff(mat, [vals[0]!, vals[4]!, vals[8]!, vals[12]!, vals[1]!, vals[5]!, vals[9]!, vals[13]!, vals[2]!, vals[6]!, vals[10]!, vals[14]!]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if ((fn === "rotate" || fn === "rotatez") && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!, cs);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        mat = mulAff(mat, [c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0]);
        if (args.length >= 3) affineExact = false;
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotatex" && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!, cs);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        if (Math.abs(c) <= 1e-6) collapsed = true;
        mat = mulAff(mat, [1, 0, 0, 0, 0, c, -s, 0, 0, s, c, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotatey" && args.length >= 1) {
      const deg = svgParseAngleDeg(args[0]!, cs);
      if (deg !== null) {
        const r = (deg * Math.PI) / 180, c = Math.cos(r), s = Math.sin(r);
        if (Math.abs(c) <= 1e-6) collapsed = true;
        mat = mulAff(mat, [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0]);
      } else {
        linearExact = false;
        affineExact = false;
      }
    } else if (fn === "rotate3d" && args.length >= 4) {
      const ux = svgParseScalarExpr(args[0]!, cs), uy = svgParseScalarExpr(args[1]!, cs), uz = svgParseScalarExpr(args[2]!, cs);
      const deg = svgParseAngleDeg(args[3]!, cs);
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
      const ax = fn === "skewy" ? 0 : svgParseAngleDeg(args[0]!, cs);
      const ay = fn === "skewx" ? 0 : fn === "skewy" ? svgParseAngleDeg(args[0]!, cs) : (args[1] ? svgParseAngleDeg(args[1]!, cs) : 0);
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
    if (Math.abs(det2) <= 1e-6) collapsed = true;
  }
  return {
    collapsed,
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
  const scale = cs.resolved("scale").trim();
  const rotProp = cs.resolved("rotate").trim();
  const tf = cs.resolved("transform").trim();
  if (svgAnalyzeCssTransform(tf, null, { rotate: rotProp, scale }, undefined, cs).collapsed) return true;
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
  const stripStyleProp = (el: Element, prop: string) => {
    const st = el.attribs.style;
    if (!st) return;
    const kept = st
      .split(";")
      .map((x) => x.trim())
      .filter((x) => x.length > 0 && x.split(":")[0]!.trim().toLowerCase() !== prop);
    if (kept.length) el.attribs.style = kept.join("; ");
    else delete el.attribs.style;
  };
  // Normalize root `<svg>` opacity math expressions (attribute & inline style), and strip inherited
  // `fill-opacity` / `stroke-opacity` from root `<svg>` when raw math or already propagated onto shapes
  // so flutter_svg never aborts on calc() or double-multiplies inherited half-alpha values.
  const rootCs = ctx.cs(src[0]!);
  {
    const hasRootOpMath =
      Boolean(dst[0]!.attribs.opacity?.includes("(")) ||
      Boolean(dst[0]!.attribs.style && /(?:^|;)\s*opacity\s*:[^;]*\(/i.test(dst[0]!.attribs.style));
    if (hasRootOpMath) {
      const resolvedOp = rootCs.resolved("opacity");
      const ev = resolvedOp ? svgEvalCalc(resolvedOp, "scalar", undefined, rootCs) : null;
      if (ev !== null) {
        setAttr(dst[0]!, "opacity", svgFmtMatNum(Math.max(0, Math.min(1, ev))));
        stripStyleProp(dst[0]!, "opacity");
      }
    }
    for (const inhOp of ["fill-opacity", "stroke-opacity"] as const) {
      const hasAttr = inhOp in dst[0]!.attribs;
      const hasStyle = Boolean(dst[0]!.attribs.style && new RegExp(`(?:^|;)\\s*${inhOp}\\s*:`, "i").test(dst[0]!.attribs.style));
      if (!hasAttr && !hasStyle) continue;
      delete dst[0]!.attribs[inhOp];
      stripStyleProp(dst[0]!, inhOp);
    }
    if (dst[0]!.attribs["stroke-width"]?.trim().endsWith("%")) {
      const vbRaw = src[0]!.attribs.viewBox ?? src[0]!.attribs.viewbox;
      let vbW: number | null = null, vbH: number | null = null;
      if (vbRaw) {
        const parts = vbRaw.trim().split(/[\s,]+/).map(Number.parseFloat);
        if (parts.length === 4 && parts.every(Number.isFinite) && parts[2]! > 0 && parts[3]! > 0) { vbW = parts[2]!; vbH = parts[3]!; }
      }
      if (vbW === null || vbH === null) {
        vbW = svgParsePxLen(rootCs.resolved("width"), undefined, rootCs) ?? svgParsePlainDim(src[0]!.attribs.width);
        vbH = svgParsePxLen(rootCs.resolved("height"), undefined, rootCs) ?? svgParsePlainDim(src[0]!.attribs.height);
      }
      if (vbW !== null && vbH !== null && vbW > 0 && vbH > 0) {
        const resolvedSw = svgParseSvgLen(dst[0]!.attribs["stroke-width"]!, Math.hypot(vbW, vbH) / Math.SQRT2, rootCs);
        if (resolvedSw !== null) setAttr(dst[0]!, "stroke-width", svgFmtMatNum(resolvedSw));
      }
    }
  }
  const GEOM_UNIT_ATTRS = ["x", "y", "width", "height", "cx", "cy", "r", "rx", "ry", "x1", "y1", "x2", "y2"] as const;
  const UNIT_LEN_RE = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?(?:rem|em|pt|pc|in|cm|mm|q)$/i;
  for (let i = 1; i < src.length; i++) {
    const s = src[i]!, d = dst[i]!, b = bs[i]!;
    const tag = s.name.toLowerCase();
    let undrawn = false;
    let inDefs = false;
    for (let a: Element | null = s; a && a !== src[0]; a = a.parent as Element | null) {
      const at = a.name.toLowerCase();
      if (SVG_UNDRAWN.has(at)) undrawn = true;
      if (at === "defs") inDefs = true;
    }
    const cs = ctx.cs(s), bcs = bareCs.get(b)!;
    const props = [...(SVG_SHAPES.has(tag) ? SVG_INHERITED : []), ...SVG_OWN.filter((p) => tag === "stop" || !p.startsWith("stop-")), ...Object.keys(SVG_GEOMETRY).filter((p) => SVG_GEOMETRY[p]!.includes(tag))];
    for (const p of props) {
      const v = cs.resolved(p), bv = bcs.resolved(p);
      const isOpMath = (p === "opacity" || p === "fill-opacity" || p === "stroke-opacity" || p === "stop-opacity") && v.includes("(");
      if (!v || (v === bv && !isOpMath)) continue;
      if ((p === "display" || p === "visibility") && (v === "none") === (bv === "none") && (v === "visible") === (bv === "visible")) continue;
      if ((p === "fill" || p === "stroke") && tracks[i]!.has(p) && d.attribs[p] === "currentColor") continue;
      const w = svgValue(p, v, tracks[i]!, cs);
      if (d.attribs[p] !== w) setAttr(d, p, w);
      if ((p === "opacity" || p === "fill-opacity" || p === "stroke-opacity" || p === "stop-opacity") && w !== v) {
        stripStyleProp(d, p);
      }
    }
    // Normalize CSS absolute/font length units (`rem`, `em`, `pt`, `pc`, `in`, `cm`, `mm`, `q`) on
    // non-root SVG geometry attributes and `%` `stroke-width` so downstream flutter_svg & validators see user units.
    for (const ga of GEOM_UNIT_ATTRS) {
      const raw = d.attribs[ga];
      if (!raw || !UNIT_LEN_RE.test(raw.trim())) continue;
      const resolved = svgParseSvgLen(raw, undefined, cs);
      if (resolved !== null) setAttr(d, ga, svgFmtMatNum(resolved));
    }
    if (d.attribs["stroke-width"]?.trim().endsWith("%")) {
      const vb = svgNearestViewBox(s, src[0]!, ctx);
      if (vb) {
        const resolvedSw = svgParseSvgLen(d.attribs["stroke-width"]!, Math.hypot(vb.w, vb.h) / Math.SQRT2, cs);
        if (resolvedSw !== null) setAttr(d, "stroke-width", svgFmtMatNum(resolvedSw));
      }
    }
    // Also normalize raw math expressions on container presentation attrs/inline styles (`fill-opacity`, `stroke-opacity`, `opacity`).
    for (const opProp of ["opacity", "fill-opacity", "stroke-opacity", "stop-opacity"] as const) {
      const hasAttrMath = Boolean(d.attribs[opProp]?.includes("("));
      const hasStyleMath = Boolean(d.attribs.style && new RegExp(`(?:^|;)\\s*${opProp}\\s*:[^;]*\\(`, "i").test(d.attribs.style));
      if (!hasAttrMath && !hasStyleMath) continue;
      const resolvedOp = cs.resolved(opProp);
      if (!resolvedOp) continue;
      const ev = svgEvalCalc(resolvedOp, "scalar", undefined, cs);
      if (ev === null) continue;
      setAttr(d, opProp, svgFmtMatNum(Math.max(0, Math.min(1, ev))));
      stripStyleProp(d, opProp);
    }
    if (!SVG_UNDRAWN.has(tag) && svgCollapsedByCss(cs)) {
      setAttr(d, "display", "none");
      continue;
    }
    const isDefsSvg = tag === "svg" && inDefs;
    if (!SVG_NO_TRANSFORM.has(tag) || isDefsSvg) {
      const cssTf = cs.resolved("transform").trim();
      const hasAuthorCssTf = Boolean(cs.winners.get("transform")?.authored);
      const hasAuthorIndivTf = (["translate", "rotate", "scale"] as const).some((p) => Boolean(cs.winners.get(p)?.authored));
      const tbox = cs.resolved("transform-box").trim().toLowerCase() || "view-box";
      const hasAuthoredOrigin = Boolean(cs.winners.get("transform-origin")?.authored);
      const hasAttrOrigin = s.attribs["transform-origin"] !== undefined;
      const rawOrigin = isDefsSvg && !hasAuthoredOrigin && !hasAttrOrigin
        ? "50% 50%"
        : cs.resolved("transform-origin").trim();
      const originFromAttr = !hasAuthoredOrigin && hasAttrOrigin;
      const isDefaultOrigin = !rawOrigin || rawOrigin === "0px 0px" || rawOrigin === "0px 0px 0px" || rawOrigin === "0 0";
      const hasAttrTfWithOrigin = Boolean(d.attribs.transform) && (!isDefaultOrigin || tbox !== "view-box" || isDefsSvg);
      if (hasAuthorCssTf || hasAuthorIndivTf || hasAttrTfWithOrigin) {
        const refBox = svgElementRefBox(s, src[0]!, cs, ctx);
        const analyzed = svgAnalyzeCssTransform(
          hasAuthorCssTf ? cssTf : "none",
          refBox,
          {
            translate: cs.resolved("translate").trim(),
            rotate: cs.resolved("rotate").trim(),
            scale: cs.resolved("scale").trim(),
          },
          !hasAuthorCssTf ? d.attribs.transform : undefined,
          cs,
          hasAuthorCssTf,
        );
        if (!analyzed.collapsed && analyzed.matrix2d) {
          let [a, b2, c, d2, e, f] = analyzed.matrix2d;
          // Identity and pure translation do not depend on transform-origin, so explicit resets
          // (`transform: none`) and pure shifts still canonicalize even when origin/box is unresolved.
          const linearIsIdentity =
            Math.abs(a - 1) <= 1e-6 &&
            Math.abs(b2) <= 1e-6 &&
            Math.abs(c) <= 1e-6 &&
            Math.abs(d2 - 1) <= 1e-6;
          const resolvedOrigin = linearIsIdentity
            ? { ox: 0, oy: 0 }
            : svgResolveTransformOrigin(rawOrigin || "0px 0px", refBox, tbox, cs, originFromAttr);
          if (resolvedOrigin) {
            const { ox, oy } = resolvedOrigin;
            e = e + ox - (a * ox + c * oy);
            f = f + oy - (b2 * ox + d2 * oy);
            const isIdentity =
              linearIsIdentity &&
              Math.abs(e) <= 1e-6 &&
              Math.abs(f) <= 1e-6;
            if (isIdentity) {
              delete d.attribs.transform;
            } else {
              setAttr(d, "transform", `matrix(${svgFmtMatNum(a)} ${svgFmtMatNum(b2)} ${svgFmtMatNum(c)} ${svgFmtMatNum(d2)} ${svgFmtMatNum(e)} ${svgFmtMatNum(f)})`);
            }
            delete d.attribs["transform-origin"];
            delete d.attribs["transform-box"];
            const st = d.attribs.style;
            if (st && /\b(?:transform(?:-origin|-box)?|translate|rotate|scale)\s*:/i.test(st)) {
              const kept = st
                .split(";")
                .map((p) => p.trim())
                .filter((p) => {
                  if (!p) return false;
                  const prop = p.split(":")[0]!.trim().toLowerCase();
                  return (
                    prop !== "transform" &&
                    prop !== "transform-origin" &&
                    prop !== "transform-box" &&
                    prop !== "translate" &&
                    prop !== "rotate" &&
                    prop !== "scale"
                  );
                });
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
