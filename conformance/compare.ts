#!/usr/bin/env bun
/**
 * C1: what changed between two runs' report.json (report.ts), page by page: the resolver's fixes (viewport 800x600,
 * XHTML served as XHTML) against the workaround run, or new emitter commits against the run before them.
 *
 *   bun compare.ts <before run dir> <after run dir> [--out <json>] [--label "..."]
 *
 * Per subset (all WPT, WPT XHTML tests, WPT HTML tests, Taffy; dev and held-out apart): pages, pass before and after,
 * edges_ok before and after, pages that started or stopped passing, and the causes those moved from and to.
 */
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [beforeDir, afterDir] = process.argv.slice(2).filter((a) => !a.startsWith("--"));
const flag = (k: string) => { const i = process.argv.indexOf(k); return i >= 0 ? process.argv[i + 1] : undefined; };
const load = (d: string) => JSON.parse(readFileSync(join(d, "report.json"), "utf8"));
const A = load(beforeDir!), B = load(afterDir!);
const key = (p: any) => p.corpus + ":" + p.module + ":" + p.id;
const after = new Map(B.pages.map((p: any) => [key(p), p]));
const subsets: Record<string, (p: any) => boolean> = {
  "wpt": (p) => p.corpus === "wpt",
  "wpt xhtml": (p) => p.corpus === "wpt" && /\.(xht|xhtml)$/i.test(p.path ?? ""),
  "wpt html": (p) => p.corpus === "wpt" && !/\.(xht|xhtml)$/i.test(p.path ?? ""),
  "taffy": (p) => p.corpus === "taffy",
  "wptpaint": (p) => p.corpus === "wptpaint",
};
const out: any = { before: beforeDir, after: afterDir, label: flag("--label") ?? "", subsets: {} };
for (const [name, f] of Object.entries(subsets)) {
  for (const split of ["dev", "heldout", "all"]) {
    const ps = A.pages.filter((p: any) => f(p) && (split === "all" || p.split === split)).filter((p: any) => after.has(key(p)));
    if (!ps.length) continue;
    const sum = (xs: any[], k: string) => xs.reduce((a, p) => a + (p[k] ?? 0), 0);
    const bs = ps.map((p: any) => after.get(key(p)));
    const okA = sum(ps, "ok"), cmpA = sum(ps, "compared"), okB = sum(bs, "ok"), cmpB = sum(bs, "compared");
    const gained = ps.filter((p: any) => !p.pass && after.get(key(p))!.pass);
    const lost = ps.filter((p: any) => p.pass && !after.get(key(p))!.pass);
    // the boxes alone (pass_boxes) and the pixels (lane R's score, C3): a page that kept its boxes and lost its
    // pixels is a loss too
    const pb = (p: any) => p.pass_boxes ?? p.pass;
    const lostBoxes = ps.filter((p: any) => pb(p) && !pb(after.get(key(p))));
    const px = (xs: any[]) => { const v = xs.filter((p) => typeof p.pixels_ok === "number" && Number.isFinite(p.pixels_ok)); return v.length ? +(v.reduce((a, p) => a + p.pixels_ok, 0) / v.length).toFixed(4) : null; };
    const mae = (xs: any[]) => { const v = xs.filter((p) => typeof p.mae === "number" && Number.isFinite(p.mae)); return v.length ? +(v.reduce((a, p) => a + p.mae, 0) / v.length).toFixed(3) : null; };
    const pxWorse = ps.filter((p: any) => p.pixels_ok != null && after.get(key(p))!.pixels_ok != null && after.get(key(p))!.pixels_ok < p.pixels_ok - 1e-4);
    const tally = (xs: any[], side: (p: any) => any) => Object.entries(xs.reduce((m: any, p: any) => { const c = side(p)?.cause ?? "pass"; m[c] = (m[c] ?? 0) + 1; return m; }, {})).sort((a: any, b: any) => b[1] - a[1]).slice(0, 8);
    out.subsets[name + " " + split] = {
      pages: ps.length,
      pass_before: ps.filter((p: any) => p.pass).length, pass_after: bs.filter((p: any) => p.pass).length,
      edges_ok_before: cmpA ? +(okA / cmpA).toFixed(4) : null, edges_ok_after: cmpB ? +(okB / cmpB).toFixed(4) : null,
      mae_before: mae(ps), mae_after: mae(bs),
      pass_boxes_before: ps.filter(pb).length, pass_boxes_after: bs.filter(pb).length,
      pixels_ok_before: px(ps), pixels_ok_after: px(bs),
      gained: gained.length, lost: lost.length, lost_boxes: lostBoxes.length, pixels_worse: pxWorse.length,
      examples_pixels_worse: pxWorse.slice(0, 8).map((p: any) => (p.path ?? p.id) + " " + p.pixels_ok + " -> " + after.get(key(p))!.pixels_ok),
      gained_from: tally(gained, (p) => p), lost_to: tally(lost, (p) => after.get(key(p))),
      examples_gained: gained.slice(0, 5).map((p: any) => p.path ?? p.id), examples_lost: lost.slice(0, 5).map((p: any) => p.path ?? p.id),
    };
  }
}
const file = flag("--out") ?? join(afterDir!, "compare.json");
writeFileSync(file, JSON.stringify(out, null, 1) + "\n");
console.log(JSON.stringify(Object.fromEntries(Object.entries(out.subsets).map(([k, v]: any) => [k, { pages: v.pages, pass: v.pass_before + " -> " + v.pass_after, pass_boxes: v.pass_boxes_before + " -> " + v.pass_boxes_after, pixels_ok: v.pixels_ok_before + " -> " + v.pixels_ok_after, edges_ok: v.edges_ok_before + " -> " + v.edges_ok_after, gained: v.gained, lost: v.lost, lost_boxes: v.lost_boxes, pixels_worse: v.pixels_worse }])), null, 1));
