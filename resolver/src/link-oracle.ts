/**
 * Hard-link a regenerated set's base oracle files to an older set's where they are the same, so a new page.json tree
 * costs only its own bytes (lead, M3: fixtures/v2). boxes.chrome.<w>.json: equal JSON; shot.chrome.<w>.png: equal
 * pixels (bytes can differ by encoding). Same volume only. Prints how many were linked and kept.
 *
 *   bun src/link-oracle.ts <new set> <old set>
 */
import { existsSync, linkSync, readdirSync, readFileSync, statSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import { PNG } from "pngjs";

const [fresh, old] = process.argv.slice(2);
if (!fresh || !old) throw new Error("usage: link-oracle.ts <new set> <old set>");
let linked = 0, kept = 0, already = 0, missing = 0;
const keptList: string[] = [];
const samePixels = (a: Buffer, b: Buffer) => {
  const pa = PNG.sync.read(a), pb = PNG.sync.read(b);
  return pa.width === pb.width && pa.height === pb.height && pa.data.equals(pb.data);
};
for (const page of readdirSync(fresh).sort()) {
  const nd = join(fresh, page), od = join(old, page);
  if (!statSync(nd).isDirectory() || !existsSync(join(nd, "page.json"))) continue;
  for (const f of readdirSync(nd)) {
    if (!/^(boxes\.chrome\.\d+\.json|shot\.chrome\.\d+\.png)$/.test(f)) continue;
    const n = join(nd, f), o = join(od, f);
    if (!existsSync(o)) { missing++; continue; }
    if (statSync(n).ino === statSync(o).ino) { already++; continue; }
    const a = readFileSync(n), b = readFileSync(o);
    const same = f.endsWith(".json") ? JSON.stringify(JSON.parse(a.toString()).boxes) === JSON.stringify(JSON.parse(b.toString()).boxes) && JSON.parse(a.toString()).width === JSON.parse(b.toString()).width : a.equals(b) || samePixels(a, b);
    if (!same) { kept++; keptList.push(`${page}/${f}`); continue; }
    unlinkSync(n);
    linkSync(o, n);
    linked++;
  }
}
console.log(JSON.stringify({ linked, kept, already, missing, kept_examples: keptList.slice(0, 12) }));
