/**
 * One-time check (not run by the reader): the family name Chrome reports for each system face. One span per face, its
 * font a local() face of that PostScript name; CDP CSS.getPlatformFontsForNode gives familyName/postScriptName.
 *   bun scripts/family-probe.ts <faces.json: [{ps, file, index}]> <out.json>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { rangesOf } from "../src/cmap.ts";
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
const faces = JSON.parse(readFileSync(process.argv[2]!, "utf8"));
const out = process.argv[3]!;
const rows: any[] = [];
let css = "", body = "";
faces.forEach((f: any, i: number) => {
  const r = rangesOf(f.file, f.index) ?? [];
  const has = (cp: number) => r.some(([a, b]) => cp >= a && cp <= b);
  const cp = has(0x41) ? 0x41 : (r.map(([a]) => a).find((a) => a > 0x20) ?? 0x41);
  css += '@font-face{font-family:"p' + i + '";src:local("' + f.ps + '")}';
  body += '<span style="font-family:p' + i + ', Courier">&#' + cp + ';</span>';
  rows.push({ ...f, cp });
});
const dir = mkdtempSync(join(process.env.TMPDIR ?? tmpdir(), "h2f-fam-"));
writeFileSync(join(dir, "p.html"), "<!doctype html><meta charset=utf-8><style>" + css + "</style><body>" + body);
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const page = await browser.newPage();
await page.goto("file://" + join(dir, "p.html"));
await page.evaluate("document.fonts.ready");
const cdp = await page.context().newCDPSession(page);
await cdp.send("DOM.enable"); await cdp.send("CSS.enable");
const { root } = (await cdp.send("DOM.getDocument", { depth: 0 })) as any;
const { nodeIds } = (await cdp.send("DOM.querySelectorAll", { nodeId: root.nodeId, selector: "body > span" })) as any;
for (let i = 0; i < nodeIds.length; i++) {
  const r: any = await cdp.send("CSS.getPlatformFontsForNode", { nodeId: nodeIds[i] });
  rows[i].chrome = r.fonts.map((f: any) => f.familyName + "/" + f.postScriptName).join("+");
}
await browser.close();
writeFileSync(out, JSON.stringify(rows, null, 1));
