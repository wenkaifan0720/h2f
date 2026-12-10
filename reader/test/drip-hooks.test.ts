import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

describe("Drip Design Bench chrome hooks & h2f-board contract", () => {
  test("preserves data-h2f-hook, data-h2f-hook-attrs, <icon> attrs, and h2f-board root", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-reader-drip-hooks-"));
    try {
      const htmlPath = join(dir, "screen.html");
      writeFileSync(
        htmlPath,
        `<!doctype html><html><head><meta charset="utf-8"><style>
          html,body{margin:0;padding:0;font-family:system-ui,sans-serif}
          .head{display:flex;align-items:center;justify-content:space-between;padding:12px 16px}
          @media (prefers-color-scheme: dark){body{background:#111;color:#fff}}
        </style></head><body>
          <div id="h2f-board" style="width:100%;height:844px;display:flex;flex-direction:column;position:relative;overflow:clip">
            <div class="screen" style="width:100%;height:100%;display:flex;flex-direction:column;position:relative;background:#fff;">
              <status-bar data-h2f-hook="status-bar" data-h2f-hook-attrs='{"tone":"dark"}' style="display:block;height:62px;flex-shrink:0;position:relative;"></status-bar>
              <div class="head">
                <h1>Portfolio</h1>
                <icon data-h2f-hook="icon" data-h2f-hook-attrs='{"name":"bell","size":"20"}' name="bell" size="20" style="display:inline-block;width:20px;height:20px;flex-shrink:0;"></icon>
              </div>
              <tab-bar data-h2f-hook="tab-bar" data-h2f-hook-attrs='{"active":"home"}' style="display:block;position:absolute;left:0px;right:0px;bottom:0px;height:83px;"></tab-bar>
              <home-indicator data-h2f-hook="home-indicator" data-h2f-hook-attrs='{}' style="display:block;position:absolute;left:0px;right:0px;bottom:8px;height:5px;"></home-indicator>
            </div>
          </div>
        </body></html>`,
      );

      const { page, messages } = readPage(htmlPath, {
        viewport: { width: 390, height: 844 },
        siteRoot: dir,
        widths: [],
        ranges: true,
        states: true,
      });

      expect(messages.items?.length ?? 0).toBe(0);
      expect(page.viewport).toEqual({ width: 390, height: 844 });

      const hooks: Array<{ tag: string; hookTag: string; attrs: Record<string, string>; elAttrs: Record<string, string> }> = [];
      const walk = (n: any) => {
        if (!n || typeof n !== "object") return;
        if (n.hook) hooks.push({ tag: n.tag, hookTag: n.hook.tag, attrs: n.hook.attrs, elAttrs: n.attrs ?? {} });
        for (const c of n.children ?? []) walk(c);
      };
      walk(page.root);

      expect(hooks.map((h) => h.hookTag)).toEqual(["status-bar", "icon", "tab-bar", "home-indicator"]);
      expect(hooks[0]!.attrs).toEqual({ tone: "dark" });
      expect(hooks[1]!.attrs).toEqual({ name: "bell", size: "20" });
      expect(hooks[1]!.elAttrs).toMatchObject({ name: "bell", size: "20" });
      expect(hooks[2]!.attrs).toEqual({ active: "home" });
      expect(hooks[3]!.attrs).toEqual({});
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
