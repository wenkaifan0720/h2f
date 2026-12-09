// Serialize the development comparisons with the other whole-set jobs.
import { spawnSync } from "node:child_process";
import { rmdirSync, unlinkSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { takeLock, waitForCapacity } from "./capture-lock.ts";

const [set, fixtures, work] = process.argv.slice(2);
if (!["general", "states"].includes(set!) || !fixtures || !work) {
  throw new Error("usage: compare-stylesheet-raw.ts general|states <fixtures> <work>");
}
const lock = join(dirname(resolve(fixtures)), "locks/full-run");
await takeLock(lock, "R-c compare " + set);
try {
  await waitForCapacity();
  const run = spawnSync("python3", [join(import.meta.dir, "compare-stylesheet-raw.py"), set!, fixtures, work],
    { stdio: "inherit", env: { ...process.env, TMPDIR: join(work, "tmp") } });
  if (run.error) throw run.error;
  process.exitCode = run.status ?? 1;
} finally { unlinkSync(join(lock, "owner.txt")); rmdirSync(lock); }
