#!/usr/bin/env bun
/**
 * C1: the WPT site the resolver serves, in the lane folder: the checkout's css/, fonts/ and resources/ copied, and
 * each XHTML test (.xht, .xhtml) also written beside itself as <name>.<ext>.html. The resolver serves every page as
 * text/html, where a <style> in a CDATA section is one bogus block (no rule applies). So, until it serves XHTML as
 * XHTML, these pages go through as HTML: the xml declaration dropped, the CDATA markers dropped (entities inside a
 * style without them decoded), and self-closing tags other than void ones written open and closed.
 *
 *   bun site.ts [--wpt <checkout>] [--site <dir>]
 */
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const args = process.argv.slice(2);
const flag = (k: string, d?: string) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
const W = flag("--wpt", process.env.H2F_WPT ?? "")!;
const SITE = flag("--site", process.env.H2F_WPT_SITE ?? "scratch/I/wpt-site")!;
const VOID = new Set(["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]);

export function xhtmlAsHtml(src: string): string {
  let s = src.replace(/^﻿?\s*<\?xml[^>]*\?>\s*/, "");
  s = s.replace(/(<style\b[^>]*>)([\s\S]*?)(<\/style\s*>)/gi, (_m, open: string, body: string, close: string) => {
    if (/<!\[CDATA\[/.test(body)) return open + body.replace(/<!\[CDATA\[/g, "").replace(/\]\]>/g, "") + close;
    return open + body.replace(/&gt;/g, ">").replace(/&lt;/g, "<").replace(/&quot;/g, '"').replace(/&amp;/g, "&") + close;
  });
  s = s.replace(/(<script\b[^>]*>)([\s\S]*?)(<\/script\s*>)/gi, (_m, open: string, body: string, close: string) => open + body.replace(/<!\[CDATA\[/g, "").replace(/\]\]>/g, "") + close);
  s = s.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, (_m, t: string) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;"));
  s = s.replace(/<([a-zA-Z][\w:-]*)((?:\s+[^\s=>\/]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>"']+))?)*)\s*\/>/g, (m, tag: string, attrs: string) =>
    VOID.has(tag.toLowerCase()) ? m : "<" + tag + attrs + "></" + tag + ">");
  return s;
}

if (import.meta.main) {
  if (!existsSync(join(SITE, "css"))) {
    mkdirSync(SITE, { recursive: true });
    execFileSync("cp", ["-R", join(W, "css"), join(W, "fonts"), join(W, "resources"), SITE]);
  }
  const list = JSON.parse(readFileSync(join(process.env.H2F_CORPORA ?? "scratch/I/corpora", "wpt.json"), "utf8"));
  let n = 0;
  for (const t of list.tests) {
    if (!/\.(xht|xhtml)$/i.test(t.path)) continue;
    writeFileSync(join(SITE, t.path + ".html"), xhtmlAsHtml(readFileSync(join(W, t.path), "utf8")));
    n++;
  }
  console.log("site " + SITE + ": " + n + " XHTML tests written as HTML");
}
