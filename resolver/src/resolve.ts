/**
 * One page: load it in headless Chromium, stamp data-h2f-id, read Chrome's cascade per element over CDP
 * (CSS.getMatchedStylesForNode), write page.json (FORMAT v1), then per width the oracle boxes and a screenshot.
 */
import { beat, progress } from "./progress.ts";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, linkSync, mkdirSync, readdirSync, readFileSync, realpathSync, renameSync, rmSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, extname, join, relative, resolve as resolvePath, sep } from "node:path";
import type { Browser, CDPSession, Page } from "playwright-core";
import { probeOpeners, type OpenerProbe } from "./openers.ts";
import { type Face, definedFamilies, loadFaces } from "./fontmap.ts";
import { FONT_PREFIX, GF_PREFIX, ORIGIN, PIC_PREFIX, catalogPage, cssWithStandIns, customPropsWithStandIns, facesScript, plainPage, withPictureUrls } from "./harness.ts";
import { CATALOG, FIXTURES, NATIVE_FONTS, pictureFile } from "./paths.ts";
import { probeText, probeWanted } from "./probe-text.ts";
import { PCTS, apply, detectMotion, fileKey, motionLag, resolveStates, revert, still, timeline, type Motion, type NodeMaps, type Part, type PartNode, type StatesCtx } from "./states.ts";

const INPAGE = readFileSync(join(import.meta.dir, "inpage.js"), "utf8") + "\n" + readFileSync(join(import.meta.dir, "states.js"), "utf8");
export const VIEW_H = 844;
export const DESIGN_W = 390;

type Cand = { name: string; value: string; important: boolean; origin: "ua" | "attr" | "author"; order: number };

/** Emoji: drawn in Apple's colour face on both sides (lead, M2), listed in fonts when a page shows any. */
export const EMOJI_FACE: Face = { family: "Apple Color Emoji", file: "/System/Library/Fonts/Apple Color Emoji.ttc", weight: "1 1000", style: "normal" };

/** For a page that is not a catalog phone: only drip's stand-ins for Apple's faces (system-ui, SF Pro …); its own
 * sheets and Google Fonts links bring the rest. */
export const standInFaces = (faces: Face[]) => faces.filter((f) => f.file.startsWith(NATIVE_FONTS + "/"));

export type Range = { min: number; max: number | null; at: number; base: boolean };
export type ResolveResult = {
  pageId: string; elements: number; fonts: number; notes: string[]; broken: string[]; ms: number;
  ranges?: { bounds: number[]; media: string[]; container: number; features: Record<string, number>; list: Range[]; elementsWithRanges: number };
  check?: { equal: number; resolves: Record<string, number>; mismatch: any[] };
  timing?: Record<string, number>;
  states?: { stats: Record<string, any>; keys: number; motion: number; frames: number; linked?: number; linkedBytes?: number; unsupported: string[]; widthRules: number };
  /** (M4) the network cache: requests fetched, served from net/, failed */
  net?: { fetched: number; cached: number; failed: number };
  /** (M4) --freeze: whether the network went idle, how long the page took to settle, whether it was still changing */
  idle?: { networkIdle: boolean; settledMs: number; stillChanging: boolean; timersPending?: number };
  /** (M4) whitespace runs kept because another range draws them */
  wideWs?: number;
  /** (M4) transitions a width change started, finished before that width was drawn */
  widthTransitions?: Record<number, number>;
  /** (v2.1) --v21: what the merge added and the drift it found */
  upgrade?: ReturnType<typeof mergeV21>["stats"];
  upgradeDrift?: ReturnType<typeof mergeV21>["drift"];
  /** (M5) the width sweep: widths measured, time */
  sweep?: { widths: number; ms: number };
  /** (M5) FORMAT v2.3 */
  sourceBytes?: { html: number; css: number; svg: number };
};

/** (M5, FORMAT v2.3) non-whitespace bytes (UTF-8; space, tab, CR, LF and form feed left out) */
export function nonWs(text: string | Buffer): number {
  const buf = typeof text === "string" ? Buffer.from(text, "utf8") : text;
  let n = 0;
  for (const x of buf) if (x !== 0x20 && x !== 0x09 && x !== 0x0a && x !== 0x0d && x !== 0x0c) n++;
  return n;
}
/** the outermost <svg>…</svg> spans of an HTML text (an svg inside an svg belongs to its outer one) */
export function svgSpans(html: string): string[] {
  const out: string[] = [];
  const re = /<svg\b[^>]*?(\/?)>|<\/svg\s*>/gi;
  let depth = 0, start = -1;
  for (let m = re.exec(html); m; m = re.exec(html)) {
    const close = m[0][1] === "/";
    if (!close && m[1] === "/") { if (depth === 0) out.push(m[0]); continue; }
    if (!close) { if (depth++ === 0) start = m.index; }
    else if (depth > 0 && --depth === 0) out.push(html.slice(start, m.index + m[0].length));
  }
  return out;
}
/** a page tree's ids and tags, for a pass that must find the page as it was resolved before */
export const shapeOf = (root: any): string => {
  const out: string[] = [];
  const walk = (el: any) => {
    out.push(el.id + ":" + el.tag);
    for (const k of el.children ?? []) if (k?.id) walk(k);
  };
  walk(root);
  return out.join(" ");
};
/** page.json with sourceBytes put right after source */
export function withSourceBytes(pj: any, sb: { html: number; css: number; svg: number }): any {
  const out: any = {};
  for (const [k, v] of Object.entries(pj)) {
    if (k === "sourceBytes") continue;
    out[k] = v;
    if (k === "source") out.sourceBytes = sb;
  }
  if (!("sourceBytes" in out)) out.sourceBytes = sb;
  return out;
}

/** (v2.1) page.json written whole or not at all: a temp file beside it, renamed over it (lane E reads between batches) */
export function writeAtomic(path: string, text: string) {
  const tmp = `${path}.tmp-${process.pid}`;
  writeFileSync(tmp, text);
  renameSync(tmp, path);
}

/** (v2.1) the faces macOS has (sysfaces.py, under these folders), by PostScript name: what CDP CSS.getPlatformFontsForNode
 * says a platform face is, to its file. Read once per process (0.9 s). */
const SYSFACES_PY = join(import.meta.dir, "sysfaces.py");
// (and the fonts macOS downloads as assets, PingFang among them; their folder names carry a hash, so they are listed)
const ASSET_FONTS = "/System/Library/AssetsV2";
export const SYSTEM_FONT_DIRS = [
  "/System/Library/Fonts",
  "/Library/Fonts",
  "/System/Library/PrivateFrameworks/FontServices.framework/Resources/Reserved",
  ...(existsSync("/usr/share/fonts") ? ["/usr/share/fonts"] : []),
  ...(existsSync(ASSET_FONTS) ? readdirSync(ASSET_FONTS).filter((d) => d.startsWith("com_apple_MobileAsset_Font")).map((d) => join(ASSET_FONTS, d)) : []),
];
type SysFace = { ps: string; family: string; weight: string; style: string; file: string; index: number };
let sysFaceIndex: Map<string, SysFace> | null = null;
const SYSFACES_CACHE = join(tmpdir(), "h2f-sysfaces-cache-v1.json");
function sysFontDirsStamp(): string {
  return SYSTEM_FONT_DIRS.map((d) => {
    try {
      return `${d}:${Math.floor(statSync(d).mtimeMs)}`;
    } catch {
      return `${d}:-`;
    }
  }).join("|");
}
export function systemFaces(): Map<string, SysFace> {
  if (sysFaceIndex) return sysFaceIndex;
  const stamp = sysFontDirsStamp();
  try {
    if (existsSync(SYSFACES_CACHE)) {
      const cached = JSON.parse(readFileSync(SYSFACES_CACHE, "utf8")) as { stamp?: string; faces?: SysFace[] };
      if (cached.stamp === stamp && Array.isArray(cached.faces)) {
        sysFaceIndex = new Map();
        for (const f of cached.faces) if (f.ps && !sysFaceIndex.has(f.ps)) sysFaceIndex.set(f.ps, f);
        return sysFaceIndex;
      }
    }
  } catch {}
  const tmp = join(tmpdir(), `h2f-sysfaces-${process.pid}.json`);
  const r = spawnSync("python3", ["-I", SYSFACES_PY, tmp, ...SYSTEM_FONT_DIRS]);
  sysFaceIndex = new Map();
  let faces: SysFace[] = [];
  if (r.status === 0 && existsSync(tmp)) {
    faces = JSON.parse(readFileSync(tmp, "utf8")) as SysFace[];
    for (const f of faces) if (f.ps && !sysFaceIndex.has(f.ps)) sysFaceIndex.set(f.ps, f);
    try {
      writeAtomic(SYSFACES_CACHE, JSON.stringify({ stamp, faces }));
    } catch {}
  }
  rmSync(tmp, { force: true });
  return sysFaceIndex;
}

/** Closes a Playwright Chromium instance without stalling on Bun's 10s graceful-exit timeout. */
export async function closeBrowserFast(browser: Browser, timeoutMs = 400): Promise<void> {
  try {
    const cdp = await browser.newBrowserCDPSession();
    await cdp.send("Browser.close").catch(() => {});
  } catch {}
  await Promise.race([
    browser.close().catch(() => {}),
    new Promise<void>((resolve) => setTimeout(resolve, timeoutMs)),
  ]);
}

/** (v2.2) one face of a collection as its own file, <fontsDir>/sys/<PostScriptName>.ttf (made once) */
export function extractFace(fontsDir: string, f: SysFace): string | null {
  const one = join(fontsDir, "sys", `${f.ps.replace(/[^\w.-]/g, "_")}.ttf`);
  if (existsSync(one)) return one;
  mkdirSync(dirname(one), { recursive: true });
  const tmp = `${one}.tmp-${process.pid}`;
  const r = spawnSync("python3", ["-I", SYSFACES_PY, "--extract", f.file, String(f.index), tmp]);
  if (r.status !== 0 || !existsSync(tmp)) {
    rmSync(tmp, { force: true });
    return null;
  }
  renameSync(tmp, one);
  return one;
}

const sortKeys = (o: any) => (o && typeof o === "object" ? Object.fromEntries(Object.entries(o).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) : o);
const NEW_ATTRS = ["class", "colspan", "rowspan", "open"];
const isSystemFile = (f: string) => SYSTEM_FONT_DIRS.some((d) => f.startsWith(d + "/"));
/** (v2.1) What v2.1 adds, from a fresh base build into the page.json already in a folder, whose oracle stays as it is:
 * attrs class/colspan/rowspan/open, vars, the system faces in fonts (and a page face the fresh build loaded that the list
 * lacks). Elements are matched by id and must have the same tag; anything else that differs is counted (drift), not
 * changed. */
export function mergeV21(old: any, fresh: any) {
  const byId = new Map<string, any>();
  const walk = (el: any) => {
    byId.set(el.id, el);
    for (const p of Object.values(el.pseudo ?? {})) walk(p);
    for (const k of el.children ?? []) if (k.id) walk(k);
  };
  walk(fresh.root);
  // pseudoNotInBase: a ::before/::after only a range or state brings (base content none), added after the base build
  const stats = { elements: 0, missing: 0, pseudoNotInBase: 0, tagDiffers: 0, extra: 0, attrs: 0, vars: 0, varsNotInStyle: 0, styleDrift: 0, textDrift: 0, systemFaces: 0, pageFaces: 0 };
  const seen = new Set<string>();
  // what differs, for the log (first 20): the page.json value, then the fresh build's
  const drift: Array<{ id: string; style?: Record<string, [string?, string?]>; text?: Record<string, [string?, string?]> }> = [];
  const diff = (a: any = {}, b: any = {}) => {
    const d: Record<string, [string?, string?]> = {};
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) if (a[k] !== b[k]) d[k] = [a[k], b[k]];
    return Object.keys(d).length ? d : undefined;
  };
  const fix = (el: any): any => {
    stats.elements++;
    seen.add(el.id);
    const nu = byId.get(el.id);
    let out = el;
    if (!nu) {
      if (String(el.id).includes("::")) stats.pseudoNotInBase++;
      else stats.missing++;
    } else if (nu.tag !== el.tag) stats.tagDiffers++;
    else {
      const attrs = { ...el.attrs };
      for (const a of NEW_ATTRS) {
        delete attrs[a];
        if (nu.attrs && a in nu.attrs) { attrs[a] = nu.attrs[a]; stats.attrs++; }
      }
      const vars: Record<string, string> = {};
      for (const [lh, name] of Object.entries(nu.vars ?? {})) {
        if (el.style && lh in el.style) vars[lh] = name as string;
        else stats.varsNotInStyle++;
      }
      stats.vars += Object.keys(vars).length;
      const ds = diff(el.style, nu.style), dt = diff(el.text, nu.text);
      if (ds) stats.styleDrift++;
      if (dt) stats.textDrift++;
      if ((ds || dt) && drift.length < 20) drift.push({ id: el.id, ...(ds ? { style: ds } : {}), ...(dt ? { text: dt } : {}) });
      out = {};
      for (const [k, v] of Object.entries(el)) {
        if (k === "vars") continue;
        out[k] = k === "attrs" ? attrs : v;
        if (k === "style" && Object.keys(vars).length) out.vars = vars;
      }
    }
    if (out.pseudo) out.pseudo = Object.fromEntries(Object.entries(out.pseudo).map(([w, p]) => [w, fix(p)]));
    if (out.children) out.children = out.children.map((k: any) => (k.id ? fix(k) : k));
    return out;
  };
  const root = fix(old.root);
  for (const id of byId.keys()) if (!seen.has(id)) stats.extra++;
  const fonts = [...old.fonts];
  const faceKey = (f: any) => [f.family.toLowerCase(), f.weight, f.style, f.stretch ?? ""].join("|");
  const have = new Set(fonts.map((f: any) => (isSystemFile(f.file) ? f.file + "|" : "") + faceKey(f)));
  for (const f of fresh.fonts) {
    const sys = isSystemFile(f.file);
    const k = (sys ? f.file + "|" : "") + faceKey(f);
    if (have.has(k)) continue;
    have.add(k);
    fonts.push(f);
    if (sys) stats.systemFaces++;
    else stats.pageFaces++;
  }
  return { page: { ...old, fonts, root }, stats, drift };
}

export type ResolveOpts = {
  html: string; out: string; widths: number[];
  /** (M5) the viewport: the browser context, every width's height, the shot clip, the boxes files' height, page.json's
   * viewport, and the base width (ranges: the range holding it is the base). Default 390×844. */
  viewport?: { width: number; height: number };
  /** (v2) states, dark scheme and motion: entries in page.json, oracle per state and motion frame, oracle.json */
  states?: boolean;
  faces?: Face[]; picsDir?: string;
  /** (M5) a page still resolving after this many seconds is given up: its browser context closed, so nothing waits on
   * it, and resolvePage throws "page timeout". Default 1800; 0: none. */
  timeoutS?: number;
  /** where Google Fonts and a page's own font files are kept (their absolute paths go into page.json) */
  fontsDir?: string;
  pageId?: string;
  /** the folder served as "/" (a site's root, so /assets/app.css resolves); default: the page's folder */
  siteRoot?: string;
  /** media ranges (M3): resolve once per width range and write each element's differences */
  ranges?: boolean;
  /** write the computed text differences into range entries too (FORMAT v1.3; default on) */
  rangeText?: boolean;
  /** the cascade check: every winner against Chrome's computed value */
  check?: boolean;
  /** write every element's computed longhands per oracle width to <dir>/<page-id>/computed.<w>.json (for rebuild.ts) */
  computedDir?: string;
  /** (M4) other hosts' resources (CDN CSS, JS, fonts): fetched once into <out>/net/ (listed in net/index.json) and served
   * from there, so a rerun with the cache in place makes no request; offline: the cache only */
  net?: boolean;
  offline?: boolean;
  /** (M4) the page's clock fixed at this local time (Date.now, new Date): dates a script writes are the same every run */
  clock?: string;
  /** (M4) after load: the network idle and the stylesheets and DOM unchanged for 500 ms (Tailwind's CDN script builds its
   * CSS at run time), then the page's own scripts stopped (CDP Emulation.setScriptExecutionDisabled): timers, observers
   * and width listeners leave the captured DOM alone while the resolver works */
  freeze?: boolean;
  /** Static oracle. Disable document scripts before navigation and throughout capture. */
  scriptsOff?: boolean;
  /** (M5) the width sweep: boxes only (base state, no shots) at each of these widths, boxes.chrome.sweep.json */
  sweep?: number[];
  /** (M5) only the sweep, into a page folder resolved before: the page's ids checked against its page.json, nothing
   * else written */
  sweepOnly?: boolean;
  /** (M5) only sourceBytes, merged into the page.json of a page folder resolved before (the page's elements checked) */
  bytesOnly?: boolean;
  /** (M5) page.json again (base, ranges, states; written atomically) in a page folder resolved before, its oracle kept:
   * the elements and the state keys must be the ones its page.json and oracle.json have */
  pageOnly?: boolean;
  /** (v2.5) only the opener probe: openers.json in out (its cost per page), nothing else */
  openersOnly?: boolean;
  /** (v2.1) page.json only: the base tree built again and merged into the page.json already in out (mergeV21); no
   * ranges, states or oracle are resolved and no other file is written */
  upgrade?: boolean;
};

// (M4) the user agent the network cache fetches with (a desktop Chrome)
/** (M4) Math.random seeded (mulberry32), so a page's random choices repeat from run to run. */
const SEEDED_RANDOM = `(() => { let a = 0x9e3779b9; Math.random = function () { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; })();`;
/** (M4) One-shot timers of 10 s or less still to fire (window.__h2fTimers), for --freeze to wait on. */
const TIMER_WATCH = `(() => {
  const pending = new Set(), set = window.setTimeout, clear = window.clearTimeout;
  window.setTimeout = function (fn, ms, ...rest) {
    if (typeof fn !== "function" || !(Number(ms) <= 10000)) return set.call(window, fn, ms, ...rest);
    let id;
    id = set.call(window, function () { pending.delete(id); return fn.apply(this, arguments); }, ms, ...rest);
    pending.add(id);
    return id;
  };
  window.clearTimeout = function (id) { pending.delete(id); return clear.call(window, id); };
  Object.defineProperty(window, "__h2fTimers", { get: () => pending.size });
})();`;

/** The resolver's Chrome oracle frames (base, state, motion). */
const CHROME_FRAME = /^(boxes\.chrome\.\d+(@.+)?\.json|shot\.chrome\.\d+(@.+)?\.png)$/;

/** Hard-links each oracle frame to the first one with the same bytes; returns how many became links. */
export function linkSameFrames(dir: string): { linked: number; bytes: number } {
  const first = new Map<string, string>();
  let linked = 0, bytes = 0;
  for (const f of readdirSync(dir).sort()) {
    if (!CHROME_FRAME.test(f)) continue;
    const p = join(dir, f);
    const data = readFileSync(p);
    const h = createHash("sha1").update(data).digest("hex") + ":" + data.length;
    const o = first.get(h);
    if (!o) { first.set(h, p); continue; }
    unlinkSync(p);
    linkSync(o, p);
    linked++;
    bytes += data.length;
  }
  return { linked, bytes };
}

const NET_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
const TYPE_EXT: Record<string, string> = { "text/css": ".css", "text/javascript": ".js", "application/javascript": ".js", "font/woff2": ".woff2", "font/woff": ".woff", "font/ttf": ".ttf", "image/svg+xml": ".svg", "text/html": ".html", "application/json": ".json" };

// (M5, FORMAT v2.4) a picture's kind from its bytes (then the name's or type's extension): the five FORMAT allows, and the
// ones the resolver turns into png first (Flutter does not decode them on every platform)
const PIC_EXTS = new Set([".png", ".jpg", ".gif", ".webp", ".svg"]);
const PNG_FIRST = new Set([".avif", ".bmp", ".ico", ".tiff", ".heic"]);
const PIC_TYPES: Record<string, string> = { ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif", ".webp": "image/webp", ".svg": "image/svg+xml" };
const IMAGE_TYPE_EXT: Record<string, string> = { "image/png": ".png", "image/jpeg": ".jpg", "image/jpg": ".jpg", "image/gif": ".gif", "image/webp": ".webp", "image/avif": ".avif", "image/svg+xml": ".svg", "image/bmp": ".bmp", "image/x-icon": ".ico", "image/vnd.microsoft.icon": ".ico", "image/tiff": ".tiff", "image/heic": ".heic" };
export function pictureExt(b: Buffer, hint: string): string | null {
  if (b.length >= 8 && b[0] === 0x89 && b.toString("latin1", 1, 4) === "PNG") return ".png";
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return ".jpg";
  if (b.length >= 6 && b.toString("latin1", 0, 4) === "GIF8") return ".gif";
  if (b.length >= 12 && b.toString("latin1", 0, 4) === "RIFF" && b.toString("latin1", 8, 12) === "WEBP") return ".webp";
  if (b.length >= 12 && b.toString("latin1", 4, 8) === "ftyp" && /^avi[fs]/.test(b.toString("latin1", 8, 12))) return ".avif";
  if (b.length >= 12 && b.toString("latin1", 4, 8) === "ftyp" && /^(heic|heix|mif1)/.test(b.toString("latin1", 8, 12))) return ".heic";
  if (b.length >= 26 && b.toString("latin1", 0, 2) === "BM") return ".bmp";
  if (b.length >= 6 && b[0] === 0 && b[1] === 0 && b[2] === 1 && b[3] === 0) return ".ico";
  if (b.length >= 8 && (b.toString("latin1", 0, 4) === "II*" + String.fromCharCode(0) || b.toString("latin1", 0, 4) === "MM" + String.fromCharCode(0) + "*")) return ".tiff";
  const head = b.toString("utf8", 0, Math.min(b.length, 4096)).replace(/^\uFEFF/, "");
  if (/^\s*(<\?xml[^>]*>\s*)?(<!--[\s\S]*?-->\s*|<!DOCTYPE[^>]*>\s*)*<svg[\s>]/i.test(head)) return ".svg";
  const h = hint.toLowerCase().replace(/^\.jpeg$/, ".jpg").replace(/^\.tif$/, ".tiff");
  return PIC_EXTS.has(h) || PNG_FIRST.has(h) ? h : null;
}
// (M5, FORMAT v2.4 natural sizes) an svg's own size: width and height given in px (or bare numbers) count, anything else
// (none, %, em) gives none; the ratio is the viewBox's, else width/height
export function svgNatural(text: string): { hasW: boolean; hasH: boolean; ratio: number | null } {
  const tag = /<svg\b[^>]*>/i.exec(text)?.[0] ?? "";
  const attr = (n: string) => new RegExp(`\\s${n}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, "i").exec(tag);
  const len = (n: string) => { const m = attr(n); const v = (m?.[1] ?? m?.[2] ?? "").trim(); return /^(\d+\.?\d*|\.\d+)(px)?$/i.test(v) ? parseFloat(v) : null; };
  const w = len("width"), h = len("height");
  const vb = attr("viewBox"), parts = (vb?.[1] ?? vb?.[2] ?? "").trim().split(/[\s,]+/).map(Number);
  const ratio = parts.length === 4 && parts[2]! > 0 && parts[3]! > 0 ? parts[2]! / parts[3]! : w && h ? w / h : null;
  return { hasW: w !== null && w > 0, hasH: h !== null && h > 0, ratio: ratio === null ? null : Math.round(ratio * 1e4) / 1e4 };
}
// an avif, bmp, ico, tiff or heic image as png (macOS sips), or null
function asPng(bytes: Buffer, ext: string): Buffer | null {
  const base = join(tmpdir(), `h2f-pic-${process.pid}-${createHash("sha1").update(bytes).digest("hex").slice(0, 12)}`);
  try {
    writeFileSync(base + ext, bytes);
    const r = spawnSync("sips", ["-s", "format", "png", base + ext, "--out", base + ".png"], { encoding: "utf8", timeout: 60000 });
    return r.status === 0 && existsSync(base + ".png") ? readFileSync(base + ".png") : null;
  } catch {
    return null;
  } finally {
    rmSync(base + ext, { force: true });
    rmSync(base + ".png", { force: true });
  }
}
// a data: URL's payload: each %XX its byte, any other character (a bare % or < that Chrome takes too) its UTF-8 bytes
export function percentBytes(s: string): Buffer {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    if (s[i] === "%" && /^[0-9a-fA-F]{2}$/.test(s.slice(i + 1, i + 3))) { out.push(parseInt(s.slice(i + 1, i + 3), 16)); i += 2; continue; }
    const cp = s.codePointAt(i)!;
    for (const b of Buffer.from(String.fromCodePoint(cp), "utf8")) out.push(b);
    if (cp > 0xffff) i++;
  }
  return Buffer.from(out);
}
// the url() addresses in a CSS value (quoted or not), each given to fn: its replacement, the address kept when fn gives it back
const URL_TOKEN = /url\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)\s"']*))\s*\)/gi;
export function mapUrls(value: string, fn: (url: string) => string | null): string {
  return value.replace(URL_TOKEN, (all, a, b, c) => {
    const u = (a ?? b ?? c ?? "").replace(/\\(.)/g, "$1");
    if (u.startsWith("#") || u.startsWith("picture:")) return all;
    const p = fn(u);
    return p === null ? "none" : p === u ? all : `url("${p}")`;
  });
}

// A browser Google serves TrueType to (the static instance per weight, the whole character set).
const GF_UA = "Mozilla/4.0";
const sha = (s: string, n = 8) => createHash("sha1").update(s).digest("hex").slice(0, n);

function curl(url: string, dest: string, ua?: string) {
  const args = ["-sfL", "--max-time", "60", "-o", dest + ".part", url];
  if (ua) args.unshift("-A", ua);
  const r = spawnSync("curl", args);
  if (r.status !== 0) throw new Error(`download failed (${r.status}): ${url}`);
  spawnSync("mv", [dest + ".part", dest]);
}

/** Returns true iff [candidate] exists and its canonical realpath resides inside [siteRoot]. */
export function isWithinSiteRoot(siteRoot: string, candidate: string): boolean {
  if (!existsSync(candidate)) return false;
  try {
    const canonRoot = realpathSync(siteRoot);
    const canonFile = realpathSync(candidate);
    return canonFile === canonRoot || canonFile.startsWith(canonRoot + sep);
  } catch {
    return false;
  }
}

/** A Google Fonts stylesheet with its files fetched once into <fontsDir>/gf/ and served from there. */
export function googleFontsCss(url: string, fontsDir: string, offline = false): string {
  const dir = join(fontsDir, "gf");
  const cssFile = join(dir, `css-${sha(url, 16)}.css`);
  if (!existsSync(cssFile)) {
    if (offline) throw new Error(`offline, Google Fonts stylesheet not cached: ${url}`);
    mkdirSync(dir, { recursive: true });
    curl(url, cssFile, GF_UA);
  }
  const css = readFileSync(cssFile, "utf8");
  return css.replace(/@font-face\s*{[^}]*}/g, (block) => {
    const fam = /font-family:\s*['"]?([^;'"]+)['"]?;/.exec(block)?.[1] ?? "font";
    const weight = /font-weight:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "400";
    const style = /font-style:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "normal";
    const stretch = /font-stretch:\s*([^;]+);/.exec(block)?.[1]?.trim() ?? "normal";
    return block.replace(/url\((https:\/\/fonts\.gstatic\.com\/[^)]+)\)/g, (_a, src: string) => {
      const name = `${fam.replace(/[^A-Za-z0-9]+/g, "")}-${weight.replace(/\s+/g, "_")}${style === "normal" ? "" : "-" + style}${stretch === "normal" ? "" : "-" + stretch}-${sha(src)}${extname(new URL(src).pathname) || ".ttf"}`;
      const file = join(dir, name);
      if (!existsSync(file)) {
        if (offline) throw new Error(`offline, Google Font file not cached: ${src}`);
        mkdirSync(dir, { recursive: true });
        curl(src, file);
        const magic = readFileSync(file).subarray(0, 4).toString("latin1");
        if (!["\x00\x01\x00\x00", "true", "OTTO", "ttcf"].includes(magic)) throw new Error(`not a TrueType/OpenType file: ${src}`);
      }
      return `url(${GF_PREFIX}${name})`;
    });
  });
}

const TYPES: Record<string, string> = {
  ".html": "text/html; charset=utf-8", ".css": "text/css; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript",
  ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
  ".gif": "image/gif", ".webp": "image/webp", ".avif": "image/avif", ".ttf": "font/ttf", ".otf": "font/otf",
  ".woff": "font/woff", ".woff2": "font/woff2", ".ico": "image/x-icon",
  // (M5) XHTML is parsed as XML (a <style>'s CDATA section is then markup, not CSS)
  ".xht": "application/xhtml+xml; charset=utf-8", ".xhtml": "application/xhtml+xml; charset=utf-8",
};
const FONT_EXT = new Set([".ttf", ".otf", ".woff", ".woff2", ".ttc"]);

/** (v2) A page font kept as TrueType/OpenType under <fontsDir>/files/: WOFF and WOFF2 converted (sfnt.py), the rest
 * as they are. null when the conversion fails. */
const SFNT_PY = join(import.meta.dir, "sfnt.py");
function keptFont(fontsDir: string, bytes: Buffer, name: string): string | null {
  const magic = bytes.subarray(0, 4).toString("latin1");
  const hash = createHash("sha1").update(bytes).digest("hex").slice(0, 12);
  const stem = join(fontsDir, "files", `${hash}-${name.replace(/\.(woff2?|ttf|otf|ttc)$/i, "").replace(/[^\w.-]+/g, "_").slice(0, 40)}`);
  for (const ext of [".ttf", ".otf", ".ttc"]) if (existsSync(stem + ext)) return stem + ext;
  mkdirSync(dirname(stem), { recursive: true });
  if (magic === "wOFF" || magic === "wOF2") {
    const tmp = stem + (magic === "wOF2" ? ".woff2" : ".woff");
    writeFileSync(tmp, bytes);
    const r = spawnSync("python3", ["-I", SFNT_PY, tmp, stem + ".sfnt"]);
    rmSync(tmp, { force: true });
    if (r.status !== 0 || !existsSync(stem + ".sfnt")) return null;
    const out = stem + (readFileSync(stem + ".sfnt").subarray(0, 4).toString("latin1") === "OTTO" ? ".otf" : ".ttf");
    renameSync(stem + ".sfnt", out);
    return out;
  }
  const out = stem + (magic === "OTTO" ? ".otf" : magic === "ttcf" ? ".ttc" : ".ttf");
  writeFileSync(out, bytes);
  return out;
}

/** `ios/dark/ai.generate.0.html` → `ios__dark__ai.generate.0` (FORMAT: catalog path, / → __, .html dropped). */
export function pageIdOf(htmlPath: string): string {
  const abs = resolvePath(htmlPath);
  const rel = abs.startsWith(CATALOG + "/") ? abs.slice(CATALOG.length + 1) : basename(abs);
  return rel.replace(/\.html$/, "").split("/").join("__");
}

function catalogMode(htmlPath: string): "light" | "dark" | null {
  const m = /\/catalog\/ios\/(light|dark)\/[^/]+\.html$/.exec(resolvePath(htmlPath));
  return m ? (m[1] as "light" | "dark") : null;
}

/** The declarations a CDP style holds as written (not the longhands CDP adds after them). */
function declsOf(style: any, origin: Cand["origin"], base: number, importantOnly = false): Cand[] {
  if (!style) return [];
  const props: any[] = style.cssProperties ?? [];
  const hasRanges = props.some((p) => p.range);
  const out: Cand[] = [];
  props.forEach((p, j) => {
    if (hasRanges ? !p.range : p.implicit) return;
    if (p.disabled || p.parsedOk === false) return;
    if (importantOnly && !p.important) return;
    const value = String(p.value ?? "").replace(/\s*!\s*important\s*$/i, "");
    out.push({ name: p.name, value, important: !!p.important, origin, order: base + j });
  });
  return out;
}

/**
 * Candidates in cascade order. CDP lists matched rules in Chrome's normal order (layer, then specificity, then source
 * order), so rules of one layer stand together; an !important declaration ranks its layers the other way round
 * (css-cascade-5 6.4: earlier layers win, unlayered loses), and the style attribute beats every rule (element-attached
 * styles come before layers). Presentational hints are author rules of specificity 0 before all others.
 */
function candsOf(rules: any[], inline: any, attrs: any): Cand[] {
  const cands: Cand[] = declsOf(attrs, "attr", -1e6);
  const layerKey = (m: any) => (m.rule.layers ?? []).map((l: any) => l.text).join(".");
  const groups: string[] = [];
  const authorRules = rules.filter((m: any) => m.rule.origin !== "user-agent");
  for (const m of authorRules) if (groups[groups.length - 1] !== layerKey(m)) groups.push(layerKey(m));
  let g = -1, last: string | null = null;
  rules.forEach((m: any, i: number) => {
    const origin = m.rule.origin === "user-agent" ? "ua" : "author";
    // (v1.2) the browser's default declarations are candidates like any other; an author one of the same importance beats them
    if (origin === "ua") return void cands.push(...declsOf(m.rule.style, "ua", i * 1000));
    if (layerKey(m) !== last) { g++; last = layerKey(m); }
    for (const c of declsOf(m.rule.style, "author", 0)) {
      const group = c.important ? groups.length - 1 - g : g;
      cands.push({ ...c, order: group * 1e7 + i * 1000 + c.order });
    }
  });
  cands.push(...declsOf(inline, "author", 1e9));
  return cands;
}

/** The UA shadow node that draws each text input's placeholder (pierced snapshot), by owner id. */
function placeholderNodes(root: any): Map<string, number> {
  const out = new Map<string, number>();
  const find = (m: any): number | null => {
    const a: string[] = m.attributes ?? [];
    const j = a.indexOf("pseudo");
    if (j >= 0 && j % 2 === 0 && /placeholder/.test(a[j + 1] ?? "")) return m.nodeId;
    for (const k of m.children ?? []) {
      const r = find(k);
      if (r) return r;
    }
    return null;
  };
  const walk = (n: any) => {
    const a: string[] = n.attributes ?? [];
    const i = a.indexOf("data-h2f-id");
    if (i >= 0 && i % 2 === 0 && (n.nodeName === "INPUT" || n.nodeName === "TEXTAREA")) {
      for (const s of n.shadowRoots ?? []) {
        const r = find(s);
        if (r) out.set(a[i + 1]!, r);
      }
    }
    for (const k of n.children ?? []) walk(k);
  };
  walk(root);
  return out;
}

/** (v2.5) The text Chrome drew for each wanted ::before/::after (quotes, counters, attr()) and ::marker, from its layout. */
async function layoutTexts(cdp: { send(m: string, p?: any): Promise<any> }, want: string[]): Promise<Record<string, string>> {
  const wanted = new Set(want);
  const out: Record<string, string> = {};
  const snap = (await cdp.send("DOMSnapshot.captureSnapshot", { computedStyles: [] })) as any;
  const S: string[] = snap.strings;
  for (const d of snap.documents ?? []) {
    const N = d.nodes;
    const type = new Map<number, string>();
    (N.pseudoType?.index ?? []).forEach((ix: number, k: number) => type.set(ix, S[N.pseudoType.value[k]]!));
    const idOf = (i: number): string | null => {
      const a: number[] = N.attributes?.[i] ?? [];
      for (let j = 0; j + 1 < a.length; j += 2) if (S[a[j]!] === "data-h2f-id") return S[a[j + 1]!]!;
      return null;
    };
    const L = d.layout;
    for (let k = 0; k < (L?.nodeIndex?.length ?? 0); k++) {
      const t: number = L.text?.[k] ?? -1;
      const ni = L.nodeIndex[k];
      // a pseudo-element laid out with no text of its own (an image marker) is there, with ""
      if (t < 0 && type.get(ni) !== "marker") continue;
      const which = type.get(ni);
      if (which !== "before" && which !== "after" && which !== "marker") continue;
      const owner = idOf(N.parentIndex[ni]);
      const pid = owner + "::" + which;
      if (!owner || !wanted.has(pid)) continue;
      out[pid] = (out[pid] ?? "") + (t >= 0 ? S[t]! : "");
    }
  }
  return out;
}

/** (v2.5) A control's standard parts: its UA shadow nodes, by the names FORMAT gives them. */
const PART_OF: Record<string, string> = {
  "-webkit-file-upload-button": "file-selector-button", "file-selector-button": "file-selector-button",
  "-webkit-slider-runnable-track": "slider-track", "-webkit-slider-thumb": "slider-thumb",
  "-webkit-progress-bar": "progress-bar", "-webkit-progress-value": "progress-value",
  "-webkit-meter-bar": "meter-bar", "-webkit-meter-optimum-value": "meter-optimum",
  "-webkit-meter-suboptimum-value": "meter-suboptimum", "-webkit-meter-even-less-good-value": "meter-even-less-good",
  "-webkit-color-swatch": "color-swatch", "-webkit-calendar-picker-indicator": "calendar-picker-indicator",
  "-webkit-search-cancel-button": "search-cancel-button",
};
const textUnder = (n: any): string => (n.nodeType === 3 ? (n.nodeValue ?? "") : (n.children ?? []).map(textUnder).join(""));
function partNodes(root: any): Map<string, PartNode[]> {
  const out = new Map<string, PartNode[]>();
  const attrOf = (n: any, k: string): string | undefined => { const a: string[] = n?.attributes ?? []; for (let i = 0; i < a.length; i += 2) if (a[i] === k) return a[i + 1]; return undefined; };
  // up: the element the node inherits from (a shadow root's children inherit from its host)
  const inShadow = (n: any, into: PartNode[], up: any) => {
    let name = PART_OF[attrOf(n, "pseudo") ?? ""];
    // the range thumb has no pseudo attribute in the CDP DOM: it is the track's child with id thumb
    if (!name && attrOf(n, "id") === "thumb" && attrOf(up, "pseudo") === "-webkit-slider-runnable-track") name = "slider-thumb";
    if (name && !into.some((x) => x.name === name)) into.push({ name, nodeId: n.nodeId, parent: up?.nodeType === 1 ? up.nodeId : null, label: name === "file-selector-button" ? textUnder(n).trim() : null });
    const next = n.nodeType === 11 ? up : n;
    for (const k of n.children ?? []) inShadow(k, into, next);
    for (const s of n.shadowRoots ?? []) inShadow(s, into, next);
  };
  const walk = (n: any) => {
    const a: string[] = n.attributes ?? [];
    const i = a.indexOf("data-h2f-id");
    if (i >= 0 && i % 2 === 0 && /^(INPUT|PROGRESS|METER)$/.test(n.nodeName)) {
      const into: PartNode[] = [];
      for (const s of n.shadowRoots ?? []) inShadow(s, into, n);
      if (into.length) out.set(a[i + 1]!, into);
    }
    for (const k of n.children ?? []) walk(k);
    if (n.contentDocument) walk(n.contentDocument);
  };
  walk(root);
  return out;
}
const PART_TEXT = ["font-family", "font-size", "font-weight", "font-style", "font-stretch", "line-height", "color", "letter-spacing", "word-spacing", "white-space", "text-align", "text-transform"];
/**
 * (v2.5) Each part an author rule targets now, by the element rule (FORMAT's style item): the winning declarations of the
 * rules CDP matches on its UA shadow node (the node's own style attribute, which Chrome lets win, among them) as
 * longhands, var() resolved, em/rem and the v2.4 units in px, %, viewport units and calc() as written; only the longhands
 * an author rule declares.
 */
async function readParts(cdp: { send(m: string, p?: any): Promise<any> }, page: Page, host: string, list: PartNode[]): Promise<Record<string, Part>> {
  const out: Record<string, Part> = {};
  const pairsOf = async (nodeId: number): Promise<Array<[string, string]>> => ((await cdp.send("CSS.getComputedStyleForNode", { nodeId })) as any).computedStyle.map((c: any) => [c.name, c.value]);
  for (const p of list) {
    let m: any;
    try { m = await cdp.send("CSS.getMatchedStylesForNode", { nodeId: p.nodeId }); } catch { continue; }
    const rules = m.matchedCSSRules ?? [];
    const authored: Array<[string, string]> = [];
    for (const r of rules) if (r.rule?.origin === "regular") for (const c of declsOf(r.rule.style, "author", 0)) if (!c.name.startsWith("--")) authored.push([c.name, c.value]);
    if (!authored.length) continue;
    const own = await pairsOf(p.nodeId);
    const parent = p.parent ? await pairsOf(p.parent).catch(() => own) : own;
    const comp = new Map<string, string>(own);
    const style = (await page.evaluate(([h, c, o, pa, a]) => (window as any).__h2f.partStyle(h, c, o, pa, a), [host, candsOf(rules, m.inlineStyle, null), own, parent, authored] as const)) as Record<string, string>;
    if (!Object.keys(style).length) continue;
    const part: Part = { style };
    if (p.name === "file-selector-button") {
      part.text = Object.fromEntries(PART_TEXT.filter((k) => comp.has(k)).map((k) => [k, comp.get(k)!]));
      if (p.label) part.children = [{ text: p.label }];
    }
    out[p.name] = part;
  }
  return out;
}

/** Element nodes stamped with data-h2f-id, and their ::before/::after nodes, from a CDP document snapshot. */
function stampedNodes(root: any): { ids: Map<string, number>; pseudo: Map<string, number> } {
  const ids = new Map<string, number>();
  const pseudo = new Map<string, number>();
  const walk = (n: any) => {
    const a: string[] = n.attributes ?? [];
    for (let i = 0; i < a.length; i += 2) {
      if (a[i] === "data-h2f-id") {
        ids.set(a[i + 1]!, n.nodeId);
        for (const p of n.pseudoElements ?? []) if (p.pseudoType === "before" || p.pseudoType === "after" || p.pseudoType === "backdrop" || p.pseudoType === "marker") pseudo.set(`${a[i + 1]}::${p.pseudoType}`, p.nodeId);
      }
    }
    for (const k of n.children ?? []) walk(k);
    if (n.contentDocument) walk(n.contentDocument);
  };
  walk(root);
  return { ids, pseudo };
}

function picturesOf(node: any, into: Set<string>) {
  const scan = (s: unknown) => {
    if (typeof s === "string") for (const m of s.matchAll(/picture:([0-9a-zA-Z_-]+)/g)) into.add(m[1]!);
  };
  if (!node || typeof node !== "object") return;
  for (const v of Object.values(node.attrs ?? {})) scan(v);
  for (const v of Object.values(node.style ?? {})) scan(v);
  scan(node.svg);
  for (const k of node.children ?? []) picturesOf(k, into);
  for (const p of Object.values(node.pseudo ?? {})) picturesOf(p, into);
}

/** Every element and pseudo-element of a page.json tree by id. */
function indexTree(root: any): Map<string, any> {
  const m = new Map<string, any>();
  const walk = (n: any) => {
    m.set(n.id, n);
    for (const p of Object.values(n.pseudo ?? {})) m.set((p as any).id, p);
    for (const k of n.children ?? []) if (k.id) walk(k);
  };
  walk(root);
  return m;
}

/** A range's style: what differs from the base; a longhand that stops winning there is `unset` (absent = initial or inherited). */
function diffStyle(base: Record<string, string>, at: Record<string, string>): Record<string, string> {
  const d: Record<string, string> = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  for (const k of Object.keys(base)) if (!(k in at)) d[k] = "unset";
  return d;
}

function diffText(base: Record<string, string> | undefined, at: Record<string, string> | undefined): Record<string, string> | null {
  if (!at) return null;
  if (!base) return at;
  const d: Record<string, string> = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  for (const k of Object.keys(base)) if (!(k in at)) d[k] = k === "-webkit-text-fill-color" ? at.color! : "unset";
  return Object.keys(d).length ? d : null;
}

const weightOf = (w: string) => (w === "normal" || w === "" ? "400" : w === "bold" ? "700" : w);

export async function resolvePage(browser: Browser, opts: ResolveOpts): Promise<ResolveResult> {
  if (opts.scriptsOff && (opts.freeze || opts.openersOnly)) throw new Error("scriptsOff is incompatible with script freezing or click probing");
  const VW = opts.viewport?.width ?? DESIGN_W, VH = opts.viewport?.height ?? VIEW_H;
  const t0 = Date.now();
  const timing: Record<string, number> = {};
  let tMark = t0;
  const mark = (k: string) => {
    const n = Date.now();
    beat(`after ${k}`);
    if (process.env.H2F_TRACE) console.error(`trace ${opts.pageId ?? ""} ${k} +${n - tMark} ms`);
    timing[k] = (timing[k] ?? 0) + n - tMark;
    tMark = n;
  };
  const htmlPath = resolvePath(opts.html);
  const mode = catalogMode(htmlPath);
  const allFaces = opts.faces ?? loadFaces();
  const faces = mode ? allFaces : standInFaces(allFaces);
  const defined = definedFamilies(faces);
  const fontFiles = new Map(faces.map((f) => [basename(f.file), f.file]));
  const fontsDir = resolvePath(opts.fontsDir ?? join(FIXTURES, "fonts"));
  const source = readFileSync(htmlPath, "utf8");
  // Google Fonts stylesheets come from the page's own origin, so their @font-face rules stay readable (fonts used → files)
  const sameOriginGoogle = (s: string) => s.split("https://fonts.googleapis.com/").join(`${ORIGIN}/__h2f/gfapi/`);
  // (M4) with --net, other hosts' stylesheets are served same-origin (/__h2f/net/<scheme>/<host>/<path>): the CSSOM reads
  // their @font-face, @media and @keyframes rules (a cross-origin sheet's cssRules throw; Remix Icon's face was missed);
  // an address relative to one stays under the prefix and maps back to the real one
  const NET_PATH = "/__h2f/net/";
  const proxied = (href: string) => href.replace(/^(https?):\/\//i, (_m, s: string) => `${ORIGIN}${NET_PATH}${s.toLowerCase()}/`);
  const sameOriginNet = (s: string) => {
    if (!opts.net) return s;
    const ext = (u: string) => /^https?:\/\//i.test(u) && !u.startsWith(ORIGIN) && !/^https?:\/\/fonts\.googleapis\.com\//i.test(u);
    return s
      .replace(/<link\b[^>]*>/gi, (tag) => (/\brel\s*=\s*["']?[^"'>]*\bstylesheet\b/i.test(tag) ? tag.replace(/(\bhref\s*=\s*["']?)([^"'\s>]+)/i, (m, pre: string, u: string) => (ext(u) ? pre + proxied(u) : m)) : tag))
      .replace(/(@import\s+(?:url\(\s*)?["']?)([^"')\s;]+)/gi, (m, pre: string, u: string) => (ext(u) ? pre + proxied(u) : m));
  };
  // (M5) an .xht/.xhtml page is served as application/xhtml+xml
  const xml = !mode && /\.(xht|xhtml)$/i.test(htmlPath);
  const doc = sameOriginNet(sameOriginGoogle(mode ? catalogPage(source, mode, faces, defined) : plainPage(source, faces, defined)));
  // the stand-in faces of a plain page: a constructed sheet adopted at document start (harness.ts facesScript)
  const FACES = mode ? null : facesScript(faces);
  const siteRoot = resolvePath(opts.siteRoot ?? dirname(htmlPath));
  if (!htmlPath.startsWith(siteRoot + "/")) throw new Error(`${htmlPath} is not under the site root ${siteRoot}`);
  const pagePath = mode ? "/page.html" : "/" + relative(siteRoot, htmlPath);
  // (v2.2) a host page's sidecar, <page>.host.json (the design bench's pages, src/bench.ts): board, the id of the host's
  // board (its one child is the root); routes, path and query answered from a file (a font among them listed as served);
  // darkSource, the scheme comes from a second rendering merged afterwards, so the emulated one is left out
  const hostFile = htmlPath.replace(/\.html?$/i, "") + ".host.json";
  const host: { board?: string; routes?: Record<string, string>; darkSource?: string } | null = existsSync(hostFile) ? JSON.parse(readFileSync(hostFile, "utf8")) : null;
  if (opts.upgrade && !existsSync(join(opts.out, "page.json"))) throw new Error(`--v21: no page.json in ${opts.out}`);
  if (opts.sweepOnly && !existsSync(join(opts.out, "page.json"))) throw new Error(`--sweep-only: no page.json in ${opts.out}`);
  if (opts.sweepOnly && !opts.sweep?.length) throw new Error("--sweep-only needs --sweep");
  for (const [flag, on] of [["--bytes-only", opts.bytesOnly], ["--page-only", opts.pageOnly]] as const)
    if (on && !existsSync(join(opts.out, "page.json"))) throw new Error(`${flag}: no page.json in ${opts.out}`);
  // a pass over a page folder resolved before (v2.1 upgrade, sweep, sourceBytes): its ranges, states, oracle and pictures stay
  const only = !!(opts.upgrade || opts.sweepOnly || opts.bytesOnly);
  // (M5) --page-only: ranges and states again, the oracle (frames, oracle.json) and pictures untouched
  const noOracle = only || !!opts.pageOnly;
  // (M5) sourceBytes: the bytes of each linked or imported stylesheet as served, before the resolver's rewriting
  const cssSource = new Map<string, string>();
  mkdirSync(opts.out, { recursive: true });

  const served = new Map<string, string>(); // font address → the file on disk
  const blocked = new Set<string>();
  const routeNotes = new Set<string>();
  // (M5) a picture's file: <picsDir>/<id>.<ext>, else the catalog's (pictureFile)
  const picFileOf = (id: string): string | null => {
    if (!/^[0-9A-Za-z_-]+$/.test(id)) return null;
    if (opts.picsDir) for (const e of PIC_EXTS) { const f = join(opts.picsDir, id + e); if (existsSync(f)) return f; }
    return pictureFile(id);
  };
  // (M4) the network cache: <out>/net/<sha>.<ext> and net/index.json {url: {file, status, type, bytes}}
  const netDir = join(opts.out, "net");
  const netIndexFile = join(netDir, "index.json");
  let netIndex: Record<string, { file: string; status: number; type: string; bytes: number }> | null = null;
  const netUse = { fetched: 0, cached: 0, failed: 0 };
  const netGet = async (href: string) => {
    netIndex ??= existsSync(netIndexFile) ? JSON.parse(readFileSync(netIndexFile, "utf8")) : {};
    const have = netIndex![href];
    if (have) {
      netUse.cached++;
      return { ...have, body: readFileSync(join(netDir, have.file)) };
    }
    if (opts.offline) {
      netUse.failed++;
      routeNotes.add(`offline, not in net/: ${href}`);
      return null;
    }
    try {
      const res = await fetch(href, { headers: { "user-agent": NET_UA }, redirect: "follow" });
      const body = Buffer.from(await res.arrayBuffer());
      const type = res.headers.get("content-type") ?? "application/octet-stream";
      const ext = extname(new URL(href).pathname).toLowerCase().slice(0, 8) || TYPE_EXT[type.split(";")[0]!.trim()] || "";
      const name = `${sha(href, 16)}${ext}`;
      mkdirSync(netDir, { recursive: true });
      writeFileSync(join(netDir, name), body);
      netIndex![href] = { file: name, status: res.status, type, bytes: body.length };
      writeFileSync(netIndexFile, JSON.stringify(netIndex, null, 1) + "\n");
      netUse.fetched++;
      return { ...netIndex![href], body };
    } catch (e) {
      netUse.failed++;
      routeNotes.add(`fetch failed: ${href}: ${String(e)}`);
      return null;
    }
  };
  const context = await browser.newContext({ javaScriptEnabled: !opts.scriptsOff, viewport: { width: VW, height: VH }, deviceScaleFactor: 1, colorScheme: "light" });
  // (M5) no page hangs the resolver: past the limit the context is closed, every wait on it fails, and the page throws
  const limitS = opts.timeoutS ?? 1800;
  let timedOut = false;
  const deadline = limitS > 0 ? setTimeout(() => { timedOut = true; void context.close().catch(() => {}); }, limitS * 1000) : null;
  if (opts.clock) await context.clock.setFixedTime(new Date(opts.clock));
  // (M4) --clock also seeds Math.random (a page that picks a delay or fills results at random draws the same each run)
  if (opts.clock) await context.addInitScript(SEEDED_RANDOM);
  // (M4) --freeze waits for the one-shot timers a page starts while loading (a simulated search or sync) to fire
  if (opts.freeze) await context.addInitScript(TIMER_WATCH);
  if (host?.board) await context.addInitScript(`window.__h2fBoardId = ${JSON.stringify(host.board)};`);
  if (FACES) await context.addInitScript(FACES);
  try {
    // (M4) a resource from another host, from the net cache: key is the address the page asked for (the real one, or
    // its same-origin stand-in), under which a font it brings is served
    const serveNet = async (route: any, real: string, key: string) => {
      const hit = await netGet(real);
      if (!hit) return false;
      const path = new URL(real).pathname;
      const ext = extname(path).toLowerCase();
      const isCss = ext === ".css" || /text\/css/.test(hit.type);
      if (FONT_EXT.has(ext) || /^font\//.test(hit.type)) {
        // converted, as page.json wants TrueType/OpenType
        const kept = keptFont(fontsDir, hit.body, basename(path) || "font");
        if (kept) served.set(key, kept);
        else routeNotes.add(`net font could not be converted to TrueType/OpenType: ${real}`);
      }
      if (isCss) cssSource.set(key, hit.body.toString("utf8"));
      const body = isCss ? sameOriginNet(sameOriginGoogle(customPropsWithStandIns(cssWithStandIns(hit.body.toString("utf8"), defined, "'"), defined))) : hit.body;
      await route.fulfill({ status: hit.status, contentType: hit.type, body });
      return true;
    };
    await context.route("**/*", async (route) => {
      let url: URL;
      try {
        url = new URL(route.request().url());
      } catch {
        return route.abort();
      }
      if (url.origin === ORIGIN) {
        const path = decodeURIComponent(url.pathname);
        if (path === pagePath) return route.fulfill({ status: 200, contentType: TYPES[xml ? ".xhtml" : ".html"], body: doc });
        const hostHit = host?.routes?.[url.pathname + url.search];
        if (hostHit && existsSync(hostHit)) {
          const ext = extname(hostHit).toLowerCase();
          if (FONT_EXT.has(ext)) served.set(url.href, hostHit);
          if (ext === ".css") cssSource.set(url.href, readFileSync(hostHit, "utf8"));
          return route.fulfill({ status: 200, contentType: TYPES[ext] ?? (FONT_EXT.has(ext) ? "font/ttf" : "application/octet-stream"), body: readFileSync(hostHit) });
        }
        if (opts.net && url.pathname.startsWith(NET_PATH)) {
          const rest = url.pathname.slice(NET_PATH.length);
          const k = rest.indexOf("/");
          const real = `${rest.slice(0, k)}://${rest.slice(k + 1)}${url.search}`;
          if (await serveNet(route, real, url.href)) return;
          blocked.add(new URL(real).hostname);
          return route.abort();
        }
        if (path.startsWith("/__h2f/gfapi/")) {
          const real = "https://fonts.googleapis.com/" + url.pathname.slice("/__h2f/gfapi/".length) + url.search;
          try {
            const gcss = googleFontsCss(real, fontsDir, !!opts.offline);
            cssSource.set(url.href, gcss);
            return route.fulfill({ status: 200, contentType: TYPES[".css"], body: gcss });
          } catch (e) {
            routeNotes.add(String(e));
            return route.fulfill({ status: 502, body: "" });
          }
        }
        if (url.href.startsWith(FONT_PREFIX)) {
          const file = fontFiles.get(path.slice("/__h2f/font/".length));
          if (file) {
            served.set(url.href, file);
            return route.fulfill({ status: 200, contentType: "font/ttf", body: readFileSync(file) });
          }
        } else if (url.href.startsWith(GF_PREFIX)) {
          const file = join(fontsDir, "gf", basename(path));
          if (existsSync(file)) {
            served.set(url.href, file);
            return route.fulfill({ status: 200, contentType: "font/ttf", body: readFileSync(file) });
          }
        } else if (path.startsWith("/__h2f/picid/")) {
          // (M5) a picture by id, for its natural size: the file in picsDir, else the catalog's
          const file = picFileOf(path.slice("/__h2f/picid/".length));
          if (file) return route.fulfill({ status: 200, contentType: PIC_TYPES[extname(file).toLowerCase()] ?? "application/octet-stream", body: readFileSync(file) });
          return route.fulfill({ status: 404, body: "" });
        } else if (url.href.startsWith(PIC_PREFIX)) {
          const id = path.slice("/__h2f/pic/".length);
          const file = opts.scriptsOff ? picFileOf(id) : pictureFile(id);
          if (file) return route.fulfill({ status: 200, contentType: TYPES[extname(file)] ?? "image/jpeg", body: readFileSync(file) });
        } else {
          let file = join(siteRoot, path);
          if (isWithinSiteRoot(siteRoot, file) && statSync(file).isDirectory()) file = join(file, "index.html");
          if (isWithinSiteRoot(siteRoot, file)) {
            const ext = extname(file).toLowerCase();
            if (ext === ".css") {
              const text = readFileSync(file, "utf8");
              cssSource.set(url.href, text);
              return route.fulfill({ status: 200, contentType: TYPES[".css"], body: sameOriginGoogle(customPropsWithStandIns(cssWithStandIns(text, defined, "'"), defined)) });
            }
            if (ext === ".woff" || ext === ".woff2") {
              // (v2) converted, as page.json wants TrueType/OpenType
              const kept = keptFont(fontsDir, readFileSync(file), basename(file));
              if (kept) served.set(url.href, kept);
              else routeNotes.add(`page font could not be converted to TrueType/OpenType: ${basename(file)}`);
            } else if (FONT_EXT.has(ext)) {
              const kept = opts.scriptsOff && file.startsWith(fontsDir + "/") ? file : join(fontsDir, "files", `${sha(file)}-${basename(file)}`);
              if (!existsSync(kept)) {
                mkdirSync(dirname(kept), { recursive: true });
                copyFileSync(file, kept);
              }
              served.set(url.href, kept);
              if (ext !== ".ttf" && ext !== ".otf") routeNotes.add(`page font is not TrueType/OpenType: ${basename(file)}`);
            }
            return route.fulfill({ status: 200, contentType: TYPES[ext] ?? "application/octet-stream", body: readFileSync(file) });
          }
        }
        routeNotes.add(`not found: ${path}`);
        return route.fulfill({ status: 404, body: "" });
      }
      if (url.hostname === "fonts.googleapis.com") {
        try {
          const gcss = googleFontsCss(url.href, fontsDir, !!opts.offline);
          cssSource.set(url.href, gcss);
          return route.fulfill({ status: 200, contentType: TYPES[".css"], body: gcss });
        } catch (e) {
          routeNotes.add(String(e));
          return route.fulfill({ status: 502, body: "" });
        }
      }
      if (opts.net && (url.protocol === "https:" || url.protocol === "http:")) {
        if (await serveNet(route, url.href, url.href)) return;
      }
      blocked.add(url.hostname);
      return route.abort();
    });
    // (v2.5) a page brought to rest: loaded, (--freeze) settled with its scripts then stopped, the in-page code in, stamped,
    // its animations parked. The opener probe brings a second copy to rest the same way (its notes are its own).
    const spare = new Set<string>();
    const atRest = async (pg: Page, pc: CDPSession, main: boolean) => {
      if (opts.scriptsOff) await pc.send("Emulation.setScriptExecutionDisabled", { value: true });
      await pg.goto(`${ORIGIN}${pagePath}`, { waitUntil: "load" });
      if (opts.scriptsOff) {
        // DevTools evaluation remains available for measurement. Page timers and rAF stay disabled.
        await pg.evaluate(board => { (window as any).__h2fFrozen = true; (window as any).__h2fBoardId = board; }, host?.board);
      }
      if (xml) {
        // a document that is not well-formed draws Chrome's error page instead
        const err = (await pg.evaluate(() => document.getElementsByTagNameNS("*", "parsererror")[0]?.textContent ?? null)) as string | null;
        if (err !== null) throw new Error(`XHTML parse error: ${err.replace(/\s+/g, " ").trim().slice(0, 300)}`);
      }
      if (FACES) await pg.evaluate(FACES);
      // (M4) a page whose scripts build it: the network idle, stylesheets and DOM settled, then its scripts stopped
      const idle: { networkIdle: boolean; settledMs: number; stillChanging: boolean; timersPending?: number } = { networkIdle: true, settledMs: 0, stillChanging: false };
      if (opts.freeze) {
        // lazy images load now, as they would once scrolled to
        await pg.evaluate(() => { for (const img of document.images) if (img.loading === "lazy") img.loading = "eager"; });
        await pg.waitForLoadState("networkidle", { timeout: 15000 }).catch(() => {
          idle.networkIdle = false;
          (main ? routeNotes : spare).add("network not idle after 15 s");
        });
        const ts = Date.now();
        let last = "", since = Date.now();
        for (;;) {
          const sig = (await pg.evaluate(() => {
            let n = 0, s = 0;
            for (const st of document.styleSheets) {
              n++;
              try { for (const r of st.cssRules) s += r.cssText.length; } catch { /* cross-origin */ }
            }
            return `${n}:${s}:${document.documentElement.outerHTML.length}|${(window as any).__h2fTimers ?? 0}`;
          })) as string;
          const timers = Number(sig.split("|")[1]);
          if (sig !== last) { last = sig; since = Date.now(); }
          else if (Date.now() - since >= 500 && !timers) break;
          if (Date.now() - ts > 15000) {
            if (timers) { idle.timersPending = timers; (main ? routeNotes : spare).add(`${timers} timer(s) still pending after 15 s`); }
            else { idle.stillChanging = true; (main ? routeNotes : spare).add("stylesheets or DOM still changing after 15 s"); }
            break;
          }
          await pg.waitForTimeout(100);
        }
        await pg.evaluate("document.fonts.ready.then(() => 0)");
        idle.settledMs = Date.now() - ts;
        await pc.send("Emulation.setScriptExecutionDisabled", { value: true });
        await pg.evaluate("window.__h2fFrozen = true");
        if (main) mark("idle");
      }
      if (opts.viewport) await pg.evaluate((v) => { (window as any).__h2fViewport = v; }, { width: VW, height: VH });
      await pg.evaluate(INPAGE);
      const settled = (await pg.evaluate("window.__h2f.settle()")) as { broken: string[] };
      const stamped = (await pg.evaluate("window.__h2f.stamp()")) as { count: number };
      // (v2) the rest state: running CSS animations parked (their frames are motion oracle), transitions finished
      const parked = (await pg.evaluate("window.__h2s.rest()")) as Array<{ id: string; name: string; timing: any }>;
      return { idle, settled, stamped, parked };
    };
    const page: Page = await context.newPage();
    // CSS enabled before the page loads: it tracks each sheet as it arrives (enabled after, it fetches them all again and
    // waits up to 5 s for that)
    const cdp: CDPSession = await context.newCDPSession(page);
    await cdp.send("DOM.enable");
    await cdp.send("CSS.enable");
    const { idle, settled, stamped, parked } = await atRest(page, cdp, true);
    mark("load");
    // (v2.5, G1) the opener probe, on a second copy of the page at rest (openers.ts); it gives each dialog closed at rest
    // its kinds too. The copy must be stamped as this page is, or its ids name other elements.
    const runOpeners = async (): Promise<OpenerProbe> => {
      const t1 = Date.now();
      const pg = await context.newPage();
      const closer = (p: Page) => { if (p !== pg && p !== page) p.close().catch(() => {}); };
      context.on("page", closer);
      pg.on("dialog", (d) => { d.dismiss().catch(() => {}); });
      try {
        const pc = await context.newCDPSession(pg);
        await pc.send("DOM.enable");
        const r = await atRest(pg, pc, false);
        const sigOf = "[...document.querySelectorAll('[data-h2f-id]')].map((e) => e.localName).join(',')";
        if (r.stamped.count !== stamped.count || (await pg.evaluate(sigOf)) !== (await page.evaluate(sigOf))) {
          return { openers: {}, dialogKinds: {}, notes: ["openers: the page's second copy has other elements; no probe"], stats: { declared: 0, own: 0, delegated: 0, candidates: 0, clicked: 0, covered: 0, capped: 0, drift: 0, ms: 0, loadMs: Date.now() - t1 } };
        }
        // a navigation of the copy is answered 204: it stays where it is
        await pg.route("**/*", (route) => {
          const q = route.request();
          if (q.isNavigationRequest() && q.frame() === pg.mainFrame()) return route.fulfill({ status: 204, body: "" });
          return route.fallback();
        });
        const loadMs = Date.now() - t1;
        const res = await probeOpeners(pg, pc, !!opts.freeze);
        return { ...res, stats: { ...res.stats, loadMs }, notes: [...res.notes, ...[...spare].map((n) => `openers copy: ${n}`)] };
      } finally {
        context.off("page", closer);
        await pg.close().catch(() => {});
      }
    };
    if (opts.openersOnly) {
      const o: any = await runOpeners();
      // (v2.5) the svgs the author-CSS pass changes, at each width (the pages a re-resolve for it has to reach)
      const reach: Record<string, Record<string, unknown>> = {};
      for (const w of opts.widths?.length ? opts.widths : [VW]) {
        await page.setViewportSize({ width: w, height: VH });
        const r = (await page.evaluate(() => (window as any).__h2f.svgReach())) as Record<string, unknown>;
        if (Object.keys(r).length) reach[w] = r;
      }
      o.svgReach = reach;
      mkdirSync(opts.out, { recursive: true });
      writeAtomic(join(opts.out, "openers.json"), JSON.stringify(o, null, 1) + "\n");
      return { pageId: opts.pageId ?? pageIdOf(htmlPath), elements: stamped.count, fonts: 0, notes: o.notes, broken: [], ms: Date.now() - t0, timing, openers: o.stats } as any;
    }
    // (M5, FORMAT v2.3) sourceBytes, before any pass adds a sheet of its own. A <style> counts as written in the HTML: its
    // served text (the stand-in faces in its font lists, picture and font addresses) maps back to the source's block
    const sourceBytes = await (async () => {
      const strip = (s: string) => s.replace(/[ \t\n\r\f]+/g, "");
      const cdata = (s: string) => (xml ? s.split("<![CDATA[").join("").split("]]>").join("") : s);
      const asServed = new Map<string, string>();
      for (const m of source.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style\s*>/gi)) {
        const body = m[1]!;
        const plain = sameOriginNet(sameOriginGoogle(withPictureUrls(customPropsWithStandIns(cssWithStandIns(body, defined), defined))));
        const phone = sameOriginNet(sameOriginGoogle(withPictureUrls(cssWithStandIns(body, defined))));
        for (const s of [plain, phone, body]) if (!asServed.has(strip(cdata(s)))) asServed.set(strip(cdata(s)), cdata(body));
      }
      const sheets = (await page.evaluate("window.__h2f.authorSheets()")) as Array<{ kind: string; href?: string; text?: string; rules?: string }>;
      let css = 0;
      for (const s of sheets) {
        if (s.kind === "link") css += nonWs(cssSource.get(s.href!) ?? s.rules ?? "");
        else if (s.kind === "style") css += nonWs(asServed.get(strip(s.text!)) ?? s.text!);
        else css += nonWs(s.text ?? "");
      }
      return { html: nonWs(readFileSync(htmlPath)), css, svg: svgSpans(source).reduce((a, s) => a + nonWs(s), 0) };
    })();
    // CDP node ids: every DOM.getDocument call replaces them, so one shared map, refreshed with each snapshot
    const nodes: NodeMaps = { ids: new Map(), pseudo: new Map(), placeholder: new Map(), parts: new Map() };
    const refreshNodes = async () => {
      const { root } = (await cdp.send("DOM.getDocument", { depth: -1, pierce: true })) as any;
      const s = stampedNodes(root);
      nodes.ids = s.ids;
      nodes.pseudo = s.pseudo;
      nodes.placeholder = placeholderNodes(root);
      nodes.parts = partNodes(root);
      return root;
    };
    const docRoot = await refreshNodes();
    const ids = nodes.ids;
    if (ids.size !== stamped.count) throw new Error(`stamped ${stamped.count} elements, CDP sees ${ids.size}`);

    const matchedFor = async (id: string) => {
      const m = (await cdp.send("CSS.getMatchedStylesForNode", { nodeId: nodes.ids.get(id)! })) as any;
      const ps: Record<string, Cand[]> = {};
      for (const pe of m.pseudoElements ?? []) {
        if (pe.pseudoType === "before" || pe.pseudoType === "after" || pe.pseudoType === "backdrop" || pe.pseudoType === "marker") ps[pe.pseudoType] = candsOf(pe.matches ?? [], null, null);
      }
      // (v2) ::placeholder: the rules of the UA shadow node that draws it (its own inline style is the UA's)
      const ph = nodes.placeholder.get(id);
      if (ph) {
        const mp = (await cdp.send("CSS.getMatchedStylesForNode", { nodeId: ph })) as any;
        ps.placeholder = candsOf(mp.matchedCSSRules ?? [], null, null);
      }
      return { cands: candsOf(m.matchedCSSRules ?? [], m.inlineStyle, m.attributesStyle), pseudo: ps };
    };
    const matched = async () => {
      const raw: Record<string, { cands: Cand[]; pseudo: Record<string, Cand[]> }> = {};
      for (const id of nodes.ids.keys()) raw[id] = await matchedFor(id);
      return raw;
    };
    const raw = await matched();
    mark("matched");
    // tokens: custom properties declared on html (:root)
    const htmlNode = docRoot.children?.find((n: any) => n.nodeName === "HTML");
    let tokenCands: Cand[] = [];
    if (htmlNode) {
      const m = (await cdp.send("CSS.getMatchedStylesForNode", { nodeId: htmlNode.nodeId })) as any;
      tokenCands = candsOf(m.matchedCSSRules ?? [], m.inlineStyle, null).filter((c) => c.name.startsWith("--") && c.origin !== "ua");
    }
    mark("cascade");

    // media ranges: the width ranges the page's width queries make, each with the width it is resolved at
    let bp0: { bounds: number[]; media: string[]; container: number; features: Record<string, number> } | undefined;
    const rangeList: Range[] = [];
    if (opts.ranges) {
      bp0 = (await page.evaluate("window.__h2f.breakpoints()")) as typeof bp0;
      let lo = 0;
      for (const b of bp0!.bounds) {
        if (b <= lo) continue;
        rangeList.push({ min: lo, max: b - 1, at: 0, base: false });
        lo = b;
      }
      rangeList.push({ min: lo, max: null, at: 0, base: false });
      const inside = (w: number, r: Range) => w >= r.min && (r.max === null || w <= r.max);
      for (const r of rangeList) {
        r.base = inside(VW, r);
        r.at = r.base ? VW : (opts.widths.find((w) => inside(w, r)) ?? (r.min === 0 ? r.max! : r.min));
      }
    }
    // (v2.5) the tree, with the text Chrome drew for pseudo-elements whose content the layout makes
    const buildTree = async (r: unknown, o: Record<string, unknown> = {}) => {
      const want = (await page.evaluate("window.__h2f.drawnPseudos()")) as string[];
      const pt = want.length ? await layoutTexts(cdp as any, want) : null;
      const t = (await page.evaluate(([x, oo]) => (window as any).__h2f.build(x, oo), [r, pt ? { ...o, pseudoText: pt } : o] as const)) as { root: any; notes: string[] };
      for (const pid of want) if (!pid.endsWith("::marker") && !(pid in (pt ?? {}))) t.notes.push(`${pid}: content drawn by the layout, but no layout text found (strings kept)`);
      return t;
    };
    let built = await buildTree(raw);
    mark("build");
    const usedEarly = (await page.evaluate("window.__h2f.fontsUsed()")) as Array<{ family: string; weight: string; style: string; stretch: string }>;

    // Every glyph must come from a face the map served. Emoji are drawn in Apple Color Emoji (listed in fonts); any
    // other platform face drawing glyphs is a note.
    const fallback = new Map<string, number>();
    // (v2.1) and each platform face by PostScript name (listed in fonts; the emoji face as before)
    const sysUsed = new Map<string, { family: string; ps: string; glyphs: number }>();
    // (v2.2) wherever text draws: elements, ::before/::after content and placeholders; the base here, then each range
    // width (the ranges pass) and each condition while it holds (the states pass). Only the base counts for the notes.
    const textIdsOf = (root: any) => {
      const out: string[] = [];
      const walk = (el: any) => {
        if (el.text || el.tag === "svg") out.push(el.id);
        for (const p of Object.values(el.pseudo ?? {}) as any[]) if (p?.id && (p.children ?? []).some((c: any) => c.text?.trim())) out.push(p.id);
        for (const k of el.children ?? []) if (k.id) walk(k);
      };
      walk(root);
      return out;
    };
    let emojiLater = false;
    const platformScan = async (scan: Iterable<string>, base = false) => {
      for (const id of scan) {
        const [own, which] = id.split("::") as [string, string | undefined];
        const nodeId = !which ? nodes.ids.get(own) : which === "placeholder" ? nodes.placeholder.get(own) : nodes.pseudo.get(id);
        if (nodeId === undefined) continue;
        let used: any[] | undefined;
        try {
          used = ((await cdp.send("CSS.getPlatformFontsForNode", { nodeId })) as any).fonts;
        } catch {
          continue;
        }
        for (const f of used ?? []) {
          if (f.isCustomFont || !(f.glyphCount > 0)) continue;
          if (base) fallback.set(f.familyName, (fallback.get(f.familyName) ?? 0) + f.glyphCount);
          if (f.familyName === EMOJI_FACE.family) { emojiLater = true; continue; }
          const k = f.postScriptName || f.familyName;
          const e = sysUsed.get(k);
          if (e) e.glyphs += f.glyphCount;
          else sysUsed.set(k, { family: f.familyName, ps: f.postScriptName ?? "", glyphs: f.glyphCount });
        }
      }
    };
    await platformScan(textIdsOf(built.root), true);
    const emojiGlyphs = fallback.get(EMOJI_FACE.family) ?? 0;
    fallback.delete(EMOJI_FACE.family);
    if (emojiGlyphs) built.notes.push(`emoji: ${emojiGlyphs} glyphs drawn in ${EMOJI_FACE.family} (listed in fonts)`);
    for (const [family, n] of fallback) built.notes.push(`system font drew ${n} glyphs: ${family}`);
    const tokens = (await page.evaluate((c) => (window as any).__h2f.tokens(c), tokenCands)) as Record<string, string>;
    const isFrame = (await page.evaluate((s) => (window as any).__h2f.frame(s), built.root.style)) as boolean;
    const goWidth = async (w: number) => {
      await page.setViewportSize({ width: w, height: VH });
      await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [w, isFrame] as const);
      await page.evaluate("window.__h2f.settle()");
    };
    // (M4) a whitespace run another range draws (between children that are blocks here and inline there) is kept in
    // the base tree: each other range's width is visited first, and the tree built again when one turned up
    let wideWs = 0;
    if (rangeList.length > 1) {
      for (const r of rangeList) {
        if (r.base) continue;
        await goWidth(r.at);
        wideWs += (await page.evaluate("window.__h2f.scanWs()")) as number;
      }
      await goWidth(VW);
      await page.evaluate("window.__h2s.still()");
      if (wideWs) built = await buildTree(raw);
    }
    // (v2.5) the top layer at rest: "layer": n, n its place in Chrome's top layer (1 = the first opened)
    const topLayer = async () => {
      const byNode = new Map([...nodes.ids].map(([id, n]) => [n, id] as const));
      const out = new Map<string, number>();
      try {
        const { nodeIds } = (await cdp.send("DOM.getTopLayerElements")) as any;
        (nodeIds ?? []).forEach((n: number) => { const id = byNode.get(n); if (id) out.set(id, out.size + 1); });
      } catch { /* none */ }
      return out;
    };
    // (v2.5) media whose pixels no file of the page holds: a shot of its box (the rest of the page hidden) as a data: URL,
    // which the pictures pass below keeps as a picture. A range shoots it again only where its box has another size.
    const shotSize = new Map<string, string>();
    {
      const want: any[] = [];
      const find = (el: any) => { if (el.__shot) want.push(el); for (const k of el.children ?? []) if (k.id) find(k); };
      find(built.root);
      for (const el of want) {
        const slot = el.__shot as string;
        delete el.__shot;
        let url: string | null = null;
        try {
          const r = (await page.evaluate((i) => (window as any).__h2f.shotPrep(i), el.id)) as { x: number; y: number; width: number; height: number } | null;
          if (r && r.width >= 1 && r.height >= 1) {
            const { data } = (await cdp.send("Page.captureScreenshot", { format: "png", clip: { ...r, scale: 1 }, captureBeyondViewport: true })) as any;
            url = `data:image/png;base64,${data}`;
            shotSize.set(el.id, `${Math.round(r.width)}x${Math.round(r.height)}`);
          }
        } finally {
          await page.evaluate("window.__h2f.shotDone()");
        }
        if (url) el.attrs[slot] = url;
        else built.notes.push(`${el.id}: a ${el.tag} with no box to shoot (no picture)`);
      }
    }
    // (v2.5) a control's parts an author rule targets, at rest
    if (nodes.parts.size) {
      const put = async (el: any) => {
        const list = nodes.parts.get(el.id);
        if (list) { const parts = await readParts(cdp as any, page, el.id, list); if (Object.keys(parts).length) el.parts = parts; }
        for (const k of el.children ?? []) if (k.id) await put(k);
      };
      await put(built.root);
    }
    {
      const layers = await topLayer();
      const put = (el: any) => { const n = layers.get(el.id); if (n) el.layer = n; for (const k of el.children ?? []) if (k.id) put(k); };
      if (layers.size) put(built.root);
    }
    const index = indexTree(built.root);
    mark("fonts");

    // the cascade check: each winner against what Chrome computed
    let check: ResolveResult["check"];
    if (opts.check) {
      const styles: Record<string, Record<string, string>> = {};
      for (const [id, n] of index) if (!id.includes("::")) styles[id] = n.style;
      check = (await page.evaluate((s) => (window as any).__h2f.cascadeCheck(s), styles)) as any;
      mark("check");
    }

    // media ranges: the page resolved once per width range; each element keeps what differs from the base range
    let ranges: ResolveResult["ranges"];
    if (opts.ranges && !only) {
      const bp = bp0!;
      const list = rangeList;
      for (const r of list) {
        if (r.base) continue;
        await page.setViewportSize({ width: r.at, height: VH });
        await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [r.at, isFrame] as const);
        await page.evaluate("window.__h2f.settle()");
        // (v2.5) a <picture> or srcset img takes its candidate for the new width at a later frame: wait until every img's
        // choice holds (2 s at most), then settle again for its pixels
        {
          const sig = async () => (await page.evaluate("[...document.images].map((i) => i.currentSrc + ' ' + i.complete).join('|')")) as string;
          let prev = "", now = await sig();
          for (let k = 0; k < 40 && now !== prev; k++) { await page.waitForTimeout(50); prev = now; now = await sig(); }
          await page.evaluate("window.__h2f.settle()");
        }
        const builtAt = await buildTree(await matched(), { allText: true });
        const at = indexTree(builtAt.root);
        await platformScan(textIdsOf(builtAt.root));
        for (const [id, node] of index) {
          const other = at.get(id);
          if (!other) {
            // a pseudo-element this range does not generate (display: none, content none) while its owner is there: as
            // the states pass writes one a condition removes, content none
            const m = /^(.*)::(before|after|marker|backdrop)$/.exec(id);
            if (m && at.has(m[1]!) && node.style?.content !== "none") node.ranges.push({ min: r.min, max: r.max, style: { content: "none" } });
            continue;
          }
          const entry: any = { min: r.min, max: r.max, style: diffStyle(node.style, other.style) };
          if (opts.rangeText !== false) {
            const t = node.text ? diffText(node.text, other.textAll) : (other.text ?? null);
            if (t) entry.text = t;
          }
          // (v2.2) an svg drawn otherwise in this range: its whole markup
          if (node.tag === "svg" && typeof other.svg === "string" && other.svg !== node.svg) entry.svg = other.svg;
          // (v2.5) an img drawing another candidate in this range (<source media>, srcset, sizes): its src and natural
          if (node.tag === "img" && typeof other.attrs?.src === "string" && other.attrs.src !== node.attrs?.src) {
            entry.attrs = { src: other.attrs.src };
            if (other.natural) entry.natural = other.natural;
          }
          // (v2.5) media shot at the base (an iframe, ...) shot again at this width: its picture where it differs
          if (other.__shot) {
            const slot = other.__shot as string;
            try {
              const b = (await page.evaluate((i) => (window as any).__h2f.shotPrep(i), id)) as { x: number; y: number; width: number; height: number } | null;
              if (b && b.width >= 1 && b.height >= 1 && `${Math.round(b.width)}x${Math.round(b.height)}` !== shotSize.get(id)) {
                const { data } = (await cdp.send("Page.captureScreenshot", { format: "png", clip: { ...b, scale: 1 }, captureBeyondViewport: true })) as any;
                const url = `data:image/png;base64,${data}`;
                if (url !== node.attrs?.[slot]) entry.attrs = { ...(entry.attrs ?? {}), [slot]: url };
              }
            } finally {
              await page.evaluate("window.__h2f.shotDone()");
            }
          }
          if (Object.keys(entry.style).length || entry.text || entry.svg || entry.attrs) node.ranges.push(entry);
        }
        // (v2) a ::before/::after only this range brings: listed with base content none, the range entry sets the rest
        for (const [pid, other] of at) {
          if (index.has(pid) || !/::(before|after)$/.test(pid)) continue;
          const [oid, which] = pid.split("::") as [string, string];
          const owner = index.get(oid);
          if (!owner) continue;
          const p: any = { id: pid, tag: `::${which}`, name: null, attrs: {}, style: { content: "none" }, children: [], states: {}, ranges: [] };
          owner.pseudo = { ...(owner.pseudo ?? {}), [which]: p };
          index.set(pid, p);
          const entry: any = { min: r.min, max: r.max, style: diffStyle(p.style, other.style) };
          if (opts.rangeText !== false && other.text) entry.text = other.text;
          p.ranges.push(entry);
        }
      }
      if (list.length > 1) {
        await page.setViewportSize({ width: VW, height: VH });
        await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [VW, isFrame] as const);
      }
      let withRanges = 0;
      for (const n of index.values()) if (n.ranges.length) withRanges++;
      ranges = { ...bp, list, elementsWithRanges: withRanges };
      mark("ranges");
    }

    let openerProbe: OpenerProbe | undefined;
    let declared: { openers: Record<string, string[]>; closers: Record<string, string[]> } | undefined;
    if (opts.states && !only && opts.scriptsOff) {
      declared = await page.evaluate("window.__h2s.staticOpeners()");
    } else if (opts.states && !only && ((await page.evaluate("document.querySelectorAll('details, dialog, [popover]').length")) as number) > 0) {
      openerProbe = await runOpeners();
      built.notes.push(...openerProbe.notes);
      await page.evaluate((k) => { (window as any).__h2s.dialogKinds = k; }, openerProbe.dialogKinds);
      mark("openers");
    }
    // (v2) states, the dark scheme, motion
    const sctx: StatesCtx = { topLayer, readParts: (id, list) => readParts(cdp as any, page, id, list), page, cdp, index, root: built.root, nodes, matchedFor, platform: (scan) => platformScan(scan), noDark: !!host?.darkSource, frozen: !!opts.freeze, scriptsOff: opts.scriptsOff };
    let st: Awaited<ReturnType<typeof resolveStates>> | undefined;
    let motion: Motion[] = [];
    if (opts.states && !only) {
      const others = rangeList.filter((r) => !r.base);
      st = await resolveStates(sctx, { ranges: others, setWidth: goWidth });
      if (others.length) {
        await goWidth(VW);
        await page.evaluate("window.__h2s.still()");
      }
      motion = opts.pageOnly ? [] : await detectMotion(sctx, st.conds, parked, others.length ? { ranges: others, setWidth: goWidth, base: VW, widths: opts.widths } : undefined);
      for (const u of st.plan.unsupported) built.notes.push(`state selector not handled: ${u}`);
      if (st.plan.widthRules && !others.length) built.notes.push(`${st.plan.widthRules} state selectors inside width media not in force at the base width (ranges not resolved: no range × state entries)`);
      mark("states");
    }
    const kf = (await page.evaluate("window.__h2s.keyframes()")) as { keyframes: Record<string, any[]>; rename: Array<{ id: string; from: string; to: string }> };
    for (const r of kf.rename) {
      const n = index.get(r.id);
      const v = n?.style?.["animation-name"];
      if (typeof v === "string") n.style["animation-name"] = v.split(",").map((s: string) => (s.trim() === r.from ? r.to : s.trim())).join(", ");
      else built.notes.push(`keyframes ${r.to}: ${r.id} takes ${r.from} from an ancestor's or a state's animation-name; not renamed`);
    }

    const rangeOnly = new Set<string>();
    let frames = 0;
    const widthTransitions: Record<number, number> = {};
    let oracleLinked: { linked: number; bytes: number } | null = null;
    const measure = async (w: number) => {
      const boxes = (await page.evaluate("window.__h2f.boxes()")) as Record<string, number[]>;
      // pseudo-elements are re-created when a width (or a state) changes their style: their node ids read afresh
      await refreshNodes();
      for (const [pid, nodeId] of nodes.pseudo) {
        // a pseudo-element whose content only a media range gives has no page.json element: no box, a note
        if (!index.has(pid)) {
          rangeOnly.add(`${pid}@${w}`);
          continue;
        }
        try {
          const { model } = (await cdp.send("DOM.getBoxModel", { nodeId })) as any;
          const q: number[] = model.border;
          const xs = [q[0]!, q[2]!, q[4]!, q[6]!], ys = [q[1]!, q[3]!, q[5]!, q[7]!];
          const x = Math.min(...xs), y = Math.min(...ys);
          boxes[pid] = [x, y, Math.max(...xs) - x, Math.max(...ys) - y].map((v) => Math.round(v * 10000) / 10000);
        } catch {
          /* no box */
        }
      }
      return boxes;
    };
    const shot = (w: number, name: string) => page.screenshot({ path: join(opts.out, `shot.chrome.${name}.png`), clip: { x: 0, y: 0, width: w, height: VH }, timeout: 180000 });
    // (perf) a state or motion frame: pseudo boxes by backend node id (stable across snapshots), not a fresh
    // DOM.getDocument, which ships every text node (megabytes of font data in some heads) each time
    const backend = new Map<string, number>();
    const walkBackend = (n: any) => {
      const a: string[] = n.attributes ?? [];
      const k = a.indexOf("data-h2f-id");
      if (k >= 0 && k % 2 === 0) backend.set(a[k + 1]!, n.backendNodeId);
      for (const c of n.children ?? []) walkBackend(c);
      if (n.contentDocument) walkBackend(n.contentDocument);
    };
    let pseudoOwners: string[] | null = null;
    const measureFrame = async () => {
      const boxes = (await page.evaluate("window.__h2f.boxes()")) as Record<string, number[]>;
      if (!backend.size) walkBackend(docRoot);
      pseudoOwners ??= [...new Set([...index.keys()].filter((k) => /::(before|after|backdrop|marker)$/.test(k)).map((k) => k.split("::")[0]!))];
      for (const id of pseudoOwners) {
        const backendNodeId = backend.get(id);
        if (backendNodeId === undefined) continue;
        const { node } = (await cdp.send("DOM.describeNode", { backendNodeId, depth: 1 })) as any;
        for (const pe of node.pseudoElements ?? []) {
          const pid = `${id}::${pe.pseudoType}`;
          if (!["before", "after", "backdrop", "marker"].includes(pe.pseudoType) || !index.has(pid)) continue;
          try {
            const { model } = (await cdp.send("DOM.getBoxModel", { backendNodeId: pe.backendNodeId })) as any;
            const q: number[] = model.border;
            const xs = [q[0]!, q[2]!, q[4]!, q[6]!], ys = [q[1]!, q[3]!, q[5]!, q[7]!];
            const x = Math.min(...xs), y = Math.min(...ys);
            boxes[pid] = [x, y, Math.max(...xs) - x, Math.max(...ys) - y].map((v) => Math.round(v * 10000) / 10000);
          } catch {
            /* no box */
          }
        }
      }
      return boxes;
    };
    const writeFrame = async (w: number, name: string) => {
      beat(`frame ${name}: boxes`);
      writeFileSync(join(opts.out, `boxes.chrome.${name}.json`), JSON.stringify({ width: w, height: VH, boxes: await measureFrame() }) + "\n");
      await shot(w, name);
      frames++;
    };
    const writeBoxes = async (w: number) => {
      await page.setViewportSize({ width: w, height: VH });
      const finished = (await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [w, isFrame] as const)) as number;
      if (finished) widthTransitions[w] = finished;
      await page.evaluate("window.__h2f.settle()");
      const boxes = await measure(w);
      writeFileSync(join(opts.out, `boxes.chrome.${w}.json`), JSON.stringify({ width: w, height: VH, boxes }) + "\n");
      const probe = probeWanted(w);
      if (probe) await probeText(page, cdp, probe, `original ${probe}@${w}`);
      if (opts.computedDir) {
        const dir = join(opts.computedDir, opts.pageId ?? pageIdOf(htmlPath));
        mkdirSync(dir, { recursive: true });
        writeFileSync(join(dir, `computed.${w}.json`), JSON.stringify(await page.evaluate("window.__h2f.computedSnapshot()")));
      }
      await shot(w, String(w));
      if (!st) return;
      // (v2) the oracle per state: the page in that condition, transitions finished
      for (const key of Object.keys(st.stateIndex)) {
        const cond = st.conds.get(key)!;
        beat(`frame ${w}@${key}: apply`);
        await apply(sctx, cond);
        beat(`frame ${w}@${key}: still`);
        await still(sctx);
        beat(`frame ${w}@${key}: settle`);
        await page.evaluate("window.__h2f.settle()");
        await writeFrame(w, `${w}@${fileKey(key)}`);
        beat(`frame ${w}@${key}: revert`);
        await revert(sctx, cond);
        beat(`frame ${w}@${key}: still after revert`);
        await still(sctx);
      }
      // and per motion frame: the change applied at t = 0, everything it started paused and sought to each time
      for (const m of motion) {
        const cond = m.cond ? st.conds.get(m.cond) : undefined;
        // the change made with the timeline held: what it starts is at time 0 when motionStart pauses it
        if (cond) {
          if (m.out) {
            await apply(sctx, cond);
            await still(sctx);
            await timeline(sctx, 0);
            await revert(sctx, cond);
          } else {
            await timeline(sctx, 0);
            await apply(sctx, cond);
          }
          await motionLag();
          await page.evaluate("window.__h2s.motionStart()");
        } else await page.evaluate((id) => (window as any).__h2s.animStart(id), m.anim!);
        await page.evaluate("window.__h2f.settle()");
        for (let i = 0; i < PCTS.length; i++) {
          await page.evaluate((t) => (window as any).__h2s.seek(t), (m.msAt?.[w] ?? m.ms)[i]!);
          await writeFrame(w, `${w}@${fileKey(m.key)}@t${PCTS[i]}`);
        }
        await page.evaluate((c) => (window as any).__h2s.motionEnd(c), !cond);
        await timeline(sctx, 1);
        if (cond && !m.out) await revert(sctx, cond);
        await still(sctx);
      }
    };
    // a rerun into the same folder: the old frames go first (they can be hard links, below; nothing writes through one)
    if (!noOracle) {
      for (const f of readdirSync(opts.out)) if (CHROME_FRAME.test(f)) unlinkSync(join(opts.out, f));
      for (const w of opts.widths) await writeBoxes(w);
    }
    // (M5) the width sweep: the base page's boxes at every sweep width (the frame rule applied as at the oracle's
    // widths), one file keyed by width; written whole or not at all
    let sweepStats: ResolveResult["sweep"];
    if (opts.sweep?.length) {
      if (opts.sweepOnly && shapeOf(JSON.parse(readFileSync(join(opts.out, "page.json"), "utf8")).root) !== shapeOf(built.root))
        throw new Error("--sweep-only: the page's elements differ from its page.json");
      const t0 = Date.now();
      const all: Record<string, Record<string, number[]>> = {};
      for (const sw of opts.sweep) {
        await page.setViewportSize({ width: sw, height: VH });
        await page.evaluate(([ww, f]) => (window as any).__h2f.applyWidth(ww, f), [sw, isFrame] as const);
        await page.evaluate("window.__h2f.settle()");
        all[String(sw)] = await measureFrame();
      }
      writeAtomic(join(opts.out, "boxes.chrome.sweep.json"), JSON.stringify({ widths: opts.sweep, height: VH, boxes: all }) + "\n");
      sweepStats = { widths: opts.sweep.length, ms: Date.now() - t0 };
      mark("sweep");
    }
    // (M4) frames with the same bytes share one file (hard links): a state below the 844-px clip draws the base
    // picture, a colour change moves no box. A Tailwind landing page wrote 16k frames, 15k of them copies (2.1 of 2.3 GB)
    if (st && !noOracle) oracleLinked = linkSameFrames(opts.out);
    mark("oracle");

    // the faces Chrome loaded, after every width drew: each loaded face's @font-face rule, and the file its address served
    // (M4) and the faces loaded when the base page was built: a data: face can be unloaded again by the end of the
    // states pass (Kufi4 on the print frames, 32 elements in it, with M3's code too), yet the base page drew with it
    const usedLate = (await page.evaluate("window.__h2f.fontsUsed()")) as Array<{ family: string; weight: string; style: string; stretch: string }>;
    const used = [...usedEarly, ...usedLate].filter((u, i, all) => all.findIndex((v) => v.family === u.family && v.weight === u.weight && v.style === u.style && v.stretch === u.stretch) === i);
    const rules = (await page.evaluate("window.__h2f.fontFaceRules()")) as Array<{ family: string; weight: string; style: string; stretch: string; url: string | null; urls?: string[] }>;
    // (M4) the address Chrome took: the first of src's that was served (or kept from a data: URL)
    for (const r of rules) { const hit = r.urls?.find((u) => served.has(u)); if (hit) r.url = hit; }
    const normalStretch = (s: string) => (s === "" || s === "normal" || s === "100%" ? "normal" : s);
    const fonts: Face[] = [];
    const seen = new Set<string>();
    const add = (f: Face) => {
      const key = `${f.family}|${f.weight}|${f.style}|${f.stretch ?? ""}|${f.file}`;
      if (!seen.has(key)) {
        seen.add(key);
        fonts.push(f);
      }
    };
    // (v2) a face whose src is a data: URL (the looks studies embed theirs): kept as a file like a served one
    const loaded = (r: { family: string; weight: string; style: string; stretch: string }) =>
      used.some((u) => r.family.toLowerCase() === u.family.toLowerCase() && r.style === u.style && r.weight === u.weight && normalStretch(r.stretch) === normalStretch(u.stretch));
    for (const r of rules) {
      if (!r.url?.startsWith("data:") || served.has(r.url) || !loaded(r)) continue;
      const m = /^data:([^,]*?)(;base64)?,(.*)$/s.exec(r.url);
      if (!m) continue;
      const bytes = m[2] ? Buffer.from(m[3]!, "base64") : Buffer.from(decodeURIComponent(m[3]!), "latin1");
      const kept = keptFont(fontsDir, bytes, `data-${r.family}-${r.weight}-${r.style}`);
      if (kept) served.set(r.url, kept);
      else built.notes.push(`data: font could not be converted to TrueType/OpenType: ${r.family} ${r.weight} ${r.style}`);
    }
    for (const u of used) {
      const hits = rules.filter((r) => r.url && served.has(r.url) && r.family.toLowerCase() === u.family.toLowerCase() && r.style === u.style && r.weight === u.weight && normalStretch(r.stretch) === normalStretch(u.stretch));
      if (!hits.length) {
        built.notes.push(`font loaded but no file served for it: ${u.family} ${u.weight} ${u.style}`);
        continue;
      }
      for (const r of hits) {
        const face: Face = { family: r.family, file: served.get(r.url!)!, weight: weightOf(r.weight), style: r.style || "normal" };
        // a face cut for one width (Google's Archivo condensed …): its font-stretch, so the file can be told apart
        if (normalStretch(r.stretch) !== "normal") face.stretch = r.stretch;
        add(face);
      }
    }
    if (emojiGlyphs || emojiLater) add(EMOJI_FACE);
    // (v2.1) the system faces Chrome drew the base page's text in, by PostScript name to their file under
    // /System/Library/Fonts (or /Library/Fonts). A reader that takes a collection's first face draws another face for
    // one further in: noted.
    if (sysUsed.size) {
      const idx = systemFaces();
      for (const u of sysUsed.values()) {
        const f = idx.get(u.ps);
        if (!f) {
          built.notes.push(`system face with no file in the system font folders: ${u.family} ${u.ps}`);
          continue;
        }
        // (v2.2) a face past the first in a collection: extracted once to <fonts>/sys/<PostScriptName>.ttf, its
        // collection and index kept beside it (provenance); face 0 stays the collection
        let face = { family: u.family, file: f.file, weight: f.weight, style: f.style } as Face & { collection?: string; index?: number };
        if (f.index > 0) {
          const one = extractFace(fontsDir, f);
          if (one) face = { ...face, file: one, collection: f.file, index: f.index };
          else built.notes.push(`system face ${u.ps} (face ${f.index} of ${basename(f.file)}) could not be extracted`);
        }
        add(face);
      }
    }
    if (rangeOnly.size) built.notes.push(`pseudo-element only in a media range (not in page.json, no box): ${[...rangeOnly].join(", ")}`);
    for (const n of routeNotes) built.notes.push(n);
    if (blocked.size) built.notes.push(`blocked requests to ${[...blocked].sort().join(", ")}`);

    if (st && !noOracle) {
      const oracle = { widths: opts.widths, states: Object.keys(st.stateIndex), motion: motion.map((m) => ({ key: m.key, kind: m.kind, ...(m.name ? { name: m.name } : {}), ms: m.ms, ...(m.msAt ? { msAt: m.msAt } : {}) })) };
      writeFileSync(join(opts.out, "oracle.json"), JSON.stringify(oracle, null, 1) + "\n");
    }
    const selected = (map: Record<string, string[]>) => Object.fromEntries(Object.entries(map).filter(([k]) => k in st!.stateIndex));
    const staticLinks = declared && Object.keys(st!.stateIndex).some(k => /:(?:not\(:)?(?:open|modal|popover-open)\)?$/.test(k))
      ? { openers: selected(declared.openers), closers: selected(declared.closers) } : {};
    const pageJson = {
      ...staticLinks,
      format: "h2f.page/2",
      source: htmlPath,
      sourceBytes,
      viewport: { width: VW, height: VH },
      frame: isFrame ? built.root.id : null,
      fonts,
      pictures: undefined as Record<string, { width: number | null; height: number | null; ratio: number | null }> | undefined,
      tokens,
      stateIndex: st?.stateIndex ?? {},
      keyframes: kf.keyframes,
      root: built.root,
    };
    // (M5, FORMAT v2.4) every image a picture: an img's src and the url() images in style values (base, ranges, states,
    // pseudo-elements, keyframes, tokens), from a file of the site, the net cache or a data: URL, kept in picsDir under
    // its content's hash. One that is none of these (missing, not an image) is left out, with a note.
    if (!opts.upgrade && !opts.sweepOnly && !opts.bytesOnly) {
      const picOf = new Map<string, string | null>();
      const brokenSrc = new Set((settled.broken ?? []).filter((s: unknown) => typeof s === "string"));
      const netBody = (href: string) => {
        netIndex ??= existsSync(netIndexFile) ? JSON.parse(readFileSync(netIndexFile, "utf8")) : {};
        const have = netIndex![href];
        return have && have.status < 400 && existsSync(join(netDir, have.file)) ? { body: readFileSync(join(netDir, have.file)), type: have.type } : null;
      };
      const pictureFor = (raw: string): string | null => {
        const s = raw.trim();
        if (picOf.has(s)) return picOf.get(s)!;
        let bytes: Buffer | null = null, hint = "", why = "";
        try {
          const d = /^data:([^,]*),(.*)$/is.exec(s);
          if (d) {
            const meta = d[1]!.toLowerCase();
            bytes = /;base64$/.test(meta) ? Buffer.from(percentBytes(d[2]!).toString("latin1").replace(/\s+/g, ""), "base64") : percentBytes(d[2]!);
            hint = IMAGE_TYPE_EXT[meta.split(";")[0]!.trim()] ?? "";
          } else if (/^data:/i.test(s)) why = "a data: URL with no comma";
          else {
            const u = new URL(s, `${ORIGIN}${pagePath}`);
            if (u.origin === ORIGIN && u.pathname.startsWith(NET_PATH)) {
              const rest = u.pathname.slice(NET_PATH.length), k = rest.indexOf("/");
              const hit = netBody(`${rest.slice(0, k)}://${rest.slice(k + 1)}${u.search}`);
              if (hit) { bytes = hit.body; hint = extname(u.pathname) || IMAGE_TYPE_EXT[hit.type.split(";")[0]!.trim()] || ""; } else why = "not in net/";
            } else if (u.origin === ORIGIN) {
              const hostHit = host?.routes?.[u.pathname + u.search];
              const file = hostHit && existsSync(hostHit) ? hostHit : join(siteRoot, decodeURIComponent(u.pathname));
              if (file === hostHit || (isWithinSiteRoot(siteRoot, file) && statSync(file).isFile())) { bytes = readFileSync(file); hint = extname(file); }
              else why = "not a file of the site";
            } else if (/^https?:$/.test(u.protocol)) {
              const hit = netBody(u.href);
              if (hit) { bytes = hit.body; hint = extname(u.pathname) || IMAGE_TYPE_EXT[hit.type.split(";")[0]!.trim()] || ""; } else why = "another host's, not in net/";
            } else why = `a ${u.protocol} address`;
          }
        } catch (e) { why = String(e).slice(0, 100); }
        let out: string | null = null;
        if (bytes && !opts.picsDir) why = "no picsDir";
        else if (bytes) {
          let ext = pictureExt(bytes, hint);
          let body = bytes;
          if (!ext) why = "not a png, jpg, gif, webp or svg image (nor avif, bmp, ico, tiff, heic to turn into png)";
          else if (PNG_FIRST.has(ext)) {
            const png = asPng(bytes, ext);
            if (png) { body = png; ext = ".png"; }
            else { why = `a ${ext.slice(1)} image sips could not turn into png`; ext = null; }
          }
          if (ext) {
            const id = "h2f-" + createHash("sha1").update(bytes).digest("hex").slice(0, 16);
            const dest = join(opts.picsDir!, id + ext);
            if (!existsSync(dest)) {
              mkdirSync(opts.picsDir!, { recursive: true });
              const tmp = `${dest}.${process.pid}.tmp`;
              writeFileSync(tmp, body);
              renameSync(tmp, dest);
            }
            out = `picture:${id}`;
          }
        }
        if (!out) built.notes.push(`image left out (${why}): ${s.length > 100 ? s.slice(0, 97) + "..." : s}`);
        picOf.set(s, out);
        return out;
      };
      const inStyle = (o: Record<string, unknown>) => {
        for (const [k, v] of Object.entries(o)) if (typeof v === "string" && /url\(/i.test(v)) o[k] = mapUrls(v, pictureFor);
      };
      const walk = (x: any): void => {
        if (Array.isArray(x)) { for (const y of x) walk(y); return; }
        if (!x || typeof x !== "object") return;
        if (typeof x.tag === "string" && x.attrs && typeof x.attrs.src === "string" && !x.attrs.src.startsWith("picture:") &&
            (x.tag === "img" || (x.tag === "input" && String(x.attrs.type ?? "").toLowerCase() === "image"))) {
          // an image Chrome could not draw (a tiff, a 404) is not drawn here either
          const drawn = !brokenSrc.has(x.attrs.src);
          if (!drawn) built.notes.push(`image left out (broken in Chrome): ${x.attrs.src.slice(0, 100)}`);
          const p = drawn && x.attrs.src.trim() ? pictureFor(x.attrs.src) : null;
          if (p) x.attrs.src = p;
          else delete x.attrs.src;
        }
        // (v2.5) a range's own picture (attrs that change with the width)
        for (const r of Array.isArray(x.ranges) ? x.ranges : []) {
          if (!r || typeof r !== "object" || !r.attrs) continue;
          for (const [k, v] of Object.entries(r.attrs)) {
            if (typeof v !== "string" || v.startsWith("picture:")) continue;
            const p = v.trim() ? pictureFor(v) : null;
            const b = x.attrs?.[k];
            const base = typeof b === "string" ? (b.startsWith("picture:") ? b : b.trim() ? pictureFor(b) : null) : null;
            // the same picture as at the base: nothing changes there
            if (p && p !== base) r.attrs[k] = p;
            else delete r.attrs[k];
          }
          if (!Object.keys(r.attrs).length) { delete r.attrs; delete r.natural; }
        }
        if (Array.isArray(x.ranges)) x.ranges = x.ranges.filter((r: any) => Object.keys(r.style ?? {}).length || r.text || r.svg || r.attrs || r.states);
        // (v2.5) media pictures: a video's poster; a canvas's, iframe's, embed's or object's src
        if (typeof x.tag === "string" && x.attrs) {
          const slot = x.tag === "video" ? "poster" : ["canvas", "iframe", "embed", "object"].includes(x.tag) ? "src" : null;
          const v = slot ? x.attrs[slot] : undefined;
          if (slot && typeof v === "string" && !v.startsWith("picture:")) {
            const p = v.trim() ? pictureFor(v) : null;
            if (p) x.attrs[slot] = p;
            else delete x.attrs[slot];
          }
        }
        for (const [k, v] of Object.entries(x)) {
          if (k === "style" && v && typeof v === "object" && !Array.isArray(v)) inStyle(v as Record<string, unknown>);
          else if (k !== "text" && k !== "attrs") walk(v);
        }
      };
      walk(pageJson.root);
      walk(pageJson.keyframes);
      if (pageJson.tokens && typeof pageJson.tokens === "object") inStyle(pageJson.tokens as Record<string, unknown>);
      // (M5, FORMAT v2.4 natural sizes) each picture's natural size at density 1, measured by Chrome from its file; an
      // svg's width and height only where it gives them in px, and its viewBox ratio. Each img's natural (Chrome's, after
      // srcset density) takes the picture's nulls and ratio for an svg; an img with no picture has none.
      const ids = [...new Set([...JSON.stringify([pageJson.root, pageJson.keyframes, pageJson.tokens]).matchAll(/picture:([0-9A-Za-z_-]+)/g)].map((m) => m[1]!))].sort();
      if (ids.length) {
        const sizes = (await page.evaluate((list) => (window as any).__h2f.pictureSizes(list), ids.map((id) => ({ id, url: `${ORIGIN}/__h2f/picid/${id}` })))) as Record<string, { width: number; height: number } | null>;
        const pictures: NonNullable<typeof pageJson.pictures> = {};
        const svgOf = new Map<string, ReturnType<typeof svgNatural>>();
        for (const id of ids) {
          const s = sizes[id];
          const f = picFileOf(id);
          if (!s) built.notes.push(`picture ${id}: ${f ? "Chrome could not load it" : "no file"} for its natural size`);
          let width = s?.width || null, height = s?.height || null;
          let ratio = width && height ? Math.round((width / height) * 1e4) / 1e4 : null;
          if (f && extname(f).toLowerCase() === ".svg") {
            const n = svgNatural(readFileSync(f, "utf8"));
            svgOf.set(id, n);
            if (!n.hasW) width = null;
            if (!n.hasH) height = null;
            ratio = n.ratio ?? ratio;
          }
          pictures[id] = { width, height, ratio };
        }
        pageJson.pictures = pictures;
        const fix = (x: any): void => {
          if (!x || typeof x !== "object") return;
          if (Array.isArray(x)) { for (const y of x) fix(y); return; }
          if (x.tag === "img" && "natural" in x) {
            const id = typeof x.attrs?.src === "string" && x.attrs.src.startsWith("picture:") ? x.attrs.src.slice(8) : null;
            if (!id) delete x.natural;
            else if (svgOf.has(id)) x.natural = { ...pictures[id]! };
          }
          // (v2.5) a range's own img picture: natural as the base's (an svg's from its file)
          if (x.tag === "img") for (const r of x.ranges ?? []) {
            const rid = typeof r.attrs?.src === "string" && r.attrs.src.startsWith("picture:") ? r.attrs.src.slice(8) : null;
            if (!rid) delete r.natural;
            else if (svgOf.has(rid)) r.natural = { ...pictures[rid]! };
          }
          // (v2.5) a video's poster has its natural size, as an img's picture does
          if (x.tag === "video" && typeof x.attrs?.poster === "string" && x.attrs.poster.startsWith("picture:")) {
            const pic = pictures[x.attrs.poster.slice(8)];
            if (pic) x.natural = { ...pic };
          }
          for (const k of x.children ?? []) fix(k);
        };
        fix(pageJson.root);
      } else {
        const strip = (x: any): void => { if (!x || typeof x !== "object") return; if (x.tag === "img") delete x.natural; for (const k of x.children ?? []) strip(k); };
        strip(pageJson.root);
      }
    }
    let upgrade: ResolveResult["upgrade"];
    let upgradeDrift: ReturnType<typeof mergeV21>["drift"] | undefined;
    if (opts.upgrade) {
      const pj = join(opts.out, "page.json");
      const merged = mergeV21(JSON.parse(readFileSync(pj, "utf8")), pageJson);
      writeAtomic(pj, JSON.stringify(withSourceBytes(merged.page, sourceBytes), null, 1) + "\n");
      upgrade = merged.stats;
      if (merged.drift.length) upgradeDrift = merged.drift;
    } else if (opts.sweepOnly || opts.bytesOnly) {
      // (M5) sourceBytes merged into the page.json resolved before, nothing else in it changed
      const pj = join(opts.out, "page.json");
      const before = JSON.parse(readFileSync(pj, "utf8"));
      if (shapeOf(before.root) !== shapeOf(built.root)) throw new Error(`${opts.sweepOnly ? "--sweep-only" : "--bytes-only"}: the page's elements differ from its page.json`);
      writeAtomic(pj, JSON.stringify(withSourceBytes(before, sourceBytes), null, 1) + "\n");
    } else if (opts.pageOnly) {
      // (M5) the oracle stays, so the page must be the one it was drawn from: the same elements, the same state keys
      const before = JSON.parse(readFileSync(join(opts.out, "page.json"), "utf8"));
      if (shapeOf(before.root) !== shapeOf(built.root)) throw new Error("--page-only: the page's elements differ from its page.json");
      const oj = join(opts.out, "oracle.json");
      const had = existsSync(oj) ? (JSON.parse(readFileSync(oj, "utf8")).states as string[]) : Object.keys(before.stateIndex ?? {});
      const now = Object.keys(pageJson.stateIndex);
      if ([...had].sort().join("\n") !== [...now].sort().join("\n")) throw new Error(`--page-only: state keys differ from the oracle's (${had.length} then, ${now.length} now)`);
      writeAtomic(join(opts.out, "page.json"), JSON.stringify(pageJson, null, 1) + "\n");
    } else writeAtomic(join(opts.out, "page.json"), JSON.stringify(pageJson, null, 1) + "\n");
    // (v2.5, G1) each open state's openers (the ids whose click gives it from rest; states the page has only), beside
    // page.json until FORMAT has the key
    if (st && !only) writeAtomic(join(opts.out, "openers.json"), JSON.stringify({ openers: Object.fromEntries(Object.entries(openerProbe?.openers ?? {}).filter(([k]) => k in st!.stateIndex)), ...(openerProbe?.closers ? { closers: Object.fromEntries(Object.entries(openerProbe.closers).filter(([k]) => k in st!.stateIndex)) } : {}), ...staticLinks, dialogKinds: openerProbe?.dialogKinds ?? {}, stats: openerProbe?.stats ?? null, notes: openerProbe?.notes ?? [], sig: openerProbe?.sig ?? null }, null, 1) + "\n");

    if (opts.picsDir && !noOracle) {
      const pics = new Set<string>();
      picturesOf(built.root, pics);
      mkdirSync(opts.picsDir, { recursive: true });
      for (const id of pics) {
        const file = pictureFile(id);
        if (!file) continue;
        const dest = join(opts.picsDir, `${id}${extname(file)}`);
        if (!existsSync(dest)) copyFileSync(file, dest);
      }
    }
    mark("write");
    if (check && check.mismatch.length > 300) check.mismatch = check.mismatch.slice(0, 300);
    return {
      pageId: opts.pageId ?? pageIdOf(htmlPath), elements: ids.size, fonts: fonts.length, notes: built.notes, broken: settled.broken,
      ms: Date.now() - t0, ranges, check, timing,
      ...(opts.net ? { net: netUse } : {}),
      ...(opts.freeze ? { idle } : {}),
      ...(openerProbe ? { openers: openerProbe.stats } : {}),
      ...(wideWs ? { wideWs } : {}),
      ...(Object.keys(widthTransitions).length ? { widthTransitions } : {}),
      ...(upgrade ? { upgrade } : {}),
      ...(upgradeDrift ? { upgradeDrift } : {}),
      ...(sweepStats ? { sweep: sweepStats } : {}),
      sourceBytes,
      ...(st ? { states: { stats: st.stats, keys: Object.keys(st.stateIndex).length, motion: motion.length, frames, ...(oracleLinked ? { linked: oracleLinked.linked, linkedBytes: oracleLinked.bytes } : {}), unsupported: st.plan.unsupported, widthRules: st.plan.widthRules } } : {}),
    };
  } catch (e) {
    if (timedOut) throw new Error(`page timeout after ${limitS} s (its browser context closed) at "${progress.step}"`);
    throw e;
  } finally {
    if (deadline) clearTimeout(deadline);
    await context.close().catch(() => {});
  }
}
