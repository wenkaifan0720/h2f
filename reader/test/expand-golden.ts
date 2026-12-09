// Every (property, value) pair the development sources and the UA sheet hold, against Chrome 156's CSSOM (test data
// recorded once by a headless Chrome; the reader never runs one). Prints the mismatches by property.
import { readFileSync } from "node:fs";
import { expand } from "../src/expand.ts";
const gold = JSON.parse(readFileSync(new URL("./expand.golden.json", import.meta.url), "utf8")) as Record<string, [string, string][]>;
let ok = 0, bad = 0;
const byProp: Record<string, string[]> = {};
for (const [key, want] of Object.entries(gold)) {
  const i = key.indexOf("||");
  const p = key.slice(0, i), v = key.slice(i + 2);
  let got: [string, string][];
  try { got = expand(p, v); } catch (e) { got = [["!error", String(e)]]; }
  const a = JSON.stringify([...got].sort()), b = JSON.stringify([...want].sort());
  if (a === b) ok++;
  else { bad++; (byProp[p] ??= []).push(v + "\n   want " + want.map((x) => x.join(":")).join("; ") + "\n   got  " + got.map((x) => x.join(":")).join("; ")); }
}
console.log(`expand golden: ${ok} match, ${bad} differ`);
const show = Number(process.argv[2] ?? 3);
for (const [p, l] of Object.entries(byProp).sort((a, b) => b[1].length - a[1].length)) console.log(`${p} (${l.length})\n  ${l.slice(0, show).join("\n  ")}`);
