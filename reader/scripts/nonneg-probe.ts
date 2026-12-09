/**
 * One-time table build (not run by the reader): which longhands Chrome 156 rejects a negative number, length or
 * percentage for at parse time (CSS.supports): keywords.json nonNegative.props is its "neg"; and which multi-keyword
 * display values it takes (the three-keyword ones are keywords.json props.display.three).
 *   bun scripts/nonneg-probe.ts <out.json>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { writeFileSync } from "node:fs";
const b = await chromium.launch({ executablePath: CHROME, headless: true });
const p = await b.newPage();
await p.setContent("<!doctype html><body></body>");
const out = await p.evaluate(() => {
  const props = [...getComputedStyle(document.body)].filter((n) => !n.startsWith("--"));
  const neg: Record<string, string[]> = {};
  for (const prop of props) {
    const no: string[] = [];
    for (const [pos, negv] of [["1px", "-1px"], ["1", "-1"], ["1%", "-1%"], ["1px 1px", "-1px 1px"]]) if (CSS.supports(prop, pos!) && !CSS.supports(prop, negv!)) no.push(negv!);
    if (no.length) neg[prop] = no;
  }
  const kws = ["block", "inline", "run-in", "flow", "flow-root", "table", "flex", "grid", "grid-lanes", "ruby", "math", "list-item", "contents", "none"];
  const display: Record<string, boolean> = {};
  for (const a of kws) for (const c of kws) { if (a !== c) display[a + " " + c] = CSS.supports("display", a + " " + c); for (const d of kws) if (a !== c && c !== d && a !== d) { const v = a + " " + c + " " + d; if (CSS.supports("display", v)) display[v] = true; } }
  for (const a of kws) display[a] = CSS.supports("display", a);
  return { neg, display: Object.fromEntries(Object.entries(display).filter(([k, v]) => v || k.includes("grid-lanes") || k.split(" ").length < 3)) };
});
await b.close();
writeFileSync(process.argv[2]!, JSON.stringify(out, null, 1));
console.log(Object.keys(out.neg).length + " props; display accepted: " + Object.entries(out.display).filter(([, v]) => v).map(([k]) => k).filter((k) => k.split(" ").length === 3).join(", "));
