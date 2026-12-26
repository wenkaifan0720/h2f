// Phase 6C-P5: explicit out-of-bounds grid-column placement inside container query estimation.
import { describe, expect, test } from "bun:test";
import { readHtml } from "../src/build.ts";

describe("Phase 6C-P5 — container.ts out-of-bounds grid-column placement", () => {
  test("does not crash when grid-column-start exceeds explicit grid-template-columns count", () => {
    const html = `<!doctype html><html><head><style>
      .grid {
        display: grid;
        grid-template-columns: auto 1fr;
        container-type: inline-size;
        width: 400px;
      }
      .oob1 { grid-column: 5 / 6; }
      .oob2 { grid-column: 5 / span 2; }
      .oob3 { grid-column: -10 / -9; }
      @container (min-width: 100px) {
        .oob1 { color: red; }
      }
    </style></head><body>
      <div class="grid">
        <div class="oob1">A</div>
        <div class="oob2">B</div>
        <div class="oob3">C</div>
      </div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 300 }, widths: [400] });
    expect(page.root).toBeDefined();
  });
});
