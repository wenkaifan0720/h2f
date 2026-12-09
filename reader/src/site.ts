// Addresses as the resolver serves a page: the page at http://h2f.local/<path under its site root>, its site's own files
// by path, Google Fonts sheets from the resolver's font cache (<fontsDir>/gf/, never fetched here), nothing else.
import { createHash } from "node:crypto";
import { existsSync, readFileSync, statSync } from "node:fs";
import { extname, join, relative, sep } from "node:path";
import { fileURLToPath } from "node:url";
import type { Messages } from "./messages.ts";
import { Pictures } from "./images.ts";

export const ORIGIN = "http://h2f.local";
const GF_PREFIX = ORIGIN + "/__h2f/gf/";
const sha = (s: string, n = 8) => createHash("sha1").update(s).digest("hex").slice(0, n);
const BOM = String.fromCharCode(0xfeff);

/** A Google Fonts sheet as the resolver serves it: each gstatic file named in its cache (h2f/resolver googleFontsCss). */
function gfCss(css: string): string {
  return css.replace(/@font-face\s*{[^}]*}/g, (block) => {
    const fam = /font-family:\s*['"]?([^;'"]+)['"]?;/.exec(block)?.[1] ?? "font";
    const weight = /font-weight:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "400";
    const style = /font-style:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "normal";
    const stretch = /font-stretch:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "normal";
    return block.replace(/url\((https:\/\/fonts\.gstatic\.com\/[^)]+)\)/g, (_a, src: string) => {
      const name = `${fam.replace(/[^A-Za-z0-9]+/g, "")}-${weight.replace(/\s+/g, "_")}${style === "normal" ? "" : "-" + style}${stretch === "normal" ? "" : "-" + stretch}-${sha(src)}${extname(new URL(src).pathname) || ".ttf"}`;
      return `url(${GF_PREFIX}${name})`;
    });
  });
}

export type Loaded = { text: string; url: string; counted: string; google: boolean };

export class Site {
  readonly pageUrl: string;
  readonly pics: Pictures;
  /** standIns: the folder of the stand-in faces (fontmap.json's files); null reads the page as it is, the stand-in rule off */
  constructor(readonly root: string, readonly htmlPath: string, readonly fontsDir: string | null, picsDir: string | null, readonly standIns: string | null = null) {
    const rel = relative(root, htmlPath);
    if (rel.startsWith("..")) throw new Error(htmlPath + " is not under the site root " + root);
    this.pageUrl = new URL("/" + rel.split(sep).map(encodeURIComponent).join("/"), ORIGIN).href;
    // picture:<id> references: the site's pics folder (where reader-compare stages them), then --pics
    this.pics = new Pictures(picsDir, [join(root, "pics"), ...(picsDir ? [picsDir] : [])]);
  }
  abs(u: string, base: string): string | null {
    try { return new URL(u.trim(), base).href; } catch { return null; }
  }
  picture(raw: string, base: string) {
    const url = raw.trim();
    if (/^data:/i.test(url)) return this.pics.data(url);
    const abs = this.abs(url, base);
    const file = abs && this.fileOf(abs);
    return file ? this.pics.idOf(file) : null;
  }
  /** The local file an address names: a file of the site, a cached Google Fonts file, a file: address. */
  fileOf(url: string): string | null {
    let u: URL;
    try { u = new URL(url); } catch { return null; }
    const isFile = (f: string) => existsSync(f) && statSync(f).isFile();
    if (u.protocol === "file:") { const f = fileURLToPath(u); return isFile(f) ? f : null; }
    if (url.startsWith(GF_PREFIX)) {
      if (!this.fontsDir) return null;
      const f = join(this.fontsDir, "gf", decodeURIComponent(u.pathname.slice("/__h2f/gf/".length)));
      return isFile(f) ? f : null;
    }
    if (u.origin !== ORIGIN) return null;
    let f = join(this.root, decodeURIComponent(u.pathname));
    if (f !== this.root && !f.startsWith(this.root + sep)) return null;
    if (existsSync(f) && statSync(f).isDirectory()) f = join(f, "index.html");
    return isFile(f) ? f : null;
  }
  /** A stylesheet: a file of the site, or a Google Fonts sheet from the cache. */
  sheet(url: string, msgs: Messages, at: string): Loaded | null {
    let u: URL;
    try { u = new URL(url); } catch { msgs.add(at, "stylesheet address not read: " + url); return null; }
    if (u.hostname === "fonts.googleapis.com") {
      const real = "https://fonts.googleapis.com" + u.pathname + u.search;
      const cache = this.fontsDir ? join(this.fontsDir, "gf", "css-" + sha(real, 16) + ".css") : null;
      if (!cache || !existsSync(cache)) { msgs.add(at, "Google Fonts sheet not in the font cache" + (this.fontsDir ? "" : " (no --fonts-dir)") + ": " + real); return null; }
      const text = gfCss(readFileSync(cache, "utf8"));
      return { text, url: real, counted: text, google: true };
    }
    const f = this.fileOf(url);
    if (!f) { msgs.add(at, (u.origin === ORIGIN ? "stylesheet not found: " : "stylesheet on another host not read: ") + url); return null; }
    let text = readFileSync(f, "utf8");
    if (text.startsWith(BOM)) text = text.slice(1);
    return { text, url, counted: text, google: false };
  }
}
