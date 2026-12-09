#!/usr/bin/env bun
import { join } from "node:path";
import { parseArgs } from "node:util";
import { batch, compareFiles, saveJSON, setIds } from "./io";

const usage = [
  "bun h2f/reader-compare/src/cli.ts <candidate page.json> <answer page.json> [--json <report>]",
  "bun h2f/reader-compare/src/cli.ts --set <id-list file | ids> --candidates <dir> --answers <dir> --out <dir>",
  "Optional paired --candidate-root and --answer-root relocate local source paths.",
].join("\n");
function main() {
  const { values: v, positionals } = parseArgs({
    args: Bun.argv.slice(2),
    allowPositionals: true,
    options: {
      json: { type: "string" },
      set: { type: "string" },
      candidates: { type: "string" },
      answers: { type: "string" },
      out: { type: "string" },
      "candidate-root": { type: "string" },
      "answer-root": { type: "string" },
      help: { type: "boolean" },
    },
  });
  if (v.help) {
    console.log(usage);
    return 0;
  }
  if (Boolean(v["candidate-root"]) !== Boolean(v["answer-root"])) throw Error(usage);
  const roots = {
    candidate: v["candidate-root"] ? [v["candidate-root"]] : [],
    answer: v["answer-root"] ? [v["answer-root"]] : [],
  };
  if (v.set) {
    if (!(v.candidates && v.answers && v.out) || v.json) throw Error(usage);
    return batch(setIds([v.set, ...positionals]), v.out, (id) =>
      compareFiles(join(v.candidates!, id, "page.json"), join(v.answers!, id, "page.json"), roots),
    );
  }
  if (positionals.length !== 2 || v.candidates || v.answers || v.out) throw Error(usage);
  const report = compareFiles(positionals[0], positionals[1], roots);
  if (v.json) saveJSON(v.json, report, positionals);
  const matches = { id: 0, path: 0, unpaired: 0, page: 0 };
  for (const e of report.elements) matches[e.via]++;
  console.log(
    report.differences.length +
      " differences; elements by id " +
      matches.id +
      ", by path " +
      matches.path +
      ", unpaired " +
      matches.unpaired,
  );
  for (const [group, rows] of Object.entries(report.features))
    for (const [name, r] of Object.entries(rows)) console.log([group, name, r.matched + "/" + r.eligible].join("\t"));
  for (const d of report.differences) console.log(JSON.stringify(d));
  for (const [side, issues] of Object.entries(report.validation))
    if (issues.length) console.error(side + " FORMAT diagnostics:\n" + issues.join("\n"));
  return report.equal ? 0 : 1;
}
try {
  process.exitCode = main();
} catch (err) {
  console.error(String(err));
  process.exitCode = 2;
}
