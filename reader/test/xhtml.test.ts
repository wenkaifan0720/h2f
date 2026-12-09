// XHTML (step 8, WPT): an .xht/.xhtml page is parsed as XML, as Chrome parses a page served as application/xhtml+xml.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { parseXhtml } from "../src/parse.ts";

const XHTML10 = '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">';
const read = (src: string, ext = ".xht") => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-xhtml-"));
  try {
    writeFileSync(join(dir, "page" + ext), src);
    return (readPage(join(dir, "page" + ext), { viewport: { width: 800, height: 600 }, states: false }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const find = (n: any, pred: (n: any) => boolean): any => { if (pred(n)) return n; for (const c of n.children ?? []) { const f = find(c, pred); if (f) return f; } return null; };
const doc = (head: string, body: string, doctype = XHTML10) => doctype + '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t</title>' + head + "</head><body>" + body + "</body></html>";

test("a CDATA-wrapped stylesheet applies (as HTML it is one bracket block and every rule is lost)", () => {
  const src = doc('<style type="text/css"><![CDATA[\n #c { width: 240px; display: flex; }\n]]></style>', '<div id="c"><div></div></div>');
  const c = find(read(src).root, (n) => n.tag === "div");
  expect(c.style.width).toBe("240px");
  expect(c.style.display).toBe("flex");
  const asHtml = find(read(src, ".html").root, (n) => n.tag === "div");
  expect(asHtml.style.width).toBeUndefined();
});

test("a comment in a <style> is a node, not style text", () => {
  const p = find(read(doc("<style><!-- p { color: red } --></style>", "<p>x</p>")).root, (n) => n.tag === "p");
  expect(p.text?.color ?? p.style?.color).not.toBe("rgb(255, 0, 0)");
});

test("tags close as written: no implied tbody, <x/> closes", () => {
  const d = parseXhtml(doc("", "<table><tr><td>a</td></tr></table><div/><p>b</p>"));
  const body = (d as any).children.find((n: any) => n.name === "html").children.find((n: any) => n.name === "body");
  const table = body.children.find((n: any) => n.name === "table");
  expect(table.children.map((n: any) => n.name)).toEqual(["tr"]);
  const div = body.children.find((n: any) => n.name === "div");
  expect(div.children.length).toBe(0);
  expect(body.children.filter((n: any) => n.type !== "text").map((n: any) => n.name)).toEqual(["table", "div", "p"]);
});

test("entities: XML's five and character references always; HTML's named ones under an XHTML public id only", () => {
  const t = (d: any) => d.children.find((n: any) => n.name === "html").children.find((n: any) => n.name === "body").children[0].data;
  expect(t(parseXhtml(doc("", "a&nbsp;b&#x41;&lt;")))).toBe("a\u{a0}bA<");
  expect(() => parseXhtml(doc("", "a&nbsp;b", ""))).toThrow(/entity 'nbsp' not defined/);
  expect(() => parseXhtml(doc("", "<p>a</div>"))).toThrow(/XHTML parse error/);
});

test("xml:lang sets an element's language in an XHTML page, and does nothing in an HTML one", () => {
  const body = '<p xml:lang="ja">x</p>';
  const lang = (page: any) => find(page.root, (n) => n.tag === "p")?.style?.["-webkit-locale"];
  expect(lang(read(doc("", body)))).toBe('"ja"');
  expect(lang(read("<!doctype html><title>t</title>" + body, ".html"))).toBeUndefined();
});

test("line ends are LF, attribute tabs and newlines are spaces, a <pre>'s first newline stays", () => {
  const d: any = parseXhtml(doc("", '<pre title="a\tb\nc">\r\nx</pre>'));
  const pre = d.children.find((n: any) => n.name === "html").children.find((n: any) => n.name === "body").children[0];
  expect(pre.attribs.title).toBe("a b c");
  expect(pre.children[0].data).toBe("\nx");
});
