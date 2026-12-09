import { expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { compare } from "../src/compare";

test("face equality follows descriptors and bytes relative to each page, including after a same-size overwrite", () => {
  const dir = mkdtempSync(join(tmpdir(), "font-compare-"));
  try {
    for (const sub of ["left/fonts", "left/store", "right/store"]) mkdirSync(join(dir, sub), { recursive: true });
    const left = join(dir, "left/page.json"),
      right = join(dir, "right/page.json");
    const bytes = Buffer.from("Ahem sample A"),
      changed = Buffer.from("Ahem sample B");
    const file = join(dir, "left/fonts/Ahem.ttf");
    writeFileSync(file, bytes);
    writeFileSync(join(dir, "left/store/3fc61bd7-Ahem.ttf"), changed);
    writeFileSync(join(dir, "right/store/3fc61bd7-Ahem.ttf"), bytes);
    const a = {
      format: "h2f.page/2",
      source: import.meta.path,
      frame: "e0",
      viewport: { width: 390, height: 844 },
      tokens: {},
      keyframes: {},
      stateIndex: {},
      root: {
        tag: "div",
        id: "e0",
        attrs: {},
        name: null,
        style: { display: "block" },
        ranges: [],
        states: {},
        children: [],
      },
      fonts: [{ family: "Ahem", style: "normal", weight: "100 700", file: "store/3fc61bd7-Ahem.ttf" }] as Record<
        string,
        any
      >[],
    };
    const c = structuredClone(a);
    c.fonts[0].file = "fonts/Ahem.ttf";
    Object.assign(c.fonts[0], { collection: "/old/path/collection.ttc", index: 2 });
    const run = () => compare(c, a, { candidatePage: left, answerPage: right });
    expect(run().differences).toEqual([]);
    c.fonts[0].file = a.fonts[0].file;
    expect(run().differences).toHaveLength(1);
    c.fonts[0].file = "fonts/Ahem.ttf";
    writeFileSync(file, changed);
    const sha = (v: Buffer) => createHash("sha1").update(v).digest("hex");
    expect(run().differences).toMatchObject([
      {
        property: "fonts[0].file",
        candidateValue: { file: "fonts/Ahem.ttf", sha1: sha(changed) },
        answerValue: { file: "store/3fc61bd7-Ahem.ttf", sha1: sha(bytes) },
      },
    ]);
    writeFileSync(file, bytes);
    for (const [k, v] of [
      ["family", "Another"],
      ["weight", "100 900"],
      ["style", "italic"],
      ["stretch", "expanded"],
      ["range", "U+0010-0020"],
    ]) {
      const original = c.fonts[0][k];
      c.fonts[0][k] = v;
      expect(run().differences.map((d) => d.property)).toEqual(["fonts[0]." + k]);
      if (original === undefined) delete c.fonts[0][k];
      else c.fonts[0][k] = original;
    }
    a.fonts.push({ ...a.fonts[0], family: "Other" });
    c.fonts.unshift({ ...c.fonts[0], family: "Other" });
    expect(run().differences).toEqual([]);
    const cli = (...args: string[]) =>
      Bun.spawnSync([process.execPath, join(import.meta.dir, "../src/cli.ts"), ...args]);
    writeFileSync(left, JSON.stringify(c));
    writeFileSync(right, JSON.stringify(a));
    expect(cli(left, right).exitCode).toBe(0);
    const proofFile = join(dir, "proof.json");
    expect(
      Bun.spawnSync([process.execPath, join(import.meta.dir, "../src/prove.ts"), right, "--json", proofFile]).exitCode,
    ).toBe(0);
    expect(JSON.parse(readFileSync(proofFile, "utf8"))[0].ok).toBe(true);
    c.fonts[0].file = "fonts/missing.ttf";
    writeFileSync(left, JSON.stringify(c));
    const error = cli(left, right);
    expect(error.exitCode).toBe(2);
    expect(error.stderr.toString()).toContain("missing.ttf");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
