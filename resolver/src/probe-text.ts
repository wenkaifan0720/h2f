/**
 * Debug hook (H2F_PROBE=<id>@<width>, M3 sub-pixel drift): for one element, its box, the computed font longhands, the
 * line rects and word widths of each text node under it, and the platform fonts Chrome used (CDP), on stderr as
 * "PROBE <label> {...}". Called by resolve.ts (the original) and rebuild.ts (page.json alone) at that width.
 */
import type { CDPSession, Page } from "playwright-core";

export const probeWanted = (w: number): string | null => {
  const m = /^(e\d+)@(\d+)$/.exec(process.env.H2F_PROBE ?? "");
  return m && Number(m[2]) === w ? m[1]! : null;
};

export async function probeText(page: Page, cdp: CDPSession, id: string, label: string) {
  const r = await page.evaluate((id) => {
    const el = document.querySelector(`[data-h2f-id="${id}"]`);
    if (!el) return null;
    const cs = getComputedStyle(el);
    const out: any = { box: el.getBoundingClientRect().toJSON(), cs: {}, runs: [] };
    for (const p of ["font-family", "font-size", "font-weight", "font-stretch", "font-style", "letter-spacing", "word-spacing", "font-kerning", "font-feature-settings", "font-variation-settings", "font-optical-sizing", "font-synthesis", "text-rendering", "quotes", "width", "padding-left", "padding-right", "white-space"])
      out.cs[p] = cs.getPropertyValue(p);
    out.before = getComputedStyle(el, "::before").content;
    out.after = getComputedStyle(el, "::after").content;
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let n: Node | null; (n = walker.nextNode()); ) {
      const rg = document.createRange();
      rg.selectNodeContents(n);
      const lines = Array.from(rg.getClientRects()).map((q) => [q.x, q.y, q.width, q.height].map((v) => +v.toFixed(4)));
      const t = n.textContent ?? "";
      const words: Array<[string, number]> = [];
      for (const m of t.matchAll(/\S+/g)) {
        const w = document.createRange();
        w.setStart(n, m.index!);
        w.setEnd(n, m.index! + m[0].length);
        words.push([m[0], +w.getBoundingClientRect().width.toFixed(4)]);
      }
      out.runs.push({ text: JSON.stringify(t), lines, words });
    }
    out.faces = Array.from((document as any).fonts as Iterable<any>).filter((f) => f.status === "loaded").map((f) => `${f.family} ${f.weight} ${f.style} ${f.stretch}`);
    return out;
  }, id);
  // H2F_PROBE_BISECT=1: each inline-style property of the element and its ancestors dropped in turn, and what that does
  // to the width of the element's last word
  let bisect: unknown = null;
  if (process.env.H2F_PROBE_BISECT)
    bisect = await page.evaluate((id) => {
      const el = document.querySelector(`[data-h2f-id="${id}"]`) as HTMLElement;
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      const n = walker.nextNode()!;
      const t = n.textContent ?? "";
      const m = [...t.matchAll(/\S+/g)].pop()!;
      // the last word's width and the element's height
      const width = () => { const r = document.createRange(); r.setStart(n, m.index!); r.setEnd(n, m.index! + m[0].length); return `${+r.getBoundingClientRect().width.toFixed(4)}/${+el.getBoundingClientRect().height.toFixed(4)}`; };
      const base = width();
      const out: string[] = [];
      for (let e: HTMLElement | null = el, depth = 0; e && depth < 12; e = e.parentElement, depth++) {
        const props = Array.from(e.style);
        for (const p of props) {
          const v = e.style.getPropertyValue(p), pr = e.style.getPropertyPriority(p);
          e.style.removeProperty(p);
          const w = width();
          e.style.setProperty(p, v, pr);
          if (w !== base) out.push(`${e.getAttribute("data-h2f-id")} ${p}: ${v} -> ${w}`);
        }
      }
      return { base, word: m[0], changes: out };
    }, id);
  let fonts: unknown = null;
  try {
    await cdp.send("DOM.enable").catch(() => {});
    await cdp.send("CSS.enable").catch(() => {});
    const { root } = (await cdp.send("DOM.getDocument", { depth: 0 })) as any;
    const { nodeId } = (await cdp.send("DOM.querySelector", { nodeId: root.nodeId, selector: `[data-h2f-id="${id}"]` })) as any;
    fonts = ((await cdp.send("CSS.getPlatformFontsForNode", { nodeId })) as any).fonts;
  } catch (e) {
    fonts = String(e);
  }
  console.error(`PROBE ${label} ${JSON.stringify({ ...r, fonts, bisect })}`);
}
