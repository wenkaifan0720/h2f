/**
 * One-time check (not run by the reader): whether Chrome generates a pseudo-element at given widths, for staging range
 * entries {content: none} into captured answers. The page is loaded as a wild capture loads it (scripts on, other hosts
 * served from the capture's net/ cache only, clock fixed), stamped with the resolver's own in-page code (the same
 * data-h2f-id ids as page.json), then each pseudo-element is read two ways: getComputedStyle of the owner's pseudo
 * (display, content; for ::marker the owner's display and list-style too), and whether CDP's DOM lists the pseudo node.
 *   bun scripts/range-pseudo-probe.ts <page.html> <net-dir|-> <out.json> <widths,comma> <id::pseudo>... | --all
 * --all: every stamped element's generated pseudo-elements (CDP) per width, to scan a whole answer.
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";

const [html, netDir, out, widthList, ...ids] = process.argv.slice(2) as [string, string, string, string, ...string[]];
const INPAGE = ["inpage.js", "states.js"].map((f) => readFileSync(join(import.meta.dir, "../../resolver/src", f), "utf8")).join("\n");
const net: Record<string, { file: string; status: number; type: string }> = netDir !== "-" && existsSync(join(netDir, "index.json")) ? JSON.parse(readFileSync(join(netDir, "index.json"), "utf8")) : {};
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const rows: any[] = [];
for (const w of widthList.split(",").map(Number)) {
  const context = await browser.newContext({ viewport: { width: w, height: 844 }, deviceScaleFactor: 1 });
  await context.clock.setFixedTime(new Date("2026-11-28T10:00:00"));
  const notes: string[] = [];
  await context.route("**/*", async (route) => {
    const u = route.request().url();
    if (u.startsWith("file:") || u.startsWith("data:")) return route.continue();
    const hit = net[u];
    if (hit) return route.fulfill({ status: hit.status, contentType: hit.type, body: readFileSync(join(netDir, hit.file)) });
    notes.push("aborted " + u);
    return route.abort();
  });
  const page = await context.newPage();
  await page.goto("file://" + html, { waitUntil: "load" });
  await page.waitForLoadState("networkidle").catch(() => {});
  await page.waitForTimeout(1500);
  await page.evaluate(INPAGE);
  const stamped = await page.evaluate("window.__h2f.stamp()");
  const cdp = await context.newCDPSession(page);
  const { root } = (await cdp.send("DOM.getDocument", { depth: -1, pierce: false })) as any;
  const cdpPseudo = new Map<string, string[]>();
  const walk = (n: any) => {
    const a: string[] = n.attributes ?? [];
    const k = a.indexOf("data-h2f-id");
    if (k >= 0 && k % 2 === 0) cdpPseudo.set(a[k + 1]!, (n.pseudoElements ?? []).map((p: any) => p.pseudoType));
    for (const c of n.children ?? []) walk(c);
    if (n.contentDocument) walk(n.contentDocument);
  };
  walk(root);
  if (ids[0] === "--all") { rows.push({ width: w, stamped, notes, all: Object.fromEntries([...cdpPseudo].filter(([, v]) => v.length)) }); await context.close(); continue; }
  for (const pid of ids) {
    const [owner, kind] = pid.split("::") as [string, string];
    const cs = await page.evaluate(([owner, kind]) => {
      const el = document.querySelector('[data-h2f-id="' + owner + '"]');
      if (!el) return null;
      const p = getComputedStyle(el, "::" + kind), o = getComputedStyle(el);
      return { ownerTag: el.localName, ownerClass: el.getAttribute("class"), ownerDisplay: o.display, listStyleType: o.listStyleType, listStyleImage: o.listStyleImage, display: p.display, content: p.content };
    }, [owner, kind]);
    rows.push({ width: w, id: pid, ...cs, cdpPseudo: cdpPseudo.get(owner) ?? null, generated: (cdpPseudo.get(owner) ?? []).includes(kind) });
  }
  rows.push({ width: w, stamped, notes });
  await context.close();
}
await browser.close();
writeFileSync(out, JSON.stringify(rows, null, 1));
console.log(JSON.stringify(rows));
