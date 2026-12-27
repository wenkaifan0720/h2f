import { describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readHtml, readPage } from "../src/build";

function findByAttrId(node: any, id: string): any {
  if (!node) return null;
  if (node.attrs?.id === id) return node;
  for (const child of node.children ?? []) {
    const hit = findByAttrId(child, id);
    if (hit) return hit;
  }
  return null;
}

describe("Phase 6C-P2 — JSX provenance gate & module-qualified component metadata", () => {
  test("preserves standalone data-h2f-slot-owner, frames, bind, and cond metadata", () => {
    const html = `<!doctype html><html><body>
      <div id="slot-only" data-h2f-slot-owner="Shell">Slot body</div>
      <div id="frames-only" data-h2f-frames='[{"name":"Card","props":{"tone":"info"},"callbacks":[]}]'>Framed</div>
      <div id="bind-only" data-h2f-bind='{"text":"title"}'>Bound text</div>
      <div id="cond-only" data-h2f-cond='["showBanner"]'>Conditional</div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 390, height: 844 }, states: false, ranges: false });

    const slotOnly = findByAttrId(page.root, "slot-only");
    expect(slotOnly?.component?.slotOwner).toBe("Shell");

    const framesOnly = findByAttrId(page.root, "frames-only");
    expect(framesOnly?.component?.frames).toEqual([{ name: "Card", props: { tone: "info" }, callbacks: [] }]);

    const bindOnly = findByAttrId(page.root, "bind-only");
    expect(bindOnly?.component?.bind).toEqual({ text: "title" });

    const condOnly = findByAttrId(page.root, "cond-only");
    expect(condOnly?.component?.cond).toEqual(["showBanner"]);
  });

  test("same-named components exported from different modules do not overwrite each other in page.components", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-p6c-p2-"));
    try {
      mkdirSync(join(dir, "ui"), { recursive: true });
      mkdirSync(join(dir, "admin"), { recursive: true });
      writeFileSync(
        join(dir, "ui/Badge.tsx"),
        `export function Badge({ label = "UI" }: { label?: string }) {
          return <span style={{ padding: "4px 8px", background: "#dbeafe" }}>{label}</span>;
        }\n`,
      );
      writeFileSync(
        join(dir, "admin/Badge.tsx"),
        `export function Badge({ severity = "high", onDismiss }: { severity?: string; onDismiss?: () => void }) {
          return <button onClick={onDismiss} style={{ padding: "4px 8px", background: "#fee2e2" }}>{severity}</button>;
        }\n`,
      );
      writeFileSync(
        join(dir, "Page.tsx"),
        `import { Badge as UiBadge } from "./ui/Badge";
        import { Badge as AdminBadge } from "./admin/Badge";
        export default function Page() {
          return <div><UiBadge label="Info" /><AdminBadge severity="crit" /></div>;
        }\n`,
      );

      const { page } = readPage(join(dir, "Page.tsx"), {
        siteRoot: dir,
        viewport: { width: 390, height: 844 },
        states: false,
        ranges: false,
      });

      expect(page.components).toBeDefined();
      expect(page.components["ui/Badge.tsx#Badge"]).toEqual({
        props: ["label"],
        callbacks: [],
        source: "ui/Badge.tsx",
        defaults: { label: "UI" },
        propTypes: { label: "string" },
      });
      expect(page.components["admin/Badge.tsx#Badge"]).toEqual({
        props: ["severity", "onDismiss"],
        callbacks: ["onDismiss"],
        source: "admin/Badge.tsx",
        defaults: { severity: "high" },
        propTypes: { severity: "string", onDismiss: "callback" },
      });
      // Unique components keep bare keys for backward compatibility.
      expect(page.components["Page"]).toBeDefined();
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
