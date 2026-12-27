import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { readPageAsync } from "../src/build.ts";
import { JsxValidationError, lowerJsxSource, prepareTailwind } from "../src/jsx/index.ts";

const temps: string[] = [];
beforeAll(async () => {
  await prepareTailwind();
});
afterAll(() => {
  for (const dir of temps) rmSync(dir, { recursive: true, force: true });
});

async function read(files: Record<string, string>) {
  const dir = mkdtempSync(join(tmpdir(), "h2f-jsx-events-"));
  temps.push(dir);
  for (const [name, source] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, name)), { recursive: true });
    writeFileSync(join(dir, name), source);
  }
  const entry = join(dir, Object.keys(files)[0]!);
  return (await readPageAsync(entry, { siteRoot: dir, viewport: { width: 390, height: 844 } })) as { page: any; messages: any };
}

const all = (node: any, out: any[] = []): any[] => {
  if (node.tag) out.push(node);
  for (const child of node.children ?? []) all(child, out);
  return out;
};
const byId = (page: any, id: string) => all(page.root).find((n) => n.attrs?.id === id);
const lower = (source: string) => lowerJsxSource(source, "/tmp/h2f-jsx/Page.tsx", { siteRoot: "/tmp/h2f-jsx" });

describe("JSX event payloads", () => {
  const ROW = `
    type Item = { id: string; slug: string; title: string };
    function Row({ item, onSelect, onOpen }: { item: Item; onSelect?: (id: string) => void; onOpen?: (slug: string) => void }) {
      return <div><button id={"s-" + item.id} onClick={() => onSelect?.(item.id)}>{item.title}</button>
        <button id={"o-" + item.id} onClick={() => onOpen?.(item.slug)}>Open</button></div>;
    }`;

  test("tells the paths two callbacks are called with apart", async () => {
    const { page } = await read({
      "Page.tsx": `${ROW}
        const items = [{ id: "a1", slug: "alpha", title: "Alpha" }, { id: "b2", slug: "beta", title: "Beta" }];
        export default function Page({ onSelect, onOpen }: any) {
          return <main>{items.map((item) => <Row key={item.id} item={item} onSelect={onSelect} onOpen={onOpen} />)}</main>;
        }`,
    });
    const select = byId(page, "s-b2").events[0], open = byId(page, "o-b2").events[0];
    expect(select).toMatchObject({ event: "click", callback: "onSelect" });
    expect(select.args).toEqual([{ path: "item.id", type: "string", value: "b2", from: 0 }]);
    expect(select.hops).toEqual([{ owner: "Row", prop: "onSelect", args: [{ path: "item.id", type: "string", value: "b2" }] }]);
    expect(open.args[0]).toMatchObject({ path: "item.slug", value: "beta" });
    expect(page.components.Row.callbackParams).toEqual({
      onSelect: [{ name: "id", type: "string" }],
      onOpen: [{ name: "slug", type: "string" }],
    });
  });

  test("follows a payload through the handlers of the components around it", async () => {
    const { page } = await read({
      "Page.tsx": `${ROW}
        export default function Page({ onPick }: any) {
          return <main><Row item={{ id: "a1", slug: "alpha", title: "Alpha" }} onSelect={(id) => onPick(id, "list")} /></main>;
        }`,
    });
    const event = byId(page, "s-a1").events[0];
    expect(event.callback).toBe("onPick");
    expect(event.args).toEqual([
      { path: "id", type: "string", value: "a1", from: 0 },
      { type: "string", value: "list" },
    ]);
    // No one handles onOpen: it is still the component's callback, with its payload.
    expect(byId(page, "o-a1").events[0]).toMatchObject({ callback: "onOpen", args: [{ path: "item.slug", value: "alpha" }] });
  });

  test("keeps onChange and onSubmit, and says what the field tells", async () => {
    const { page, messages } = await read({
      "Page.tsx": `export default function Page({ onSearch, onSort, onAgree, onSave }: any) {
        return <form id="f" onSubmit={(e) => { e.preventDefault(); onSave(); }}>
          <input id="q" onChange={(e) => onSearch(e.target.value)} />
          <select id="s" onChange={(e) => onSort(e.currentTarget.value)}><option>New</option></select>
          <input id="c" type="checkbox" onChange={onAgree} />
        </form>;
      }`,
    });
    expect(byId(page, "f").events).toEqual([{ event: "submit", callback: "onSave", args: [], hops: [] }]);
    expect(byId(page, "q").events[0]).toMatchObject({ event: "change", callback: "onSearch", args: [{ path: "event.target.value", type: "event" }] });
    expect(byId(page, "s").events[0].args[0].path).toBe("event.target.value");
    expect(byId(page, "c").events[0]).toMatchObject({ event: "change", callback: "onAgree", args: [{ path: "event", type: "event" }] });
    expect(JSON.stringify(messages.list)).not.toContain("dropped");
  });

  test("says so where a handler cannot be kept", () => {
    const { warnings } = lower(`export default function Page({ onHover, onA, onB }: any) {
      return <div onMouseEnter={onHover}><button onClick={() => { onA(); onB(); }}>x</button></div>;
    }`);
    expect(warnings.join("\n")).toContain('"onMouseEnter"');
    expect(warnings.join("\n")).toContain('bound only "onA"');
  });

  test("keeps the key of every item, whatever their order", async () => {
    const list = (ids: string[]) => read({
      "Page.tsx": `${ROW}
        const items = ${JSON.stringify(ids.map((id) => ({ id, slug: "slug-" + id, title: "T" + id })))};
        export default function Page({ onSelect }: any) {
          return <main>{items.map((item) => <Row key={item.id} item={item} onSelect={onSelect} />)}</main>;
        }`,
    });
    const bindings = async (ids: string[]) => {
      const { page } = await list(ids);
      const rows = all(page.root).filter((n) => n.component?.itemOf);
      return Object.fromEntries(rows.map((r) => [r.component.itemKey.value, all(r).find((n) => n.events).events[0].args[0].value]));
    };
    expect(await bindings(["a", "b", "c"])).toEqual({ a: "a", b: "b", c: "c" });
    expect(await bindings(["c", "a", "b"])).toEqual({ a: "a", b: "b", c: "c" });
    const { page } = await list(["a"]);
    expect(all(page.root).find((n) => n.component?.itemOf).component.itemKey).toEqual({ path: "item.id", value: "a" });
  });

  test("warns of two items with one key", () => {
    const { warnings } = lower(`export default function Page() {
      return <ul>{[{ id: 1 }, { id: 1 }].map((it) => <li key={it.id}>x</li>)}</ul>;
    }`);
    expect(warnings.some((w) => w.includes('have the key "1"'))).toBe(true);
  });
});

describe("bounded component state", () => {
  const fails = (body: string, imports = 'import { useState } from "react";') => {
    try {
      lower(`${imports}\n${body}`);
    } catch (err) {
      return err as JsxValidationError;
    }
    throw new Error("expected the page to be refused:\n" + body);
  };

  test("lowers a flag to a hidden check box the page's own rules read", async () => {
    const { page } = await read({
      "Page.tsx": `import { useState } from "react";
        export default function Page() {
          const [open, setOpen] = useState(false);
          return <main><button id="t" onClick={() => setOpen((v) => !v)}>More</button>{open && <p id="p">Details</p>}</main>;
        }`,
    });
    expect(page.componentStates).toEqual([
      { name: "open", owner: "Page", initial: false, values: [{ value: true, key: expect.stringMatching(/^e\d+:checked$/) }] },
    ]);
    const key = page.componentStates[0].values[0].key;
    expect(page.openers[key]).toEqual([byId(page, "t").id]);
    expect(page.closers[key]).toEqual([byId(page, "t").id]);
    expect(byId(page, "p").style.display).toBe("none");
    expect(page.stateIndex[key]).toContain(byId(page, "p").id);
  });

  test("lowers one of several values to one group, the initial one on", async () => {
    const { page } = await read({
      "Page.tsx": `import { useState } from "react";
        const tabs = [{ id: "home", label: "Home" }, { id: "me", label: "Me" }];
        export default function Page() {
          const [tab, setTab] = useState("home");
          return <main>{tabs.map((t) => <button key={t.id} id={t.id} onClick={() => setTab(t.id)} className={tab === t.id ? "bg-black" : "bg-white"}>{t.label}</button>)}</main>;
        }`,
    });
    const [state] = page.componentStates;
    expect(state).toMatchObject({ name: "tab", initial: "home" });
    expect(state.values.map((v: any) => v.value)).toEqual(["home", "me"]);
    expect(state.values[0].key).toEndWith(":not(:checked)");
    expect(page.openers[state.values[1].key]).toEqual([byId(page, "me").id]);
    expect(byId(page, "home").style["background-color"]).toBe("rgb(0, 0, 0)");
    expect(byId(page, "me").states[state.values[1].key].style["background-color"]).toBe("rgb(0, 0, 0)");
  });

  test("keeps the state of each instance apart, and numbers and null", async () => {
    const { page } = await read({
      "Page.tsx": `import React from "react";
        function Item({ name }: { name: string }) {
          const [open, setOpen] = React.useState(false);
          return <li><button onClick={() => setOpen(!open)}>{name}</button>{open ? <i>on</i> : <b>off</b>}</li>;
        }
        export default function Page() {
          const [step, setStep] = React.useState(1);
          const [pick, setPick] = React.useState(null);
          return <main><ul><Item name="a" /><Item name="b" /></ul>
            <button onClick={() => setStep(2)}>Next</button>{step === 2 && <p>Second</p>}
            <button onClick={() => setPick("x")}>Pick</button>{pick && <p>Picked</p>}</main>;
        }`,
    });
    expect(page.componentStates.map((s: any) => [s.owner, s.name, s.initial])).toEqual([
      ["Page", "step", 1],
      ["Page", "pick", null],
      ["Item", "open", false],
      ["Item", "open", false],
    ]);
  });

  test("a handler can set state and call back", async () => {
    const { page } = await read({
      "Page.tsx": `import { useState } from "react";
        export default function Page({ onLike }: any) {
          const [liked, setLiked] = useState(false);
          return <button id="b" onClick={() => { setLiked((v) => !v); onLike("p1"); }}>{liked ? "Liked" : "Like"}</button>;
        }`,
    });
    const button = byId(page, "b");
    expect(button.events[0]).toMatchObject({ callback: "onLike", args: [{ value: "p1" }] });
    expect(page.openers[page.componentStates[0].values[0].key]).toEqual([button.id]);
  });

  test("a check box its author binds to the state is its control", async () => {
    const { page } = await read({
      "Page.tsx": `import { useState } from "react";
        export default function Page() {
          const [on, setOn] = useState(true);
          return <main><label htmlFor="agree">Agree</label><input id="agree" type="checkbox" checked={on} onChange={() => setOn(!on)} />{on && <p>Yes</p>}</main>;
        }`,
    });
    const input = byId(page, "agree");
    expect(page.componentStates[0].values[0].key).toBe(`${input.id}:not(:checked)`);
    expect(all(page.root).filter((n) => n.tag === "input")).toHaveLength(1);
  });

  test("two states decide about one element only where each alone would", () => {
    const page = (cond: string) => `import { useState } from "react";
      export default function Page() {
        const [a, setA] = useState(false);
        const [b, setB] = useState(false);
        return <main><button onClick={() => setA(!a)}>A</button><button onClick={() => setB(!b)}>B</button>${cond}</main>;
      }`;
    expect(lower(page("{(a || b) && <p>Either</p>}")).html).toContain("Either");
    expect(lower(page("{a && <div>{b && <p>Both</p>}</div>}")).html).toContain("Both");
    expect(lower(page('<p className={a ? "text-red-500" : ""} style={{ background: b ? "red" : "blue" }}>x</p>')).html).toContain("x");
    for (const cond of [
      "{a && b && <p>Both</p>}",
      "{!a && b && <p>One</p>}",
      '<p style={{ color: a ? "red" : b ? "blue" : "black" }}>x</p>',
      '<p className={a ? "bg-red-500" : b ? "bg-blue-500" : "bg-white"}>x</p>',
    ]) {
      const err = fails(page(cond), "");
      expect(err.code, cond).toBe("FORBIDDEN_HOOK");
      expect(err.message, cond).toContain('"a" and "b"');
    }
  });

  test("a page without state is lowered as before", () => {
    const { html } = lower(`export default function Page() { return <main><button>Go</button></main>; }`);
    expect(html).not.toContain("data-h2f-state");
    expect(html).not.toContain("data-h2f-when");
  });

  test("refuses what is not bounded, and says why", () => {
    const page = (state: string, body = "<p>x</p>") =>
      `export default function Page() { ${state} return <main>${body}</main>; }`;
    const refused = [
      page("const [a, setA] = useState(() => 1);"),
      page("const [a, setA] = useState([]);"),
      page("const [a, setA] = useState({ x: 1 });"),
      page("const [a, setA] = useState(1.5);"),
      page("const state = useState(false);"),
      page("if (true) { const [a, setA] = useState(false); }"),
      page("const [n, setN] = useState(0);", "<button onClick={() => setN((v) => v + 1)}>{n}</button>"),
      page('const [q, setQ] = useState("");', "<input value={q} onChange={(e) => setQ(e.target.value)} />"),
    ];
    for (const source of refused) {
      const err = fails(source);
      expect(err, source).toBeInstanceOf(JsxValidationError);
      expect(err.code, source).toBe("FORBIDDEN_HOOK");
    }
    for (const hook of ["useEffect", "useReducer", "useRef"]) {
      expect(fails(page(`${hook}(() => {});`), `import { ${hook} } from "react";`).code).toBe("FORBIDDEN_HOOK");
    }
  });

  test("no page can forge what the reader marks", () => {
    const { html } = lower(`export default function Page() {
      return <main data-h2f-events="[]" data-h2f-state="{}" data-h2f-set="[]" data-h2f-key="{}">x</main>;
    }`);
    expect(html).not.toMatch(/data-h2f-(events|state|set|key)/);
  });
});
