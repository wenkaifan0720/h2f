/**
 * One-time recorder (not run by the reader): which face Chrome's macOS system fallback draws a character with, when no
 * family of the list has it. For each base (the primary face: a web face, or a system family) and each character of a
 * sweep of common blocks, one span; CDP CSS.getPlatformFontsForNode names the face that drew it. Each span has a font
 * description of its own (an unknown font feature set to its index), so no span reuses a face that the fallback gave
 * another (Chrome tries those first, within one font description). Writes the raw answers
 * as JSON (argv[2]); scripts/fallback-table.ts turns them into src/sysfallback.json.
 *   bun scripts/fallback-probe.ts <out.json> <base>...
 * A base is web:<face.ttf> or sys:<family>, with @<weight>, @italic or @<weight>italic after it for a weight or style
 * other than 400 normal.
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { join, basename } from "node:path";
import { tmpdir } from "node:os";

const [out, ...specs] = process.argv.slice(2);
// Extend an existing graphic sweep with characters whose HTML numeric references
// would be remapped by the HTML parser (in particular C1) and spacing glyphs.
const spacing = specs[0] === "--controls-and-spaces";
if (spacing) specs.shift();
if (!out || !specs.length) throw new Error("usage: fallback-probe.ts <out.json> <base>...");

// the sweep: graphic characters (no controls, format, spaces, marks, surrogates, unassigned) of the BMP outside the big
// ideograph and syllable blocks, those blocks sampled, and the common supplementary symbol blocks
const graphic = (cp: number) => !/[\p{Cc}\p{Cf}\p{Cn}\p{Cs}\p{Co}\p{Z}\p{M}]/u.test(String.fromCodePoint(cp));
const SAMPLED: [number, number][] = [[0x3400, 0x4dbf], [0x4e00, 0x9fff], [0xac00, 0xd7af], [0xa000, 0xa4cf], [0x20000, 0x2a6df]];
const chars: number[] = [];
for (let cp = 0x21; cp <= 0xffff; cp++) {
  const s = SAMPLED.find(([a, z]) => cp >= a && cp <= z);
  if (s ? (cp - s[0]) % 61 !== 0 && cp !== s[1] : false) continue;
  if (cp >= 0xd800 && cp <= 0xf8ff) continue;
  if (graphic(cp)) chars.push(cp);
}
chars.push(0xf8ff);
for (const [a, z] of [[0x10000, 0x1018f], [0x1d400, 0x1d7ff], [0x1f000, 0x1faff], [0x20000, 0x2a6df]] as [number, number][])
  for (let cp = a; cp <= z; cp++) { const s = SAMPLED.find(([p, q]) => cp >= p && cp <= q); if (s && (cp - s[0]) % 61 !== 0) continue; if (graphic(cp)) chars.push(cp); }
// text presentation asked for (VS15) on each Emoji_Presentation character: CoreText's text fallback (key <hex>t)
if (spacing) {
  chars.length = 0;
  for (let cp = 1; cp <= 0xffff; cp++) {
    if (/[\p{Cc}\p{Zs}]/u.test(String.fromCodePoint(cp)) && ![9, 10, 13, 32].includes(cp)) chars.push(cp);
  }
}
const textPresented = chars.filter((cp) => /\p{Emoji_Presentation}/u.test(String.fromCodePoint(cp)));

type Base = { key: string; css: string; family: string; weight: number; style: string };
const bases: Base[] = specs.map((spec) => {
  const m = /^(web|sys):(.+?)(?:@((\d+)?(italic)?))?$/.exec(spec);
  if (!m) throw new Error("bad base " + spec);
  const weight = m[4] ? Number(m[4]) : 400, style = m[5] ? "italic" : "normal";
  const key = (m[1] === "web" ? "web:" + basename(m[2]!).replace(/\.[a-z0-9]+$/i, "") : m[2]!.toLowerCase()) + (m[3] ? "@" + m[3] : "");
  if (m[1] === "sys") return { key, css: "", family: `"${m[2]}"`, weight, style };
  const data = readFileSync(m[2]!).toString("base64");
  return { key, css: `@font-face{font-family:W;src:url(data:font/ttf;base64,${data});font-weight:1 1000;font-style:normal}`, family: "W", weight, style };
});

const dir = mkdtempSync(join(process.env.TMPDIR ?? tmpdir(), "h2f-fb-"));
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const result: Record<string, Record<string, string>> = {};
const t0 = Date.now();
for (const b of bases) {
  const page = await browser.newPage({ javaScriptEnabled: false });
  const html = `<!doctype html><meta charset=utf-8><style>${b.css}body{font-family:${b.family};font-weight:${b.weight};font-style:${b.style};font-size:16px}</style><body>` +
    [...chars.map((cp) => spacing ? String.fromCodePoint(cp) : "&#" + cp + ";"), ...textPresented.map((cp) => "&#" + cp + ";&#65038;")].map((s, i) => '<span style="font-feature-settings:\'zzzz\' ' + (i + 1) + '">' + s + "</span>").join("") + "</body>";
  const file = join(dir, "p.html");
  writeFileSync(file, html);
  await page.goto("file://" + file);
  await page.evaluate("document.fonts.ready");
  const cdp = await page.context().newCDPSession(page);
  await cdp.send("DOM.enable");
  await cdp.send("CSS.enable");
  const { root } = (await cdp.send("DOM.getDocument", { depth: 0 })) as any;
  const { nodeIds } = (await cdp.send("DOM.querySelectorAll", { nodeId: root.nodeId, selector: "body > span" })) as any;
  const keys = [...chars.map((cp) => cp.toString(16)), ...textPresented.map((cp) => cp.toString(16) + "t")];
  if (nodeIds.length !== keys.length) throw new Error("spans " + nodeIds.length + " != " + keys.length);
  const got: Record<string, string> = {};
  for (let i = 0; i < nodeIds.length; i += 400) {
    const part = await Promise.all(nodeIds.slice(i, i + 400).map((id: number) => cdp.send("CSS.getPlatformFontsForNode", { nodeId: id }).then((r: any) => r.fonts, () => null)));
    part.forEach((fonts: any[] | null, k: number) => {
      const used = (fonts ?? []).filter((f) => f.glyphCount > 0);
      got[keys[i + k]!] = used.length ? used.map((f) => (f.isCustomFont ? "@web" : f.postScriptName || f.familyName)).join("+") : "-";
    });
  }
  result[b.key] = got;
  console.error(b.key, nodeIds.length, Date.now() - t0, "ms");
  await page.close();
}
await browser.close();
writeFileSync(out, JSON.stringify({ chrome: CHROME, chars: chars.length, bases: bases.map((b) => ({ key: b.key, family: b.family, weight: b.weight, style: b.style })), result }));
