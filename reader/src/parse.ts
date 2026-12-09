// HTML into a DOM (parse5, the WHATWG parser browsers follow, through the htmlparser2 tree adapter so css-select can
// match on it), every node with its source location.
import { parse } from "parse5";
import { adapter } from "parse5-htmlparser2-tree-adapter";
import { Comment, Document, Element, ProcessingInstruction, Text } from "domhandler";
import type { AnyNode, ChildNode } from "domhandler";
import { decodeHTMLStrict } from "entities";

export type { AnyNode, ChildNode, Document, Element, Text };

export function parseHtml(html: string): Document {
  return parse(html, { treeAdapter: adapter, sourceCodeLocationInfo: true }) as unknown as Document;
}

export const isElement = (n: AnyNode | null | undefined): n is Element => !!n && (n.type === "tag" || n.type === "script" || n.type === "style");
export const isText = (n: AnyNode | null | undefined): n is Text => !!n && n.type === "text";
export const tagOf = (el: Element) => el.name.toLowerCase();
export const attr = (el: Element, name: string): string | null => (el.attribs && name in el.attribs ? el.attribs[name]! : null);
export const elementChildren = (el: Element | Document): Element[] => (el.children as AnyNode[]).filter(isElement);
export function parentElement(el: AnyNode): Element | null {
  const p = el.parent;
  return p && isElement(p) ? p : null;
}
export function textContent(n: AnyNode): string {
  if (isText(n)) return n.data;
  if ("children" in n && Array.isArray((n as any).children)) return ((n as any).children as AnyNode[]).map(textContent).join("");
  return "";
}
/** line:col of a node's start in the HTML (1-based). */
export function locOf(n: AnyNode): { line: number; col: number } | null {
  const l = (n as any).sourceCodeLocation;
  return l ? { line: l.startLine, col: l.startCol } : null;
}
export function documentElement(doc: Document): Element | null {
  return elementChildren(doc).find((e) => tagOf(e) === "html") ?? null;
}
export function getById(root: Document | Element, id: string): Element | null {
  for (const k of elementChildren(root)) {
    if (attr(k, "id") === id) return k;
    const f = getById(k, id);
    if (f) return f;
  }
  return null;
}

// ------------------------------------------------------------------------------------------ XHTML
// (M2, WPT) An .xht/.xhtml page is served as application/xhtml+xml, and Chrome parses it as XML (libxml2,
// XMLDocumentParser): CDATA sections are text, comments are nodes (a <style>'s text leaves them out), every tag is closed
// as written (no implied head, body or tbody; <x/> closes), whitespace text is kept, line ends are LF, and literal
// tabs/newlines in an attribute value are spaces. Entities: the five XML ones and character references; HTML's named
// ones only with a DOCTYPE whose public id is one of the XHTML/MathML ones Chrome lists (else a parse error, which Chrome
// draws as an error page). An XML document is never in quirks mode.
const XHTML_NS = "http://www.w3.org/1999/xhtml";
const XHTML_PUBLIC_IDS = new Set([
  "-//W3C//DTD XHTML 1.0 Transitional//EN", "-//W3C//DTD XHTML 1.1//EN", "-//W3C//DTD XHTML 1.0 Strict//EN",
  "-//W3C//DTD XHTML 1.0 Frameset//EN", "-//W3C//DTD XHTML Basic 1.0//EN", "-//W3C//DTD XHTML 1.1 plus MathML 2.0//EN",
  "-//W3C//DTD XHTML 1.1 plus MathML 2.0 plus SVG 1.1//EN", "-//W3C//DTD MathML 2.0//EN",
  "-//WAPFORUM//DTD XHTML Mobile 1.0//EN", "-//WAPFORUM//DTD XHTML Mobile 1.1//EN", "-//WAPFORUM//DTD XHTML Mobile 1.2//EN",
]);
const XML_ENT: Record<string, string> = { lt: "<", gt: ">", amp: "&", quot: '"', apos: "'" };

export function parseXhtml(src: string): Document {
  const s = (src.charCodeAt(0) === 0xfeff ? src.slice(1) : src).replace(/\r\n?/g, "\n");
  const lineStarts = [0];
  for (let k = 0; k < s.length; k++) if (s.charCodeAt(k) === 10) lineStarts.push(k + 1);
  const loc = (off: number) => {
    let lo = 0, hi = lineStarts.length - 1;
    while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (lineStarts[mid]! <= off) lo = mid; else hi = mid - 1; }
    return { startLine: lo + 1, startCol: off - lineStarts[lo]! + 1, startOffset: off };
  };
  const fail = (why: string, off: number): never => { const l = loc(off); throw new Error(`XHTML parse error at ${l.startLine}:${l.startCol}: ${why}`); };
  let xhtmlEntities = false;
  const decode = (text: string, at: number) =>
    text.replace(/&([^;&\s]*);?/g, (whole, name: string) => {
      if (!whole.endsWith(";")) fail("an & that starts no entity", at);
      if (name in XML_ENT) return XML_ENT[name]!;
      const num = /^#(?:x([0-9a-fA-F]+)|([0-9]+))$/.exec(name);
      if (num) {
        const cp = num[1] !== undefined ? parseInt(num[1], 16) : parseInt(num[2]!, 10);
        if (!(cp === 9 || cp === 10 || cp === 13 || (cp >= 0x20 && cp <= 0xd7ff) || (cp >= 0xe000 && cp <= 0xfffd) || (cp >= 0x10000 && cp <= 0x10ffff))) fail(`character reference &${name}; is not a character`, at);
        return String.fromCodePoint(cp);
      }
      if (xhtmlEntities) { const d = decodeHTMLStrict(whole); if (d !== whole) return d; }
      return fail(`entity '${name}' not defined`, at);
    });
  const doc = new Document([]);
  const link = (parent: Document | Element, node: ChildNode) => {
    const kids = parent.children as ChildNode[];
    const prev = kids[kids.length - 1] ?? null;
    node.parent = parent; node.prev = prev; node.next = null;
    if (prev) prev.next = node;
    kids.push(node);
  };
  type Frame = { el: Element; ns: Map<string, string> };
  const stack: Frame[] = [];
  let rootSeen = false;
  const top = () => stack[stack.length - 1];
  const addText = (data: string, at: number, cdata: boolean) => {
    const f = top();
    if (!f) { if (/\S/.test(data)) fail("text outside the root element", at); return; }
    const kids = f.el.children as ChildNode[];
    const last = kids[kids.length - 1];
    if (!cdata && last && last.type === "text" && !(last as any).cdata) { (last as Text).data += data; return; }
    const t = new Text(data);
    (t as any).sourceCodeLocation = loc(at);
    if (cdata) (t as any).cdata = true;
    link(f.el, t);
  };
  let i = 0;
  while (i < s.length) {
    const lt = s.indexOf("<", i);
    if (lt < 0) { addText(decode(s.slice(i), i), i, false); break; }
    if (lt > i) addText(decode(s.slice(i, lt), i), i, false);
    i = lt;
    if (s.startsWith("<?", i)) {
      const end = s.indexOf("?>", i + 2);
      if (end < 0) fail("an unclosed processing instruction", i);
      const body = s.slice(i + 2, end);
      const target = /^[^\s?]+/.exec(body)?.[0] ?? "";
      if (target.toLowerCase() !== "xml") link(top()?.el ?? doc, new ProcessingInstruction("?" + target, "?" + body));
      i = end + 2;
    } else if (s.startsWith("<!--", i)) {
      const end = s.indexOf("-->", i + 4);
      if (end < 0) fail("an unclosed comment", i);
      link(top()?.el ?? doc, new Comment(s.slice(i + 4, end)));
      i = end + 3;
    } else if (s.startsWith("<![CDATA[", i)) {
      const end = s.indexOf("]]>", i + 9);
      if (end < 0) fail("an unclosed CDATA section", i);
      addText(s.slice(i + 9, end), i, true);
      i = end + 3;
    } else if (/^<!DOCTYPE\s/i.test(s.slice(i, i + 10))) {
      let k = i + 9, depth = 0, quote = "";
      for (; k < s.length; k++) {
        const c = s[k]!;
        if (quote) { if (c === quote) quote = ""; continue; }
        if (c === '"' || c === "'") quote = c;
        else if (c === "[") depth++;
        else if (c === "]") depth--;
        else if (c === ">" && depth <= 0) break;
      }
      const raw = s.slice(i + 2, k);
      const pub = /\bPUBLIC\s+(["'])([^"']*)\1/i.exec(raw)?.[2];
      if (pub && XHTML_PUBLIC_IDS.has(pub)) xhtmlEntities = true;
      link(doc, new ProcessingInstruction("!doctype", raw));
      i = k + 1;
    } else if (s.startsWith("</", i)) {
      const m = /^<\/([^\s>]+)\s*>/.exec(s.slice(i, i + 300));
      if (!m) fail("a malformed end tag", i);
      const f = stack.pop();
      if (!f || (f.el as any).qname !== m![1]) fail(`end tag </${m![1]}> does not close <${f ? (f.el as any).qname : "nothing"}>`, i);
      i += m![0].length;
    } else {
      const nameM = /^<([^\s/>]+)/.exec(s.slice(i, i + 300));
      if (!nameM) fail("a malformed start tag", i);
      const qname = nameM![1]!;
      let k = i + nameM![0].length;
      const rawAttrs: [string, string][] = [];
      let selfClosing = false;
      for (;;) {
        while (k < s.length && /\s/.test(s[k]!)) k++;
        if (s.startsWith("/>", k)) { selfClosing = true; k += 2; break; }
        if (s[k] === ">") { k++; break; }
        const am = /^([^\s=/>]+)\s*=\s*(["'])/.exec(s.slice(k, k + 300));
        if (!am) fail(`a malformed attribute in <${qname}>`, k);
        const q = am![2]!, vStart = k + am![0].length, vEnd = s.indexOf(q, vStart);
        if (vEnd < 0) fail("an unclosed attribute value", k);
        const rawV = s.slice(vStart, vEnd);
        if (rawV.includes("<")) fail("< in an attribute value", k);
        rawAttrs.push([am![1]!, decode(rawV.replace(/[\t\n]/g, " "), k)]);
        k = vEnd + 1;
      }
      if (stack.length === 0 && rootSeen) fail("a second root element", i);
      const parentNs = top()?.ns ?? new Map<string, string>([["xml", "http://www.w3.org/XML/1998/namespace"]]);
      const ns = new Map(parentNs);
      const attribs: Record<string, string> = {};
      for (const [n, v] of rawAttrs) {
        if (n in attribs) fail(`attribute ${n} twice`, i);
        attribs[n] = v;
        if (n === "xmlns") ns.set("", v);
        else if (n.startsWith("xmlns:")) ns.set(n.slice(6), v);
      }
      const colon = qname.indexOf(":");
      const prefix = colon > 0 ? qname.slice(0, colon) : "";
      const local = colon > 0 ? qname.slice(colon + 1) : qname;
      const uri = ns.get(prefix);
      if (prefix && uri === undefined) fail(`namespace prefix ${prefix} is not defined`, i);
      const el = new Element(local, attribs, []);
      (el as any).qname = qname;
      (el as any).namespace = uri ?? null;
      (el as any)["x-attribsNamespace"] = {};
      (el as any)["x-attribsPrefix"] = {};
      (el as any).sourceCodeLocation = loc(i);
      link(top()?.el ?? doc, el);
      rootSeen = true;
      if (!selfClosing) stack.push({ el, ns });
      i = k;
    }
  }
  if (stack.length) fail(`<${(stack[stack.length - 1]!.el as any).qname}> is not closed`, s.length);
  if (!rootSeen) fail("no root element", 0);
  return doc;
}
/** An element's own language: in an XML document xml:lang, then lang (HTML: xml:lang in no namespace does nothing). */
export const ownLang = (el: Element): string | null => ((el as any).qname !== undefined ? el.attribs["xml:lang"] ?? el.attribs.lang : el.attribs.lang) ?? null;
export const isXhtmlPath = (path: string) => /\.(xht|xhtml)$/i.test(path);
export { XHTML_NS };
