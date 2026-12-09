// A ::before/::after a width range hides (display: none, content none): the range entry is content none, as the
// resolver writes it (resolve.ts range pass; the states pass does the same for a condition). Probed in Chrome 156 on a
// dev page: .top::before { display: none } at min-width 1024px draws no box there.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const pseudos = (html: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-pseudo-ranges-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    const page = (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, widths: [390, 768, 1440], states: false }) as any).page;
    const out: Record<string, any> = {};
    const walk = (n: any) => { if (n.pseudo) for (const [k, p] of Object.entries<any>(n.pseudo)) out[n.attrs.class + "::" + k] = p.ranges.map((r: any) => ({ min: r.min, max: r.max, style: r.style })); for (const c of n.children ?? []) walk(c); };
    walk(page.root);
    return out;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("a pseudo-element hidden in a width range gets content none there", () => {
  const got = pseudos(`<!doctype html><style>
    .top::before { content: ""; position: absolute; inset: 0 }
    @media (min-width: 1024px) { .top::before { display: none } }
    .b::before { content: "B" }
    @media (min-width: 1024px) { .b::before { content: none } }
    @media (max-width: 1023px) { .c::before { content: "C" } }
    .d::after { content: "D" }
    @media (min-width: 600px) and (max-width: 900px) { .d::after { display: none } }
    .e::before { content: "E"; color: rgb(0, 0, 255) }
    @media (min-width: 1024px) { .e::before { color: rgb(0, 128, 0) } }
  </style><div class="top">t</div><div class="b">b</div><div class="c">c</div><div class="d">d</div><div class="e">e</div>`);
  expect(got["top::before"]).toEqual([{ min: 1024, max: null, style: { content: "none" } }]);
  expect(got["b::before"]).toEqual([{ min: 1024, max: null, style: { content: "none" } }]);
  expect(got["c::before"]).toEqual([{ min: 1024, max: null, style: { content: "none" } }]);
  expect(got["d::after"]).toEqual([{ min: 600, max: 900, style: { content: "none" } }]);
  expect(got["e::before"]).toEqual([{ min: 1024, max: null, style: { color: "rgb(0, 128, 0)" } }]);
});
