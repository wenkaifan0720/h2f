import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { CHROME } from "./src/paths.ts";
import { resolvePage } from "./src/resolve.ts";

test("inpage.js parses all JSX protocol v2 data-h2f-* attributes and strips them from serialized SVG markup", async () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-resolver-jsx-v2-"));
  try {
    const html = join(dir, "index.html");
    writeFileSync(
      html,
      `<!doctype html>
<html>
<head><meta charset="utf-8"><style>body { margin: 0; font-family: sans-serif; }</style></head>
<body>
  <div class="list" data-h2f-list="PLANS" data-h2f-repeat="PLANS">
    <div class="card"
      layer-name="PricingCard"
      data-h2f-component="PricingCard>GlassCard"
      data-h2f-props='{"title":"Pro","price":"$29","featured":true}'
      data-h2f-callbacks="onSelect"
      data-h2f-callback="onSelect"
      data-h2f-item="PLANS:0"
      data-h2f-source="components/PricingCard.tsx">
      <svg class="icon"
        data-h2f-slot="icon"
        data-h2f-component="StarIcon"
        data-h2f-props='{"size":16}'
        width="16" height="16" viewBox="0 0 24 24">
        <path d="M12 2l3 7h7l-5.5 4 2 7L12 16l-6.5 4 2-7L2 9h7z" fill="#6366f1" />
      </svg>
      <span class="body" data-h2f-slot="children">Pro plan</span>
      <button class="foot" data-h2f-slot="footer">Choose</button>
    </div>
  </div>
</body>
</html>`,
    );

    const browser = await chromium.launch({ executablePath: CHROME, headless: true });
    try {
      await resolvePage(browser, { html, out: dir, widths: [390], faces: [], scriptsOff: true, states: false });
    } finally {
      await browser.close();
    }

    const page = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
    const find = (n: any, cls: string): any =>
      n?.attrs?.class === cls ? n : (n?.children ?? []).map((c: any) => find(c, cls)).find(Boolean);

    const list = find(page.root, "list");
    expect(list.component).toEqual({ repeat: "PLANS" });

    const card = find(page.root, "card");
    expect(card.name).toBe("PricingCard");
    expect(card.callback).toBe("onSelect");
    expect(card.component).toEqual({
      name: "PricingCard",
      chain: ["PricingCard", "GlassCard"],
      props: { title: "Pro", price: "$29", featured: true },
      callbacks: ["onSelect"],
      itemOf: "PLANS:0",
      sourceModule: "components/PricingCard.tsx",
    });

    const icon = find(page.root, "icon");
    expect(icon.component).toEqual({
      name: "StarIcon",
      props: { size: 16 },
      slot: "icon",
    });
    expect(icon.svg).toContain("<svg");
    expect(icon.svg).not.toContain("data-h2f-");

    const body = find(page.root, "body");
    expect(body.component).toEqual({ slot: "children" });

    const foot = find(page.root, "foot");
    expect(foot.component).toEqual({ slot: "footer" });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 120000);
