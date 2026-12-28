import { describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPageAsync } from "../src/build.ts";
import { JsxValidationError, lowerJsxSource } from "../src/jsx/index.ts";
import { mediaMatches } from "../src/media.ts";
import { Messages } from "../src/messages.ts";

async function read(source: string) {
  const siteRoot = mkdtempSync(join(tmpdir(), "h2f-guards-"));
  try {
    const file = join(siteRoot, "Page.tsx");
    writeFileSync(file, source);
    const { page } = await readPageAsync(file, { siteRoot, viewport: { width: 390, height: 844 } });
    const nodes = new Map<string, any>();
    function walk(node: any) {
      if (node.attrs?.id) nodes.set(node.attrs.id, node);
      for (const child of node.children ?? []) walk(child);
    }
    walk(page.root);
    return { page, byId: (id: string) => nodes.get(id) };
  } finally {
    rmSync(siteRoot, { recursive: true, force: true });
  }
}

describe("JSX handler control flow", () => {
  test("short circuits, nested returns and switch completion preserve only reachable effects", async () => {
    const { byId } = await read(`
      function Row({onPress}: any) { return <button id="forward" onClick={() => onPress()}/>; }
      export default function Page({onBuy, onSave}: any) {
        const allowed = false;
        return <main>
          <button id="and" onClick={() => allowed && onBuy(7)} />
          <button id="or" onClick={() => true || onBuy(7)} />
          <button id="coalesce" onClick={() => 0 ?? onBuy(7)} />
          <button id="early" onClick={() => { if (!allowed) { { return; } } onSave(8); }} />
          <button id="nested" onClick={() => { if (allowed) onBuy(7); else { return onSave(9); } onBuy(10); }} />
          <button id="switch" onClick={() => { switch (allowed) { case false: return; default: break; } onBuy(1); }} />
          <button id="optional" onClick={() => onSave && onSave(11)} />
          <button id="fallback" onClick={() => allowed || onSave(12)} />
          <button id="nullish" onClick={() => null ?? onSave(13)} />
          <button id="short" onClick={(e) => { if (true || e.target.checked) return onSave(14); }} />
          <button id="alias" onClick={() => { const save = onSave; save && save(15); }} />
          <Row onPress={() => { if (!allowed) return; onBuy(1); }} />
        </main>;
      }`);
    for (const id of ["and", "or", "coalesce", "early", "switch", "forward"]) {
      expect(byId(id).events).toBeUndefined();
      expect(byId(id).callback).toBeUndefined();
    }
    for (const [id, value] of Object.entries({ nested: 9, optional: 11, fallback: 12, nullish: 13, short: 14, alias: 15 })) {
      expect(byId(id).events).toEqual([{ event: "click", callback: "onSave", args: [{ type: "number", value }], hops: [] }]);
    }
  });

  test("unknown guards cannot silently choose either branch or fall through", () => {
    for (const body of [
      "missing || onBuy(7)",
      "e.target.checked && onBuy(7)",
      "{ if (runtimeCheck()) return; onBuy(7); }",
      "e.target.value ? onBuy(7) : onBuy(8)",
      "onSave && onBuy(7)",
      "{ if (onSave) onBuy(7); }",
      "{ const skip = e.metaKey; if (skip) return; onBuy(7); }",
      "{ if (disabled) return; onBuy(7); }",
      "{ const skip = !disabled; if (skip) onBuy(7); }",
      "{ const skip = !onSave; if (skip) return; onBuy(7); }",
    ]) {
      const source = `export default function Page({ onBuy, onSave, disabled }: any) { return <button onClick={(e) => ${body}}/>; }`;
      expect(() => lowerJsxSource(source, "/tmp/audit/Page.tsx", { siteRoot: "/tmp/audit" })).toThrow(JsxValidationError);
    }
  });

  test("a derived guard keeps the dependency of its initializer across lexical scopes", async () => {
    for (const expr of ["disabled", "disabled || false", "!disabled", "onSave != null"]) {
      const source = `export default function Page({disabled, onSave, onBuy}: any) {
        const skip = ${expr};
        return <button onClick={() => { const prevent = skip; if (prevent) return; onBuy(7); }}/>;
      }`;
      expect(() => lowerJsxSource(source, "/tmp/audit/Page.tsx", { siteRoot: "/tmp/audit" })).toThrow(JsxValidationError);
    }
    const { byId } = await read(`
      export default function Page(props: any) {
        const missing = props.disabled;
        const skip = false && missing;
        return <button id="shadow" onClick={() => { const missing = true; if (skip || !missing) return; props.onSave(4); }} />;
      }`);
    expect(byId("shadow").events[0].callback).toBe("onSave");
  });

  test("each actor retains its ordered writes including repeated keys and snapshot reads", async () => {
    const { page, byId } = await read(`
      import { useState } from "react";
      export default function Page({onOpen}: any) {
        const [open, setOpen] = useState(false);
        const [tab, setTab] = useState("a");
        return <main>
          <button id="order" onClick={() => { setTab("b"); setOpen(v => !v); setTab("c"); setOpen(v => !v); onOpen("sheet", 3); }} />
          <button id="direct" onClick={() => { setOpen(!open); setOpen(!open); }} />
          <button id="skip" onClick={() => { if (true) return; setTab("d"); }} />
          {open && <p>Open</p>}<p>{tab}</p>
        </main>;
      }`);
    const order = byId("order");
    expect(order.events[0].args.map((a: any) => a.value)).toEqual(["sheet", 3]);
    expect(JSON.parse(order.attrs["data-h2f-set"])).toEqual([
      { control: "h2f-state-2-1", op: "check" },
      { control: "h2f-state-1", op: "toggle" },
      { control: "h2f-state-2-2", op: "check" },
      { control: "h2f-state-1", op: "toggle" },
    ]);
    const direct = byId("direct");
    expect(JSON.parse(direct.attrs["data-h2f-set"])).toEqual(Array(2).fill({ control: "h2f-state-1", op: "toggle", snapshot: true }));
    expect(page.openers[page.componentStates[0].values[0].key]).toEqual([order.id, direct.id]);
    expect(byId("skip").attrs["data-h2f-set"]).toBeUndefined();
    expect(page.componentStates[1].values.map((v: any) => v.value)).toEqual(["a", "b", "c"]);
  });
});

describe("color depth", () => {
  for (const deferHeightQueries of [false, true]) {
    test(`exact, prefixed and range features use eight bits (defer height = ${deferHeightQueries})`, () => {
      const messages = new Messages();
      const matches = (q: string) => mediaMatches(q, { width: 390, height: 844, deferHeightQueries }, messages);
      expect(matches("(color)")).toBe(true);
      for (const n of [0, 4, 8, 10]) {
        expect(matches(`(color: ${n})`)).toBe(n === 8);
        expect(matches(`(min-color: ${n})`)).toBe(8 >= n);
        expect(matches(`(max-color: ${n})`)).toBe(8 <= n);
        expect(matches(`(color = ${n})`)).toBe(n === 8);
        expect(matches(`(${n} < color)`)).toBe(n < 8);
        expect(matches(`(color <= ${n})`)).toBe(8 <= n);
      }
      expect(matches("(4 < color <= 8)")).toBe(true);
      expect(matches("(10 >= color > 8)")).toBe(false);
      expect(matches("(color: 8px)")).toBe(false);
      expect(matches("(min-color: 4.5)")).toBe(false);
      expect(messages.list).toEqual([]);
    });
  }
});
