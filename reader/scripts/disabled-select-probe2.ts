/**
 * One-time check (not run by the reader), after disabled-select-probe.ts: which rules reach the options of a dropdown
 * (menulist) select. getComputedStyle color of each option, static page.
 *   bun scripts/disabled-select-probe2.ts <out-dir>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
const out = process.argv[2]!;
mkdirSync(out, { recursive: true });
const O = "<option>a</option><option>b</option>";
const cases: [string, string][] = [
  ["m1", '<select id="m1" style="color:blue">' + O + "</select>"],
  ["m2", '<select id="m2" disabled style="color:blue">' + O + "</select>"],
  ["m3", '<select id="m3" style="color:blue"><option>a</option><option disabled>b</option></select>'],
  ["l3", '<select id="l3" size="3" style="color:blue"><option>a</option><option disabled>b</option></select>'],
  ["m4", '<fieldset disabled><select id="m4" style="color:blue">' + O + "</select></fieldset>"],
  ["m5", '<select id="m5" style="color:blue"><optgroup label="g" disabled>' + O + "</optgroup></select>"],
  ["l5", '<select id="l5" size="4" style="color:blue"><optgroup label="g" disabled>' + O + "</optgroup></select>"],
  ["m6", '<select id="m6" disabled class="red">' + O + "</select>"],
  ["m7", '<select id="m7" class="red">' + O + "</select>"],
  ["m8", '<select id="m8" disabled class="grayopt" style="color:blue">' + O + "</select>"],
  ["m9", '<select id="m9" multiple style="color:blue" disabled>' + O + "</select>"],
  ["m10", '<select id="m10" size="1" style="color:blue" disabled>' + O + "</select>"],
  ["m11", '<select id="m11" disabled style="color:blue;appearance:base-select">' + O + "</select>"],
];
const html = "<!doctype html><meta charset=utf-8><style>.red option{color:red}.grayopt option{color:GrayText}</style><body>" + cases.map((c) => c[1]).join("") + "</body>";
writeFileSync(join(out, "probe2.html"), html);
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const page = await browser.newPage();
await page.goto("file://" + join(out, "probe2.html"));
const rows = await page.evaluate((ids) => Object.fromEntries(ids.map((id) => { const s = document.getElementById(id)!; return [id, { select: getComputedStyle(s).color, options: [...s.querySelectorAll("option")].map((o) => getComputedStyle(o).color) }]; })), cases.map((c) => c[0]));
await browser.close();
writeFileSync(join(out, "result2.json"), JSON.stringify(rows, null, 1));
console.log(JSON.stringify(rows));
