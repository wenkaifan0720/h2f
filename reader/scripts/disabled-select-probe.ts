/**
 * One-time check (not run by the reader): the colour of a select's options once the select is disabled by script (as
 * the resolver's disabled state does: el.disabled = true), read three ways: getComputedStyle, CDP
 * CSS.getComputedStyleForNode (the resolver's read), and the paint (the darkest text pixel of each option row, in a
 * listbox where options are painted). Static disabled selects are the control.
 *   bun scripts/disabled-select-probe.ts <out-dir>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { writeFileSync, mkdirSync } from "node:fs";
import { inflateSync } from "node:zlib";
import { join } from "node:path";

const out = process.argv[2]!;
mkdirSync(out, { recursive: true });
// the form-controls rule for select (appearance: none, an author colour), options inheriting it
const css = "body{margin:0;font:700 24px/1.2 Arial;background:#fff}select{display:block;margin:8px;width:300px;font:700 24px Arial;color:#0f172a;background:#fff;border:1px solid #cbd5e1}.none{appearance:none}";
const sel = (id: string, extra: string) => '<select id="' + id + '" ' + extra + '><option>Window</option><option>Aisle</option><option>Middle</option></select>';
const html = "<!doctype html><meta charset=utf-8><style>" + css + "</style><body>" +
  sel("menu", 'class="none"') + sel("list", 'size="3" class="none"') + sel("menuStatic", 'class="none" disabled') + sel("listStatic", 'size="3" class="none" disabled') +
  sel("listNative", 'size="3"') + sel("menuAuto", 'disabled') + '<select id="menuBare" disabled style="color:revert;font:revert;width:auto"><option>Window</option><option>Aisle</option><option>Middle</option></select>' + "</body>";
writeFileSync(join(out, "probe.html"), html);

/** RGBA rows of a PNG (8-bit RGB or RGBA, no interlace) */
function decodePng(buf: Buffer) {
  let p = 8, w = 0, h = 0, ct = 0; const idat: Buffer[] = [];
  while (p < buf.length) {
    const len = buf.readUInt32BE(p), type = buf.toString("ascii", p + 4, p + 8), data = buf.subarray(p + 8, p + 8 + len);
    if (type === "IHDR") { w = data.readUInt32BE(0); h = data.readUInt32BE(4); ct = data[9]!; }
    else if (type === "IDAT") idat.push(data);
    p += 12 + len;
  }
  const bpp = ct === 6 ? 4 : 3, raw = inflateSync(Buffer.concat(idat)), stride = w * bpp, px = Buffer.alloc(h * stride);
  for (let y = 0; y < h; y++) {
    const f = raw[y * (stride + 1)]!, row = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
    for (let x = 0; x < stride; x++) {
      const a = x >= bpp ? px[y * stride + x - bpp]! : 0, b = y ? px[(y - 1) * stride + x]! : 0, c = x >= bpp && y ? px[(y - 1) * stride + x - bpp]! : 0;
      const pa = Math.abs(b - c), pb = Math.abs(a - c), pc = Math.abs(a + b - 2 * c);
      const pred = f === 0 ? 0 : f === 1 ? a : f === 2 ? b : f === 3 ? (a + b) >> 1 : pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      px[y * stride + x] = (row[x]! + pred) & 255;
    }
  }
  return { w, h, at: (x: number, y: number) => [px[y * stride + x * bpp]!, px[y * stride + x * bpp + 1]!, px[y * stride + x * bpp + 2]!] };
}

const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const page = await browser.newPage({ viewport: { width: 400, height: 700 }, deviceScaleFactor: 1 });
await page.goto("file://" + join(out, "probe.html"));
const cdp = await page.context().newCDPSession(page);
await cdp.send("DOM.enable"); await cdp.send("CSS.enable");
const { root } = (await cdp.send("DOM.getDocument", { depth: -1 })) as any;
const cdpColor = async (selector: string) => {
  const { nodeId } = (await cdp.send("DOM.querySelector", { nodeId: root.nodeId, selector })) as any;
  const r: any = await cdp.send("CSS.getComputedStyleForNode", { nodeId });
  return r.computedStyle.find((p: any) => p.name === "color")?.value;
};
const read = async (id: string) => {
  const js = await page.evaluate((id) => [...document.querySelectorAll("#" + id + " option")].map((o) => getComputedStyle(o).color), id);
  const branch = await page.evaluate((id) => { const o = document.querySelector("#" + id + " option")!, s = getComputedStyle(o), q = getComputedStyle(o.parentElement!); return { display: s.display, paddingLeft: s.paddingLeft, fontWeight: s.fontWeight, minHeight: s.minHeight, selectColor: q.color, selectAppearance: q.appearance }; }, id);
  const cd = []; for (let i = 1; i <= 3; i++) cd.push(await cdpColor("#" + id + " option:nth-child(" + i + ")"));
  return { js, cdp: cd, branch };
};
const paint = async (id: string, name: string) => {
  const png = await page.screenshot({ path: join(out, name + ".png") });
  const img = decodePng(png as Buffer);
  const rects = await page.evaluate((id) => [...document.querySelectorAll("#" + id + " option")].map((o) => { const r = o.getBoundingClientRect(); return [r.left, r.top, r.width, r.height]; }), id);
  return rects.map(([l, t, w, h]: number[]) => {
    if (!w || !h) return null;
    let best: number[] | null = null;
    for (let y = Math.ceil(t) + 1; y < t + h - 1; y++) for (let x = Math.ceil(l) + 2; x < l + w - 2; x++) { const c = img.at(x, y); if (!best || c[0]! + c[1]! + c[2]! < best[0]! + best[1]! + best[2]!) best = c; }
    return best ? "rgb(" + best.join(", ") + ")" : null;
  });
};
const rows: any = {};
for (const id of ["menu", "list", "menuStatic", "listStatic", "listNative", "menuAuto", "menuBare"]) rows[id] = { before: await read(id) };
rows.list.before.paint = await paint("list", "before");
rows.listStatic.before.paint = await paint("listStatic", "before-static");
// the resolver's disabled state: the real property, then a layout read
await page.evaluate(() => { for (const id of ["menu", "list", "listNative"]) (document.getElementById(id) as HTMLSelectElement).disabled = true; void document.body.offsetHeight; });
for (const id of ["menu", "list", "listNative"]) rows[id].after = await read(id);
rows.list.after.paint = await paint("list", "after");
rows.listNative.after.paint = await paint("listNative", "after-native");
// a later style change elsewhere in the document (a full recalc of the root's inherited style)
await page.evaluate(() => { document.documentElement.style.setProperty("color", "rgb(0, 0, 1)"); void document.body.offsetHeight; });
for (const id of ["menu", "list"]) rows[id].afterRecalc = await read(id);
await browser.close();
writeFileSync(join(out, "result.json"), JSON.stringify(rows, null, 1));
console.log(JSON.stringify(rows, null, 1));
