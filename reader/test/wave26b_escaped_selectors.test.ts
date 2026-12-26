// Wave 26B tests: lossless CSS selector stringification for Tailwind v4 escaped
// class names (`/`, `#`, `[`, `]`, `:`, etc.) in state discovery (`peer-checked/*`,
// `group-hover/*`, arbitrary hex/opacity classes).
import { describe, expect, test } from "bun:test";
import { readHtml } from "../src/build.ts";
import { compileList } from "../src/selectors.ts";
import { analysePart } from "../src/states.ts";

function findById(node: any, id: string): any {
  if (!node || typeof node !== "object") return null;
  if (node.attrs?.id === id) return node;
  for (const c of node.children ?? []) {
    const hit = findById(c, id);
    if (hit) return hit;
  }
  return null;
}

describe("Wave 26B — escaped Tailwind v4 selector round-trip & state discovery", () => {
  test("compileList preserves CSS escapes for `/`, `#`, `[`, `]`, and `:` in serialized selector text", () => {
    const cases = [
      ":is(:where(.peer\\/t2):checked ~ .peer-checked\\/t2\\:block)",
      ".group\\/card:hover .group-hover\\/card\\:bg-black\\/50",
      ".hover\\:border-\\[\\#0d9488\\]\\/60:hover",
      ":is(:where(.peer\\/exp):checked ~ .peer-checked\\/exp\\:border-\\[\\#0d9488\\])",
    ];
    for (const sel of cases) {
      const compiled = compileList(sel);
      expect(compiled.dropped).toEqual([]);
      expect(compiled.ok.length).toBe(1);
      const text = compiled.ok[0]!.text;
      const analysed = analysePart(text);
      expect(analysed).not.toBeNull();
      expect(analysed!.unsupported).toBeUndefined();
      // Re-compiling both host and relaxed selectors must succeed with zero drops.
      const rel = compileList(analysed!.relaxed!);
      expect(rel.dropped).toEqual([]);
      expect(rel.ok.length).toBe(1);
      for (const occ of analysed!.occ ?? []) {
        const host = compileList(occ.host);
        expect(host.dropped).toEqual([]);
        expect(host.ok.length).toBe(1);
      }
    }
  });

  test("readHtml discovers Tailwind v4 named-peer `:checked` sibling display toggles and arbitrary hex/opacity hover states", () => {
    const { page } = readHtml(
      `<!doctype html><html><head><style>
        .hidden { display: none; }
        :is(:where(.peer\\/t1):checked ~ .peer-checked\\/t1\\:block) { display: block; }
        :is(:where(.peer\\/t2):checked ~ .peer-checked\\/t2\\:block) { display: block; }
        .card { border: 1px solid #d2e2e1; }
        .hover\\:border-\\[\\#0d9488\\]\\/60:hover { border-color: rgba(13, 148, 136, 0.6); }
      </style></head><body>
        <div>
          <input id="t1" type="radio" name="tabs" checked class="peer/t1">
          <input id="t2" type="radio" name="tabs" class="peer/t2">
          <section id="s1" class="hidden peer-checked/t1:block">Panel 1</section>
          <section id="s2" class="hidden peer-checked/t2:block">Panel 2</section>
          <div id="card" class="card hover:border-[#0d9488]/60">Hover me</div>
        </div>
      </body></html>`,
      { viewport: { width: 800, height: 600 }, widths: [800] },
    );

    const t1 = findById(page.root, "t1");
    const t2 = findById(page.root, "t2");
    const s1 = findById(page.root, "s1");
    const s2 = findById(page.root, "s2");
    const card = findById(page.root, "card");

    expect(s1.style.display).toBe("block");
    expect(s2.style.display).toBe("none");
    expect(s1.states?.[`${t1.id}:not(:checked)`]?.style?.display).toBe("none");
    expect(s1.states?.[`${t2.id}:checked`]?.style?.display).toBe("none");
    expect(s2.states?.[`${t2.id}:checked`]?.style?.display).toBe("block");
    expect(page.stateIndex[`${t2.id}:checked`]).toContain(s2.id);
    expect(card.states?.[`${card.id}:hover`]?.style?.["border-top-color"]).toBe("rgba(13, 148, 136, 0.6)");
  });
});
