import { expect, test } from "bun:test";
import { join } from "node:path";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";

test("single, proof and batch CLI exit status and aggregate coverage", () => {
  const dir = mkdtempSync(join(tmpdir(), "reader-compare-cli-"));
  const path = (p: string) => join(dir, p);
  const read = (p: string) => JSON.parse(readFileSync(path(p), "utf8"));
  const run = (script: string, ...args: string[]) =>
    Bun.spawnSync([process.execPath, join(import.meta.dir, "../src", script + ".ts"), ...args]).exitCode;
  try {
    const source = import.meta.path;
    const answer = {
      format: "h2f.page/2",
      source,
      frame: "e0",
      viewport: { width: 390, height: 800 },
      fonts: [],
      tokens: {},
      stateIndex: {},
      keyframes: {},
      root: {
        id: "e0",
        tag: "div",
        attrs: {},
        name: null,
        style: { display: "block" },
        ranges: [],
        states: {},
        children: [],
      },
    };
    for (const d of ["a/first", "c/first", "a/second", "c/second"]) {
      mkdirSync(path(d), { recursive: true });
      writeFileSync(path(d + "/page.json"), JSON.stringify(answer));
    }
    answer.root.style.display = "flex";
    writeFileSync(path("c/second/page.json"), JSON.stringify(answer));
    expect(run("cli", path("c/second/page.json"), path("a/second/page.json"), "--json", path("single.json"))).toBe(1);
    expect(read("single.json").differences[0].candidateValue).toBe("flex");
    expect(run("cli", path("c/first/page.json"), path("a/first/page.json"))).toBe(0);
    expect(run("prove", path("a/first/page.json"), "--json", path("proof.json"))).toBe(0);
    expect(read("proof.json")[0]).toMatchObject({ ok: true, self: 0, reserialized: 0, mutated: 1 });
    writeFileSync(path("ids.txt"), "first\nsecond\nmissing\n");
    expect(
      run("cli", "--set", path("ids.txt"), "--candidates", path("c"), "--answers", path("a"), "--out", path("out")),
    ).toBe(2);
    const summary = read("out/summary.json");
    expect(summary).toMatchObject({ errors: 1, differences: 1 });
    expect(summary.features.family.display).toEqual({ eligible: 2, matched: 1 });
    expect(summary.pages[2].error).toContain("missing");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
