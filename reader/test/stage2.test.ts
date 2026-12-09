import { describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readStyledSource } from "../src/stage2/build.ts";
import { StyledSourceIndex } from "../src/stage2/eval.ts";

const REQUIRED_TOP_KEYS = [
  "format",
  "profile",
  "document",
  "resources",
  "scopes",
  "nodes",
  "sheets",
  "rules",
  "declarations",
  "conditions",
  "values",
  "styles",
  "bindings",
  "registrations",
  "pseudos",
  "inputs",
  "requests",
  "provisionalUses",
  "rememberedOwners",
  "overlays",
].sort();

describe("stage2 styled-source/0.2", () => {
  test("Milestone 1 thread page: root, styled box, padding box, text, @media, CSS variable", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-stage2-thread-"));
    try {
      const htmlPath = join(dir, "thread.html");
      const html = `<!doctype html>
<html lang="en">
<head>
<style>
:root { --accent: #1d4ed8; }
.card { background-color: #f8fafc; }
.inset { padding: 16px; }
.spacer { width: 24px; height: 24px; }
.greeting { color: var(--accent); font-size: 16px; }
@media (min-width: 600px) {
  .card { background-color: #e2e8f0; }
}
</style>
</head>
<body>
  <section class="card">
    <div class="inset">
      <p class="greeting">Hello &amp; welcome</p>
      <div class="spacer"></div>
    </div>
  </section>
</body>
</html>`;
      writeFileSync(htmlPath, html, "utf8");
      const rawBuf = Buffer.from(html, "utf8");

      const { styledSource, defaults } = readStyledSource(htmlPath);
      expect(styledSource.format).toBe("h2f.styled-source/0.2");
      expect(Object.keys(styledSource).sort()).toEqual(REQUIRED_TOP_KEYS);

      const idx = new StyledSourceIndex(styledSource, defaults);

      // Verify unique IDs across all tables.
      for (const k of ["nodes", "pseudos", "resources", "scopes", "conditions", "declarations", "bindings", "requests", "inputs", "values", "rules", "sheets", "registrations"] as const) {
        const ids = styledSource[k].map((r: { id: string }) => r.id);
        expect(new Set(ids).size).toBe(ids.length);
      }

      // Verify exact UTF-16 -> UTF-8 text map including `&amp;` (5 source bytes -> 1 UTF-16 unit).
      const greetingText = styledSource.nodes.find((n) => n.kind === "text" && n.text.includes("Hello & welcome"));
      expect(greetingText).toBeDefined();
      if (greetingText && greetingText.kind === "text") {
        expect(greetingText.text).toBe("Hello & welcome");
        const ampSeg = greetingText.map.find((s) => s.utf16[0] === 6 && s.utf16[1] === 7);
        expect(ampSeg).toBeDefined();
        expect(rawBuf.subarray(ampSeg!.source.bytes[0], ampSeg!.source.bytes[1]).toString("utf8")).toBe("&amp;");
      }

      // Verify CSS variable binding & exact use span.
      const accentBinding = styledSource.bindings.find((b) => b.name === "--accent");
      expect(accentBinding).toBeDefined();
      expect(accentBinding!.uses.length).toBe(1);
      const useSpan = accentBinding!.uses[0]!.span;
      expect(rawBuf.subarray(useSpan.bytes[0], useSpan.bytes[1]).toString("utf8")).toBe("var(--accent)");

      // Verify symbolic @media (min-width: 600px) condition is kept, not sampled.
      const cardEl = styledSource.nodes.find(
        (n) => n.kind === "element" && n.attributes.some((a) => a.name === "class" && a.value === "card"),
      );
      expect(cardEl).toBeDefined();
      expect(idx.resolveProperty(cardEl!.id, "background-color", { viewportWidth: 390, viewportHeight: 844 })).toBe("rgb(248, 250, 252)");
      expect(idx.resolveProperty(cardEl!.id, "background-color", { viewportWidth: 600, viewportHeight: 844 })).toBe("rgb(226, 232, 240)");

      // Verify var(--accent) resolves through binding on .greeting.
      const greetingEl = styledSource.nodes.find(
        (n) => n.kind === "element" && n.attributes.some((a) => a.name === "class" && a.value === "greeting"),
      );
      expect(greetingEl).toBeDefined();
      expect(idx.resolveProperty(greetingEl!.id, "color", { viewportWidth: 390, viewportHeight: 844 })).toBe("#1d4ed8");

      // Verify shorthand padding: 16px expanded to 4 physical longhands with expandedFrom set.
      const insetEl = styledSource.nodes.find(
        (n) => n.kind === "element" && n.attributes.some((a) => a.name === "class" && a.value === "inset"),
      );
      expect(insetEl).toBeDefined();
      for (const side of ["padding-top", "padding-right", "padding-bottom", "padding-left"]) {
        expect(idx.resolveProperty(insetEl!.id, side, { viewportWidth: 390, viewportHeight: 844 })).toBe("16px");
      }
      const padDecls = styledSource.declarations.filter((d) => d.attached === insetEl!.id && d.property === "padding-top");
      expect(padDecls.length).toBe(1);
      expect(padDecls[0]!.expandedFrom).not.toBeNull();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("Handles @media, @container, :hover, ::before, and shadowed CSS variables", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-stage2-sample-"));
    try {
      const htmlPath = join(dir, "sample.html");
      const html = `<!doctype html><html lang="en"><head><style>:root{--ink:#123456}body{color:var(--ink)}main{--ink:#246824;container-type:inline-size;width:260px}.item{color:var(--ink);white-space:pre-wrap}@media (min-width:600px){.item{background-color:#fedcba}}@container (min-width:240px){.item{letter-spacing:2px}}.item:hover{opacity:0.5}.item::before{content:"•"}</style></head><body><main><span class="item"> A  &amp;  B\n C </span></main></body></html>`;
      writeFileSync(htmlPath, html, "utf8");
      const { styledSource, defaults } = readStyledSource(htmlPath);
      const idx = new StyledSourceIndex(styledSource, defaults);

      const itemEl = styledSource.nodes.find(
        (n) => n.kind === "element" && n.attributes.some((a) => a.name === "class" && a.value === "item"),
      )!;
      const bodyEl = styledSource.nodes.find((n) => n.kind === "element" && n.name === "body")!;

      // Shadowed --ink bindings keep distinct IDs and distinct resolved values.
      expect(idx.resolveProperty(bodyEl.id, "color", { viewportWidth: 390, viewportHeight: 600 })).toBe("#123456");
      expect(idx.resolveProperty(itemEl.id, "color", { viewportWidth: 390, viewportHeight: 600 })).toBe("#246824");
      expect(styledSource.bindings.filter((b) => b.name === "--ink").length).toBe(2);

      // @container evaluates three-valued: unknown when containerWidth absent, true at 240, false at 239.
      const containerCond = styledSource.conditions.find((c) => c.test.kind === "container")!;
      expect(idx.evalCondition(containerCond.id, { viewportWidth: 390, viewportHeight: 600 })).toBe("unknown");
      expect(
        idx.evalCondition(containerCond.id, {
          viewportWidth: 390,
          viewportHeight: 600,
          containerWidth: new Map([[itemEl.id, 239]]),
        }),
      ).toBe(false);
      expect(
        idx.evalCondition(containerCond.id, {
          viewportWidth: 390,
          viewportHeight: 600,
          containerWidth: new Map([[itemEl.id, 240]]),
        }),
      ).toBe(true);

      // :hover state condition
      expect(idx.resolveProperty(itemEl.id, "opacity", { viewportWidth: 390, viewportHeight: 600 })).toBe("1");
      expect(
        idx.resolveProperty(itemEl.id, "opacity", {
          viewportWidth: 390,
          viewportHeight: 600,
          activeStates: new Set([`${itemEl.id}:hover`]),
        }),
      ).toBe("0.5");

      // ::before pseudo record
      const before = styledSource.pseudos.find((p) => p.origin === itemEl.id && p.slot === "before");
      expect(before).toBeDefined();
      expect(before!.content.length).toBe(1);

      // Declaration spans lie strictly within rule spans
      for (const d of styledSource.declarations) {
        const r = idx.rules.get(d.rule)!;
        expect(d.span.bytes[0]).toBeGreaterThanOrEqual(r.span.bytes[0]);
        expect(d.span.bytes[1]).toBeLessThanOrEqual(r.span.bytes[1]);
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
