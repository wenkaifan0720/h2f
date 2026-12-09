#!/usr/bin/env bun
/**
 * The largest off-pixel region of each pair of screenshots, by score.ts's own rule (pixels.ts: T=16, regions of A=25 px
 * or more, thin lines), for the Python comparers (compare-bench-raw.py, compare-stylesheet-raw.py).
 *
 *   bun regions.ts < jobs.json      jobs: [{a, b, exclude?: [[x, y, w, h], ...]}]
 *   → [{largest_region_px, regions_n}]   (largest_region_px 0: no region)
 *
 * A frame passes (owner, 12-01) when its full-frame mean is under 2 and largest_region_px < REGION_FAIL_PX.
 */
import { readFileSync } from "node:fs";
import { PNG } from "pngjs";
import { offPixels, type Rect } from "./pixels.ts";
import { PIX_DEFAULT, REGION_FAIL_PX } from "./score.ts";

const jobs = JSON.parse(readFileSync(0, "utf8")) as Array<{ a: string; b: string; exclude?: Rect[] }>;
const out = jobs.map((j) => {
  const a = PNG.sync.read(readFileSync(j.a));
  const b = j.b === j.a ? a : PNG.sync.read(readFileSync(j.b));
  const r = offPixels(a, b, PIX_DEFAULT.T, PIX_DEFAULT.A, j.exclude ?? []);
  return { largest_region_px: r.regions.reduce((m, g) => Math.max(m, g.px), 0), regions_n: r.regions.length };
});
process.stdout.write(JSON.stringify({ region_fail_px: REGION_FAIL_PX, results: out }) + "\n");
