import { existsSync, mkdirSync, readFileSync, realpathSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { randomUUID } from "node:crypto";
import { compare, addCount, emptyFeatures, type Report } from "./compare";

export function readJSON(path: string) {
  return JSON.parse(readFileSync(path, "utf8"));
}
export function compareFiles(candidate: string, answer: string, roots: Parameters<typeof compare>[2] = {}) {
  return compare(readJSON(candidate), readJSON(answer), { ...roots, candidatePage: candidate, answerPage: answer });
}
export function saveJSON(path: string, value: unknown, inputs: string[] = []) {
  const canonical = (p: string) => (existsSync(p) ? realpathSync(p) : resolve(p));
  if (inputs.length && inputs.map(canonical).includes(canonical(path)))
    throw Error("report path overlaps an input: " + path);
  mkdirSync(dirname(path), { recursive: true });
  const tmp = path + "." + randomUUID() + ".tmp";
  writeFileSync(tmp, JSON.stringify(value, null, 2) + "\n");
  renameSync(tmp, path);
}
export function pageId(value: string): string {
  if (typeof value !== "string" || !/^[\w-][\w.-]*$/.test(value))
    throw Error("invalid fixture id " + JSON.stringify(value));
  return value;
}
export function setIds(args: string[]): string[] {
  let ids: string[];
  if (args.length === 1 && existsSync(args[0])) {
    const text = readFileSync(args[0], "utf8").trim();
    ids = text.startsWith("[") ? JSON.parse(text) : text.split(/\s+/);
  } else ids = args.flatMap((v) => v.split(/[,\s]+/));
  if (!ids.length || new Set(ids).size !== ids.length) throw Error("expected a non-empty list of unique fixture ids");
  return ids.map(pageId);
}

export function batch(ids: string[], out: string, run: (id: string) => Report) {
  const summary = {
    pages: [] as { id: string; differences?: number; report?: string; error?: string }[],
    features: emptyFeatures(),
    differences: 0,
    errors: 0,
  };
  for (const id of ids) {
    try {
      const report = run(id);
      const path = join(out, id + ".diff.json");
      saveJSON(path, report);
      for (const group of Object.keys(report.features) as (keyof Report["features"])[])
        for (const [name, row] of Object.entries(report.features[group]))
          addCount(summary.features[group], name, row.eligible, row.matched);
      summary.pages.push({ id, differences: report.differences.length, report: path });
      summary.differences += report.differences.length;
      console.log(id + "\t" + report.differences.length + " differences\t" + path);
    } catch (err) {
      summary.pages.push({ id, error: String(err) });
      summary.errors++;
      console.error(id + "\t" + err);
    }
  }
  saveJSON(join(out, "summary.json"), summary);
  return summary.errors ? 2 : summary.differences ? 1 : 0;
}
