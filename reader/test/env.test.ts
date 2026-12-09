import { expect, test } from "bun:test";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

test("CSS Environment Variables Level 1: env(name, fallback) resolves in lengths and calc()", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-env-"));
  const file = join(dir, "env.html");
  writeFileSync(
    file,
    `<!doctype html><html><head><style>
      .bar {
        padding-bottom: calc(16px + env(safe-area-inset-bottom, 4px));
        margin-top: env(custom-not-defined, 10px);
        left: env(safe-area-inset-left);
      }
    </style></head><body><div class="bar">ok</div></body></html>`,
  );
  const { page } = readPage(file, { viewport: { width: 390, height: 844 }, states: false });
  const bar = (page.root.children as any[]).find((c) => c.tag === "body")?.children?.find((c: any) => c.attrs?.class === "bar");
  expect(bar.style["padding-bottom"]).toBe("calc(16px)");
  expect(bar.style["margin-top"]).toBe("10px");
  expect(bar.style["left"]).toBe("0px");
});
