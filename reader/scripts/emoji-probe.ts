/**
 * One-time check (not run by the reader): which sequences Chrome draws in Apple Color Emoji. A sweep of every
 * Emoji_Presentation character, every Emoji character with VS16 and with VS15, keycaps with and without VS16, all
 * regional indicator pairs, modifier sequences and a set of ZWJ and tag sequences, one span each (its own font
 * description), in a given family; CDP CSS.getPlatformFontsForNode names the faces that drew it.
 *   bun scripts/emoji-probe.ts <out.json> <family>...
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { writeFileSync, mkdtempSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";

const [out, ...families] = process.argv.slice(2);
const seqs: string[] = [];
const VS16 = String.fromCodePoint(0xfe0f), VS15 = String.fromCodePoint(0xfe0e), KEYCAP = String.fromCodePoint(0x20e3), ZWJ = String.fromCodePoint(0x200d);
for (let cp = 0x20; cp <= 0x1faff; cp++) {
  const ch = String.fromCodePoint(cp);
  if (!/\p{Emoji}/u.test(ch)) continue;
  if (/\p{Emoji_Presentation}/u.test(ch)) { seqs.push(ch); seqs.push(ch + VS15); }
  else { seqs.push(ch + VS16); seqs.push(ch + VS15); }
}
for (const k of "0123456789#*") { seqs.push(k + VS16 + KEYCAP); seqs.push(k + KEYCAP); }
for (let a = 0; a < 26; a++) for (let b = 0; b < 26; b++) seqs.push(String.fromCodePoint(0x1f1e6 + a, 0x1f1e6 + b));
const mods = [0x1f3fb, 0x1f3fd, 0x1f3ff].map((c) => String.fromCodePoint(c));
for (const base of ["👍", "👋", "🙏", "✌", "☝", "🧑", "👩"]) for (const m of mods) seqs.push(base + m);
seqs.push("👨" + ZWJ + "👩" + ZWJ + "👧", "🏳" + VS16 + ZWJ + "🌈", "🧑" + ZWJ + "💻", "❤" + VS16 + ZWJ + "🔥", "🐻" + ZWJ + "❄" + VS16, "👩🏽" + ZWJ + "🚀");
seqs.push("🏴" + [..."gbsct"].map((c) => String.fromCodePoint(0xe0000 + c.charCodeAt(0))).join("") + String.fromCodePoint(0xe007f));
const esc = (s: string) => [...s].map((c) => "&#" + c.codePointAt(0) + ";").join("");
const dir = mkdtempSync(join(process.env.TMPDIR ?? tmpdir(), "h2f-em-"));
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const result: Record<string, Record<string, string>> = {};
for (const fam of families) {
  const page = await browser.newPage();
  const html = `<!doctype html><meta charset=utf-8><style>body{font-family:${fam};font-size:16px}</style><body>` + seqs.map((s, i) => `<span style="font-feature-settings:'zzzz' ${i + 1}">${esc(s)}</span>`).join("") + "</body>";
  writeFileSync(join(dir, "p.html"), html);
  await page.goto("file://" + join(dir, "p.html"));
  await page.evaluate("document.fonts.ready");
  const cdp = await page.context().newCDPSession(page);
  await cdp.send("DOM.enable"); await cdp.send("CSS.enable");
  const { root } = (await cdp.send("DOM.getDocument", { depth: 0 })) as any;
  const { nodeIds } = (await cdp.send("DOM.querySelectorAll", { nodeId: root.nodeId, selector: "body > span" })) as any;
  const got: Record<string, string> = {};
  for (let i = 0; i < nodeIds.length; i += 400) {
    const part = await Promise.all(nodeIds.slice(i, i + 400).map((id: number) => cdp.send("CSS.getPlatformFontsForNode", { nodeId: id }).then((r: any) => r.fonts, () => null)));
    part.forEach((fonts: any[] | null, k: number) => { got[[...seqs[i + k]!].map((c) => c.codePointAt(0)!.toString(16)).join(" ")] = (fonts ?? []).filter((f) => f.glyphCount > 0).map((f) => f.postScriptName || f.familyName).join("+") || "-"; });
  }
  result[fam] = got;
  await page.close();
}
await browser.close();
writeFileSync(out!, JSON.stringify({ chrome: CHROME, sequences: seqs.length, result }));
console.log(seqs.length, "sequences,", families.length, "families");
