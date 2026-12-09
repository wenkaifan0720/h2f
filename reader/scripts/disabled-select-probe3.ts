/**
 * One-time check (not run by the reader), after disabled-select-probe2.ts: the rules CDP reports as matching an option
 * of a disabled dropdown select and of a disabled listbox, with their color declarations.
 *   bun scripts/disabled-select-probe3.ts <out-dir>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
const out = process.argv[2]!;
const O = "<option>a</option><option disabled>b</option>";
const html = "<!doctype html><meta charset=utf-8><body>" +
  '<select id="m" disabled style="color:blue">' + O + "</select>" + '<select id="l" size="3" disabled style="color:blue">' + O + "</select>" +
  '<select id="e" style="color:blue">' + O + "</select>" + "</body>";
writeFileSync(join(out, "probe3.html"), html);
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const page = await browser.newPage();
await page.goto("file://" + join(out, "probe3.html"));
const cdp = await page.context().newCDPSession(page);
await cdp.send("DOM.enable"); await cdp.send("CSS.enable");
const { root } = (await cdp.send("DOM.getDocument", { depth: -1 })) as any;
const rows: any = {};
for (const sel of ["#m option:nth-child(1)", "#m option:nth-child(2)", "#l option:nth-child(1)", "#l option:nth-child(2)", "#e option:nth-child(2)"]) {
  const { nodeId } = (await cdp.send("DOM.querySelector", { nodeId: root.nodeId, selector: sel })) as any;
  const m: any = await cdp.send("CSS.getMatchedStylesForNode", { nodeId });
  const comp: any = await cdp.send("CSS.getComputedStyleForNode", { nodeId });
  rows[sel] = {
    color: comp.computedStyle.find((p: any) => p.name === "color")?.value,
    rules: (m.matchedCSSRules ?? []).map((r: any) => ({ origin: r.rule.origin, selector: r.rule.selectorList.text, matched: r.matchingSelectors.map((i: number) => r.rule.selectorList.selectors[i].text), color: r.rule.style.cssProperties.filter((p: any) => p.name === "color").map((p: any) => p.value) })).filter((r: any) => r.color.length),
  };
}
await browser.close();
writeFileSync(join(out, "result3.json"), JSON.stringify(rows, null, 1));
console.log(JSON.stringify(rows, null, 1));
