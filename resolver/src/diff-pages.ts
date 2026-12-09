/**
 * What changed between two page.json trees of the same pages (M3: v1.4 fixtures against v2), classified, so a downstream
 * lane can tell the resolver's changes from its own. Same element ids on both sides are assumed (they are preorder).
 *
 *   bun src/diff-pages.ts <old set> <new set>
 */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const [oldSet, newSet] = process.argv.slice(2);
if (!oldSet || !newSet) throw new Error("usage: diff-pages.ts <old set> <new set>");
const count: Record<string, number> = {};
const byProp: Record<string, Record<string, number>> = {};
const pagesWith: Record<string, Set<string>> = {};
const ex: Record<string, string[]> = {};
const add = (k: string, page: string, prop?: string, example?: string) => {
  count[k] = (count[k] ?? 0) + 1;
  (pagesWith[k] ??= new Set()).add(page);
  if (prop) ((byProp[k] ??= {})[prop] = (byProp[k]![prop] ?? 0) + 1);
  if (example && (ex[k] ??= []).length < 4) ex[k]!.push(example);
};
const index = (root: any) => {
  const m = new Map<string, any>();
  const walk = (n: any) => {
    m.set(n.id, n);
    for (const p of Object.values(n.pseudo ?? {}) as any[]) m.set(p.id, p);
    for (const k of n.children ?? []) if (k.id) walk(k);
  };
  walk(root);
  return m;
};
const CONTROL = new Set(["input", "textarea", "select", "button"]);
let pages = 0;
for (const page of readdirSync(newSet).sort()) {
  const nf = join(newSet, page, "page.json"), of = join(oldSet, page, "page.json");
  if (!existsSync(nf) || !existsSync(of)) continue;
  pages++;
  const o = JSON.parse(readFileSync(of, "utf8")), n = JSON.parse(readFileSync(nf, "utf8"));
  const om = index(o.root), nm = index(n.root);
  for (const id of om.keys()) if (!nm.has(id)) add("element only in old", page, om.get(id).tag, `${page} ${id}`);
  for (const [id, ne] of nm) {
    const oe = om.get(id);
    if (!oe) { add(ne.tag === "::placeholder" ? "::placeholder added" : "element only in new", page, ne.tag, `${page} ${id}`); continue; }
    if (ne.control && !oe.control) add("control added", page, ne.control.kind);
    if (ne.text && !oe.text) add(CONTROL.has(ne.tag) ? "text added on a form control" : "text added", page, ne.tag, `${page} ${id}`);
    if (!ne.text && oe.text) add("text dropped", page, ne.tag, `${page} ${id}`);
    for (const k of Object.keys(ne.attrs ?? {})) if (!(k in (oe.attrs ?? {}))) add("attr added (v2 whitelist)", page, k);
    if (ne.starting) add("starting added", page);
    const os = oe.style ?? {}, ns = ne.style ?? {};
    for (const [k, v] of Object.entries(os) as [string, string][]) {
      if (!(k in ns)) add(/^(initial|none|normal|auto|0px|0s|repeat|scroll|padding-box|border-box|ease|0% 0%|visible|currentcolor|transparent|rgba\(0, 0, 0, 0\))$/i.test(v) || /^(background|mask|transition|animation|font-variant|text-decoration|border-image|outline|list-style)/.test(k) ? "style key dropped (implicit shorthand reset)" : "style key dropped (other)", page, k, `${page} ${id} ${k}: ${v}`);
      else if (ns[k] !== v) add(/light-dark\(/i.test(v) ? "value changed: light-dark() resolved" : "value changed (other)", page, k, `${page} ${id} ${k}: ${v} -> ${ns[k]}`);
    }
    for (const k of Object.keys(ns)) if (!(k in os)) add("style key added", page, k, `${page} ${id} ${k}: ${ns[k]}`);
    const ot = oe.text ?? {}, nt = ne.text ?? {};
    if (oe.text && ne.text) for (const [k, v] of Object.entries(nt)) if (ot[k] !== v) add(/light-dark\(/i.test(String(ot[k])) ? "text changed: light-dark() resolved" : "text value changed", page, k, `${page} ${id} ${k}: ${ot[k]} -> ${v}`);
  }
  const fileOf = (f: any) => `${f.family}|${f.weight}|${f.style}|${f.stretch ?? ""}`;
  const of2 = new Set((o.fonts ?? []).map(fileOf)), nf2 = new Set((n.fonts ?? []).map(fileOf));
  for (const f of n.fonts ?? []) if (!of2.has(fileOf(f))) add(/-data-/.test(f.file) ? "font added (data: URL face)" : /\/files\/[0-9a-f]{12}-/.test(f.file) ? "font added (page WOFF/WOFF2 converted)" : "font added (other)", page, f.family, `${page} ${f.family} ${f.weight}`);
  for (const f of o.fonts ?? []) if (!nf2.has(fileOf(f))) add("font dropped", page, f.family, `${page} ${f.family} ${f.weight}`);
  if (Object.keys(n.stateIndex ?? {}).length) add("page with states", page);
  if (Object.keys(n.keyframes ?? {}).length) add("page with keyframes", page);
}
const top = (m: Record<string, number> | undefined) => Object.entries(m ?? {}).sort((a, b) => b[1] - a[1]).slice(0, 8).map(([k, v]) => `${k} ${v}`).join(", ");
console.log(JSON.stringify({ pages, changes: Object.fromEntries(Object.entries(count).sort((a, b) => b[1] - a[1]).map(([k, v]) => [k, { count: v, pages: pagesWith[k]!.size, top: top(byProp[k]), examples: ex[k] }])) }, null, 1));
