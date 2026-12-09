#!/usr/bin/env bun
import { basename, dirname, join } from "node:path";
import { parseArgs } from "node:util";
import { runMutations } from "./mutations";
import { compare } from "./compare";
import { readJSON, saveJSON, setIds } from "./io";

function reserialize(p: unknown) {
  return JSON.parse(
    JSON.stringify(
      p,
      (_k, v) =>
        v && typeof v === "object" && !Array.isArray(v)
          ? Object.fromEntries(
              Object.keys(v)
                .sort()
                .reverse()
                .map((k) => [k, v[k]]),
            )
          : v,
      3,
    ),
  );
}

export function prove(path: string, seed = 1130) {
  const answer = readJSON(path);
  const check = (c: Record<string, any>, a: Record<string, any>) =>
    compare(c, a, { candidatePage: path, answerPage: path });
  const self = check(readJSON(path), answer);
  const copy = reserialize(answer);
  const roundtrip = check(copy, answer);
  const pageKey = basename(path) === "page.json" ? basename(dirname(path)) : basename(path);
  const trials = runMutations(copy, answer, seed, pageKey, check);
  const checks = [...trials.mutations, ...trials.familyChecks, ...trials.conditionChecks, ...trials.conditionControls];
  return {
    path,
    ok: self.equal && roundtrip.equal && checks.every((t) => t.ok),
    self: self.differences.length,
    reserialized: roundtrip.differences.length,
    // Keep the original single-mutation fields as the first seeded case.
    mutated: trials.mutations[0].differences.length,
    mutation: trials.mutations[0].differences[0],
    elements: self.elements.length,
    declarations: self.features.fields.declaration?.eligible ?? 0,
    validation: self.validation.answer,
    ...trials,
  };
}

if (import.meta.main)
  try {
    const { values, positionals } = parseArgs({
      args: Bun.argv.slice(2),
      allowPositionals: true,
      options: {
        set: { type: "string" },
        answers: { type: "string" },
        json: { type: "string" },
        seed: { type: "string" },
      },
    });
    if (Boolean(values.set) !== Boolean(values.answers)) throw Error("--set requires --answers");
    const seed = Number(values.seed ?? 1130);
    if (!Number.isInteger(seed) || seed < 0 || seed > 0xffffffff || values.seed === "")
      throw Error("--seed requires a 32-bit unsigned integer");
    const paths = values.set
      ? setIds([values.set, ...positionals]).map((id) => join(values.answers!, id, "page.json"))
      : positionals;
    if (!paths.length) throw Error("prove.ts <answer page.json>... | --set <ids> --answers <dir> [--json <report>]");
    const results = paths.map((path) => {
      try {
        const r = prove(path, seed);
        console.log(
          [
            r.ok ? "PASS" : "FAIL",
            path,
            "self=" + r.self,
            "reserialized=" + r.reserialized,
            "seed=" + seed,
            "saved mutations=" + r.mutations.filter((t) => t.ok).length + "/" + r.mutations.length,
            "additional saved family checks=" + r.familyChecks.filter((t) => t.ok).length + "/" + r.familyChecks.length,
            "additional saved condition checks=" +
              r.conditionChecks.filter((t) => t.ok).length +
              "/" +
              r.conditionChecks.length,
            "augmented condition controls=" +
              r.conditionControls.filter((t) => t.ok).length +
              "/" +
              r.conditionControls.length,
          ].join("\t"),
        );
        for (const t of [...r.mutations, ...r.familyChecks, ...r.conditionChecks, ...r.conditionControls])
          if (!t.ok) console.error(JSON.stringify(t));
        return r;
      } catch (err) {
        console.error("FAIL\t" + path + "\t" + err);
        return { path, ok: false, error: String(err) };
      }
    });
    if (values.json) saveJSON(values.json, results, paths);
    process.exitCode = results.every((r) => r.ok) ? 0 : 1;
  } catch (err) {
    console.error(String(err));
    process.exitCode = 2;
  }
