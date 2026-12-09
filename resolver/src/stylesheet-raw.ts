// bun src/stylesheet-raw.ts general|general-heldout|states <fixtures> <htmlpilot> <work>
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmdirSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { chromium } from "playwright-core";
import { takeLock, waitForCapacity } from "./capture-lock.ts";
import { CHROME } from "./paths.ts";
import { resolvePage } from "./resolve.ts";
import { sweepWidths } from "./sweep.ts";

const [set, fixtureArg, siteArg, workArg] = process.argv.slice(2);
if (!["general", "general-heldout", "states"].includes(set!) || !fixtureArg || !siteArg || !workArg)
  throw new Error("usage: stylesheet-raw.ts general|general-heldout|states <fixtures> <htmlpilot> <work>");
const fixtures = resolve(fixtureArg), sites = resolve(siteArg), work = resolve(workArg);
const states = set === "states", blind = set === "general-heldout";
const name = blind ? "general-raw-heldout" : set + "-raw";
const widths = states ? [390, 1440] : [390, 768, 1440];
const sweep = states ? undefined : sweepWidths("320:1920:20");
const v2 = join(fixtures, "v2"), dest = join(v2, name);
const tmp = join(work, "tmp");
mkdirSync(tmp, { recursive: true });
process.env.TMPDIR = tmp;
const revision = execFileSync("git", ["-C", import.meta.dir, "rev-parse", "HEAD"], { encoding: "utf8" }).trim();
const stage = join(work, "staging", revision, name);
const lock = join(dirname(fixtures), "locks/full-run");
const read = (p: string) => readFileSync(p, "utf8");
const entries = read(join(fixtures, set + ".txt")).trim().split(/\r?\n/).map(line => {
  if (states) {
    const [id, html] = line.split("\t");
    return { id: id!, html: html!, siteRoot: dirname(html!) };
  }
  // Match the existing batch host and IDs, including absolute /assets paths.
  const at = line.indexOf("/site/");
  const html = join(sites, line);
  return { id: line.replace(/\/index\.html$/, "").replace(/\.html$/, "").replaceAll("/", "__"),
    html, siteRoot: at < 0 ? dirname(html) : join(sites, line.slice(0, at + 5)) };
});
if (entries.length !== (states ? 36 : blind ? 15 : 31) || new Set(entries.map(e => e.id)).size !== entries.length ||
    entries.some(e => !/^[\w.-]+$/.test(e.id))) throw new Error("unexpected input manifest");

await takeLock(lock, "R-c " + name);
try {
  if (existsSync(dest)) throw new Error("destination already exists");
  await waitForCapacity();
  mkdirSync(stage, { recursive: true });
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  let keys = 0, motions = 0, frames = 0, done = 0;
  try {
    for (const { id, html, siteRoot } of entries) {
      // Only complete, validated pages are reused after an interruption at the same revision.
      const pageDir = join(stage, id);
      if (!existsSync(pageDir)) {
        const out = mkdtempSync(join(work, "capture-"));
        try {
          const result = await resolvePage(browser, { pageId: id, html, siteRoot, out, widths, sweep,
            picsDir: join(v2, "pics"), fontsDir: join(states ? fixtures : v2, "fonts"),
            scriptsOff: true, states: true, ranges: true });
          if (!blind) writeFileSync(join(work, name + "-" + id + ".json"), JSON.stringify(result, null, 1));
          const check = Bun.spawnSync([process.execPath, join(import.meta.dir, "validate.ts"), out,
            "--pics", join(v2, "pics"), "--widths", widths.join(","), ...(sweep ? ["--sweep", "320:1920:20"] : [])]);
          if (check.exitCode !== 0) throw new Error(check.stdout.toString() + check.stderr.toString());
          renameSync(out, pageDir);
        } catch (e) {
          if (blind) throw new Error("held-out generation or validation failed at ordinal " + (done + 1));
          throw new Error(id + " (" + basename(out) + "): " + e);
        }
      }
      const manifest = JSON.parse(read(join(pageDir, "oracle.json")));
      keys += manifest.states.length;
      motions += manifest.motion.length;
      frames += widths.length * (1 + manifest.states.length + 5 * manifest.motion.length);
      done++;
      console.log(blind ? `completed ${done}/${entries.length}` : `${done}/${entries.length} ${id} (${frames} frame pairs so far)`);
    }
  } finally { await browser.close(); }
  renameSync(stage, dest);
  const summary = { revision, set: name, path: dest, pages: done, widths, sweep: sweep?.length ?? 0, keys, motions, frames };
  writeFileSync(join(work, name + "-summary.json"), JSON.stringify(summary, null, 2) + "\n");
  console.log(JSON.stringify(summary));
} finally {
  unlinkSync(join(lock, "owner.txt"));
  rmdirSync(lock);
}
