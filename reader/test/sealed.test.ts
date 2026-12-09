import { expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { harness } from "../../reader-compare/src/harness.ts";

// The sealed rule: the reader reads only its input (the page and what it links, staged by reader-compare's harness)
// and its own code. A bench-raw page carries its own font map (@font-face to fonts/bench), so every face the reader
// lists must be one of those files: the comparator reads each candidate font inside the staged input, by content.
const V2 = process.env.H2F_FIXTURES ?? "";
const page = join(V2, "bench-raw/r1__habit_detail/screen.html");
const reader = join(import.meta.dir, "..");

test.skipIf(process.platform !== "darwin" || !existsSync(page))(
  "sandboxed on bench-raw r1__habit_detail: every font file is found in the input",
  () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-sealed-"));
    try {
      mkdirSync(join(dir, "temp"));
      writeFileSync(join(dir, "sources.json"), JSON.stringify([{ id: "r1__habit_detail", html: page, root: V2 }]));
      harness([
        "--sources", join(dir, "sources.json"), "--answers", join(V2, "bench-raw"), "--out", join(dir, "reports"),
        "--runtime", reader, "--temp", join(dir, "temp"),
        "--", process.execPath, join(reader, "src/cli.ts"), "{input}", "-o", "{out}", "--site-root", ".",
      ]);
      const summary = JSON.parse(readFileSync(join(dir, "reports/summary.json"), "utf8"));
      expect(summary.pages[0].error).toBeUndefined();
      const font = summary.features.fields.font;
      expect(font.eligible).toBeGreaterThan(0);
      expect(font.matched).toBe(font.eligible);
      const report = JSON.parse(readFileSync(summary.pages[0].report, "utf8"));
      expect(report.differences.filter((d: any) => /^fonts/.test(d.property))).toEqual([]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  },
  60000,
);
