import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { CHROME } from "./src/paths.ts";
import { resolvePage } from "./src/resolve.ts";

const itemKey = { path: "item.id", value: 0 };
const frames = [
  { name: "Row", props: { id: 0 }, callbacks: ["onPick"], source: "Row.tsx" },
  { name: "Action", props: {}, callbacks: ["onPress"], owner: "Row", bind: { onPress: "onPick" } },
];
const arg = { type: "number", path: "item.id", value: 0 };
const click = {
  event: "click", callback: "onPick", args: [{ ...arg, from: 0 }, { type: "string", value: "sheet" }],
  hops: [{ owner: "Action", prop: "onPress", args: [arg] }],
};
const state = { state: 1, name: "open", owner: "Row", initial: true, value: true };
const writes = Array(2).fill({ control: "flag", op: "toggle" });
const html = `<!doctype html><html><head>
  <style>:root:has(#flag:checked) .pick { color: red; }</style>
</head><body>
  <button class="pick" data-h2f-component="Row>Action" data-h2f-frames='${JSON.stringify(frames)}'
    data-h2f-item="items:0" data-h2f-key='${JSON.stringify(itemKey)}' data-h2f-owner="Page"
    data-h2f-bind='{"title":"item.title"}' data-h2f-cond='["selected"]'
    data-h2f-set='${JSON.stringify(writes)}' data-h2f-callback="onPick"
    data-h2f-events='${JSON.stringify([click, { ...click, event: "hover" }, { ...click, hops: [{}] }])}'>
    <span class="icon" data-h2f-slot="icon" data-h2f-slot-owner="Row">Select</span>
  </button>
  <input class="flag" type="checkbox" id="flag" checked hidden data-h2f-state='${JSON.stringify(state)}'>
  <button class="invalid" data-h2f-key="oops" data-h2f-frames="{}" data-h2f-bind="[]" data-h2f-events="oops" data-h2f-set="null"></button>
</body></html>`;

function find(n: any, cls: string): any {
  return n.attrs?.class === cls ? n : n.children?.map((c: any) => find(c, cls)).find(Boolean);
}

test("Chrome keeps v3 event arguments, forwarding, identity, and ordered state actions", async () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-resolver-jsx-v3-"));
  const browser = await chromium.launch({ executablePath: CHROME, headless: true });
  try {
    const file = join(dir, "index.html");
    writeFileSync(file, html);
    await resolvePage(browser, { html: file, out: dir, widths: [390], faces: [], scriptsOff: true, states: true });
    const { root, stateIndex } = JSON.parse(readFileSync(join(dir, "page.json"), "utf8"));
    const actor = find(root, "pick");
    expect(actor.component).toEqual({
      name: "Row", chain: ["Row", "Action"], frames, itemOf: "items:0", itemKey, owner: "Page",
      bind: { title: "item.title" }, cond: ["selected"],
    });
    expect(actor.callback).toBe("onPick");
    expect(actor.events).toEqual([click]);
    expect(JSON.parse(actor.attrs["data-h2f-set"])).toEqual(writes);
    expect(find(root, "icon").component).toEqual({ slot: "icon", slotOwner: "Row" });
    expect(find(root, "flag").control.componentState).toEqual(state);
    expect(stateIndex[find(root, "flag").id + ":not(:checked)"]).toContain(actor.id);
    expect(find(root, "invalid").events).toBeUndefined();
    expect(find(root, "invalid").component).toBeUndefined();

    // Inspect the page-level indexes from the in-page build too. The v2
    // writer persists its root and derives its own top-level opener tables.
    const page = await browser.newPage();
    await page.setContent(html);
    await page.addScriptTag({ path: join(import.meta.dir, "src/inpage.js") });
    const built = await page.evaluate(() => {
      const api = (window as any).__h2f;
      api.stamp();
      return api.build({});
    });
    const key = find(built.root, "flag").id + ":not(:checked)";
    const id = find(built.root, "pick").id;
    expect(built.componentStates).toEqual([{ name: "open", owner: "Row", initial: true, values: [{ value: true, key }] }]);
    expect(built.openers).toEqual({ [key]: [id] });
    expect(built.closers).toEqual({ [key]: [id] });
    expect(built.notes.join("\n")).toContain("data-h2f-events");
  } finally {
    await browser.close();
    rmSync(dir, { recursive: true, force: true });
  }
}, 120000);
