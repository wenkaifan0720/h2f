// Addresses as the resolver serves a page: the page at http://h2f.local/<path under its site root>, its site's own files
// by path, Google Fonts sheets from the resolver's font cache (<fontsDir>/gf/, never fetched here), nothing else.
import { createHash } from "node:crypto";
import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { extname, join, relative, resolve, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Messages } from "./messages.ts";
import { Pictures } from "./images.ts";

export const ORIGIN = "http://h2f.local";
const GF_PREFIX = ORIGIN + "/__h2f/gf/";
const sha = (s: string, n = 8) => createHash("sha1").update(s).digest("hex").slice(0, n);
const BOM = String.fromCharCode(0xfeff);
const SYSTEM_FONT_ROOTS = ["/System/Library/Fonts", "/Library/Fonts", "/usr/share/fonts", "/usr/local/share/fonts"];
const FONT_EXTS = new Set([".ttf", ".otf", ".ttc", ".woff", ".woff2"]);

function realDir(p: string | null): string | null {
  if (!p) return null;
  try { return realpathSync(p); } catch { return resolve(p); }
}

function insideRoot(realFile: string, realRoot: string): boolean {
  return realFile === realRoot || realFile.startsWith(realRoot + sep);
}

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
  baseUrl: string;
  hasBaseHref = false;
  readonly pics: Pictures;
  private readonly allowedRoots: string[];
  private readonly gfRoot: string | null;
  private readonly sheetCache = new Map<string, Loaded>();
  private readonly svgFileCache = new Map<string, { text: string; url: string } | null>();
  /** standIns: the folder of the stand-in faces (fontmap.json's files); null reads the page as it is, the stand-in rule off */
  constructor(readonly root: string, readonly htmlPath: string, readonly fontsDir: string | null, picsDir: string | null, readonly standIns: string | null = null, extraRoots: string[] = []) {
    const rel = relative(root, htmlPath);
    if (rel.startsWith("..")) throw new Error(htmlPath + " is not under the site root " + root);
    const realRoot = realDir(root);
    if (realRoot && existsSync(htmlPath)) {
      let realHtml: string;
      try { realHtml = realpathSync(htmlPath); } catch {
        throw new Error(htmlPath + " cannot be resolved under the site root " + root);
      }
      if (!statSync(realHtml).isFile() || !insideRoot(realHtml, realRoot)) {
        throw new Error(htmlPath + " is not under the site root " + root);
      }
    }
    this.pageUrl = new URL("/" + rel.split(sep).map(encodeURIComponent).join("/"), ORIGIN).href;
    this.baseUrl = this.pageUrl;
    // picture:<id> references: the site's pics folder (where reader-compare stages them), then --pics
    this.pics = new Pictures(picsDir, [join(root, "pics"), ...(picsDir ? [picsDir] : [])]);
    this.allowedRoots = [realDir(root), realDir(fontsDir), realDir(picsDir), realDir(standIns), ...extraRoots.map(realDir)].filter(
      (d): d is string => !!d,
    );
    this.gfRoot = fontsDir ? realDir(join(fontsDir, "gf")) : null;
  }
  setBaseHref(href: string | null) {
    if (href == null || !href.trim()) {
      this.baseUrl = this.pageUrl;
      this.hasBaseHref = false;
      return;
    }
    const resolved = this.abs(href, this.pageUrl);
    this.baseUrl = resolved ?? this.pageUrl;
    this.hasBaseHref = resolved !== null;
  }
  /** Read a confined external SVG file (for <svg><use href="sprite.svg#id">), cached per site. */
  readSvgFile(rawUrl: string, base: string): { text: string; url: string } | null {
    const abs = this.abs(rawUrl, base);
    if (!abs) return null;
    if (this.svgFileCache.has(abs)) return this.svgFileCache.get(abs)!;
    const f = this.fileOf(abs);
    if (!f) { this.svgFileCache.set(abs, null); return null; }
    try {
      const st = statSync(f);
      if (st.size > 4 * 1024 * 1024) { this.svgFileCache.set(abs, null); return null; }
      let text = readFileSync(f, "utf8");
      if (text.startsWith(BOM)) text = text.slice(1);
      const res = { text, url: abs };
      this.svgFileCache.set(abs, res);
      return res;
    } catch {
      this.svgFileCache.set(abs, null);
      return null;
    }
  }
  /** Canonical URL for an authorized local file: site-origin when under site root, else file:// URL. */
  urlOfFile(filePath: string): string {
    const abs = resolve(filePath);
    const rel = relative(this.root, abs);
    if (rel && !rel.startsWith("..") && !rel.startsWith(sep)) {
      return new URL("/" + rel.split(sep).map(encodeURIComponent).join("/"), ORIGIN).href;
    }
    return pathToFileURL(abs).href;
  }
  private isConfined(file: string, allowSystemFont = false): string | null {
    if (!existsSync(file)) return null;
    let real: string;
    try { real = realpathSync(file); } catch { return null; }
    try { if (!statSync(real).isFile()) return null; } catch { return null; }
    if (this.allowedRoots.some((r) => insideRoot(real, r))) return file;
    if (allowSystemFont && FONT_EXTS.has(extname(real).toLowerCase())) {
      if (SYSTEM_FONT_ROOTS.some((r) => insideRoot(real, r))) return file;
    }
    return null;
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
  /** The local file an address names: a confined file of the site, a cached Google Fonts file, or an authorized font file:. */
  fileOf(url: string): string | null {
    let u: URL;
    try { u = new URL(url); } catch { return null; }
    if (u.protocol === "file:") {
      let f: string;
      try { f = fileURLToPath(u); } catch { return null; }
      return this.isConfined(f, true);
    }
    if (url.startsWith(GF_PREFIX)) {
      if (!this.fontsDir || !this.gfRoot) return null;
      let relName: string;
      try { relName = decodeURIComponent(u.pathname.slice("/__h2f/gf/".length)); } catch { return null; }
      const f = resolve(this.fontsDir, "gf", relName);
      if (!existsSync(f)) return null;
      let real: string;
      try { real = realpathSync(f); } catch { return null; }
      try { if (!statSync(real).isFile()) return null; } catch { return null; }
      return insideRoot(real, this.gfRoot) ? real : null;
    }
    if (u.origin !== ORIGIN) return null;
    let pathname: string;
    try { pathname = decodeURIComponent(u.pathname); } catch { return null; }
    if (pathname.includes("\0")) return null;
    let f = resolve(this.root, "." + (pathname.startsWith("/") ? pathname : "/" + pathname));
    const lexicalRoot = resolve(this.root);
    if (!insideRoot(f, lexicalRoot)) return null;
    if (existsSync(f) && statSync(f).isDirectory()) f = join(f, "index.html");
    return this.isConfined(f, false);
  }
  /** A stylesheet: a file of the site, or a Google Fonts sheet from the cache. */
  sheet(url: string, msgs: Messages, at: string): Loaded | null {
    const cached = this.sheetCache.get(url);
    if (cached) return cached;
    let u: URL;
    try { u = new URL(url); } catch { msgs.add(at, "stylesheet address not read: " + url); return null; }
    if (u.hostname === "fonts.googleapis.com") {
      const real = "https://fonts.googleapis.com" + u.pathname + u.search;
      const cache = this.fontsDir ? join(this.fontsDir, "gf", "css-" + sha(real, 16) + ".css") : null;
      if (!cache || !existsSync(cache)) { msgs.add(at, "Google Fonts sheet not in the font cache" + (this.fontsDir ? "" : " (no --fonts-dir)") + ": " + real); return null; }
      const text = gfCss(readFileSync(cache, "utf8"));
      const loaded: Loaded = { text, url: real, counted: text, google: true };
      this.sheetCache.set(url, loaded);
      return loaded;
    }
    const f = this.fileOf(url);
    if (!f) { msgs.add(at, (u.origin === ORIGIN ? "stylesheet not found: " : "stylesheet on another host not read: ") + url); return null; }
    let text = readFileSync(f, "utf8");
    if (text.startsWith(BOM)) text = text.slice(1);
    const loaded: Loaded = { text, url, counted: text, google: false };
    this.sheetCache.set(url, loaded);
    return loaded;
  }
}
