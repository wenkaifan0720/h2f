import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { readPage, readPageAsync } from "../src/build.ts";
import {
  discoverJsxRoots,
  JsxValidationError,
  lowerJsxFile,
  lowerJsxSource,
  parseAndValidateJsx,
  prepareTailwind,
  styleObjectToCss,
} from "../src/jsx/index.ts";

const temps: string[] = [];
function scratch(prefix: string): string {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  temps.push(dir);
  return dir;
}
function put(path: string, content: string): void {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}

beforeAll(async () => {
  await prepareTailwind();
});

afterAll(() => {
  for (const dir of temps) rmSync(dir, { recursive: true, force: true });
});

describe("Pure UI-JSX static zero-logic validator", () => {
  test("rejects React hooks, side effects, mutations, forbidden globals, and external packages", () => {
    const cases: [string, string, string][] = [
      ["imported hook", `import { useEffect } from "react"; export default function A() { return <div />; }`, "FORBIDDEN_HOOK"],
      ["hook call", `export default function A() { const x = useCustomHook(); return <div>{x}</div>; }`, "FORBIDDEN_HOOK"],
      ["let binding", `export default function A() { let x = 1; return <div>{x}</div>; }`, "FORBIDDEN_MUTATION"],
      ["assignment", `export default function A({ x }: { x: number }) { return <div>{x = 2}</div>; }`, "FORBIDDEN_MUTATION"],
      ["for loop", `export default function A() { for (let i = 0; i < 3; i++) {} return <div />; }`, "FORBIDDEN_STATEMENT"],
      ["async component", `export default async function A() { return <div />; }`, "FORBIDDEN_ASYNC"],
      ["fetch call", `export default function A() { const d = fetch("/api"); return <div>{d}</div>; }`, "FORBIDDEN_GLOBAL"],
      ["window access", `export default function A() { return <div>{window.innerWidth}</div>; }`, "FORBIDDEN_GLOBAL"],
      ["console side effect", `export default function A() { console.log("hi"); return <div />; }`, "FORBIDDEN_STATEMENT"],
      ["eval call", `export default function A() { return <div>{eval("1+1")}</div>; }`, "FORBIDDEN_GLOBAL"],
      ["prototype access", `export default function A({ p }: any) { return <div>{p.__proto__}</div>; }`, "FORBIDDEN_PROTOTYPE_ACCESS"],
      ["constructor access", `export default function A({ p }: any) { return <div>{p.constructor}</div>; }`, "FORBIDDEN_PROTOTYPE_ACCESS"],
      ["external package", `import { LineChart } from "recharts"; export default function A() { return <LineChart />; }`, "FORBIDDEN_IMPORT"],
      ["dangerouslySetInnerHTML", `export default function A() { return <div dangerouslySetInnerHTML={{ __html: "<b>x</b>" }} />; }`, "FORBIDDEN_EXPRESSION"],
      ["new expression", `export default function A() { const d = new Date(); return <div>{String(d)}</div>; }`, "FORBIDDEN_EXPRESSION"],
      ["top-level expression", `fetch("/evil"); export default function A() { return <div />; }`, "FORBIDDEN_STATEMENT"],
    ];
    for (const [label, code, expectedCode] of cases) {
      let caught: unknown;
      try {
        parseAndValidateJsx(code, `test/${label.replace(/\s+/g, "_")}.tsx`);
      } catch (err) {
        caught = err;
      }
      expect(caught, `expected "${label}" to fail validation`).toBeInstanceOf(JsxValidationError);
      expect((caught as JsxValidationError).code, label).toBe(expectedCode);
    }
  });

  test("blocks relative imports and symlinks escaping siteRoot, circular imports, and infinite recursion", () => {
    const outer = scratch("jsx-outer-");
    const site = join(outer, "site");
    put(join(outer, "secret.tsx"), `export const Secret = () => <div>secret</div>;`);
    put(join(site, "escape.tsx"), `import { Secret } from "../secret"; export default function A() { return <Secret />; }`);
    expect(() => lowerJsxFile(join(site, "escape.tsx"), { siteRoot: site })).toThrow(/escapes site root/);

    symlinkSync(join(outer, "secret.tsx"), join(site, "link.tsx"));
    put(join(site, "via_link.tsx"), `import { Secret } from "./link"; export default function A() { return <Secret />; }`);
    expect(() => lowerJsxFile(join(site, "via_link.tsx"), { siteRoot: site })).toThrow(/escapes site root/);

    put(join(site, "a.tsx"), `import { B } from "./b"; export function A() { return <B />; } export default A;`);
    put(join(site, "b.tsx"), `import { A } from "./a"; export function B() { return <A />; }`);
    expect(() => lowerJsxFile(join(site, "a.tsx"), { siteRoot: site })).toThrow(/circular module import/);

    put(join(site, "inf.tsx"), `function Loop() { return <Loop />; } export default function App() { return <Loop />; }`);
    expect(() => lowerJsxFile(join(site, "inf.tsx"), { siteRoot: site })).toThrow(/recursion depth exceeded/);
  });
});

describe("Pure UI-JSX style & Paper snippet lowering", () => {
  test("converts React style objects with accurate px vs unitless rules", () => {
    const css = styleObjectToCss({
      backgroundColor: "#0B0C14",
      paddingTop: 12,
      gap: 8,
      fontWeight: 600,
      lineHeight: 1.4,
      flex: 1,
      opacity: 0.85,
      zIndex: 10,
      WebkitLineClamp: 2,
      "--brand-ink": "#ffffff",
      marginBottom: 0,
      ignored: undefined,
    });
    expect(css).toBe(
      "background-color: #0B0C14; padding-top: 12px; gap: 8px; font-weight: 600; line-height: 1.4; flex: 1; opacity: 0.85; z-index: 10; -webkit-line-clamp: 2; --brand-ink: #ffffff; margin-bottom: 0",
    );
  });

  test("ingests bare Paper get_jsx snippet with Tailwind v4, inline style, and SVG attributes end-to-end into page.json", async () => {
    const dir = scratch("jsx-paper-");
    const file = join(dir, "paper_card.jsx");
    put(
      file,
      `
      <div id="hero" className="flex flex-col gap-4 rounded-2xl bg-[#0B0C14] p-4 text-white/90 md:grid md:grid-cols-2" style={{ paddingTop: 20, opacity: 0.95 }}>
        <div className="flex items-center justify-between">
          <span className="text-lg font-semibold">Total Balance</span>
          <svg width={20} height={20} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round">
            <path d="M5 12h14" />
          </svg>
        </div>
        <div id="amount" className="text-2xl font-bold text-emerald-400">$4,845,580.00</div>
      </div>
      `,
    );

    const { page } = await readPageAsync(file, { viewport: { width: 390, height: 844 } });
    const find = (n: any, pred: (x: any) => boolean): any =>
      pred(n) ? n : (n?.children ?? []).map((c: any) => find(c, pred)).find(Boolean);

    const hero = find(page.root, (n) => n?.attrs?.id === "hero");
    expect(hero).toBeDefined();
    expect(hero.style["box-sizing"]).toBe("border-box");
    expect(hero.style["margin-top"]).toBe("0px");
    expect(hero.style.display).toBe("flex");
    expect(hero.style["flex-direction"]).toBe("column");
    expect(hero.style["padding-top"]).toBe("20px");
    expect(hero.style["padding-left"]).toBe("calc(16px)");
    expect(hero.style["border-top-left-radius"]).toBe("16px");
    expect(hero.style["background-color"]).toBe("rgb(11, 12, 20)");
    expect(hero.style.opacity).toBe("0.95");
    expect(hero.ranges).toEqual([
      { min: 768, max: null, style: { display: "grid", "grid-template-columns": "repeat(2, minmax(0px, 1fr))" } },
    ]);

    const svg = find(page.root, (n) => n?.tag === "svg");
    expect(svg).toBeDefined();
    expect(svg.svg).toContain('viewBox="0 0 24 24"');
    expect(svg.svg).toContain('stroke-width="2"');
    expect(svg.svg).toContain('stroke-linecap="round"');
  });

  test("lowers multi-file Pure UI-JSX with components, .map(), callbacks, and local CSS into structured page.json metadata", async () => {
    const dir = scratch("jsx-multi-");
    put(
      join(dir, "tokens.css"),
      `:root { --surface: #141624; --ink: #ffffff; }\n.panel { background: var(--surface); color: var(--ink); }\n`,
    );
    put(
      join(dir, "components/AccountRow.tsx"),
      `
      export type AccountRowProps = {
        name: string;
        mask: string;
        balance: string;
        apy?: string;
        onSelect?: () => void;
      };

      export function AccountRow({ name, mask, balance, apy, onSelect }: AccountRowProps) {
        return (
          <div className="flex items-center justify-between p-4" onClick={onSelect}>
            <div className="flex flex-col gap-1">
              <span className="font-semibold text-white">{name}</span>
              <span className="text-sm text-zinc-400">
                {mask}{apy ? <span className="text-emerald-400"> · {apy}</span> : null}
              </span>
            </div>
            <span className="font-semibold text-white">{balance}</span>
          </div>
        );
      }
      `,
    );
    const entry = join(dir, "HomeScreen.tsx");
    put(
      entry,
      `
      import "./tokens.css";
      import { AccountRow } from "./components/AccountRow";

      const ACCOUNTS = [
        { name: "Operating Checking", mask: "••4821", balance: "$1,420,580.00" },
        { name: "Treasury Reserve", mask: "••9014", balance: "$3,000,000.00", apy: "5.24% APY" },
        { name: "Payroll Clearing", mask: "••3319", balance: "$425,000.00" },
      ] as const;

      export default function HomeScreen() {
        return (
          <main className="flex flex-col gap-4 bg-[#0B0C14] p-4 min-h-screen">
            <h1 className="text-xl font-bold text-white">Accounts</h1>
            <div id="list" className="panel rounded-2xl flex flex-col">
              {ACCOUNTS.map((acct) => (
                <AccountRow key={acct.name} {...acct} />
              ))}
            </div>
          </main>
        );
      }
      `,
    );

    const { page } = await readPageAsync(entry, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const collect = (n: any, out: any[] = []): any[] => {
      if (n && typeof n === "object" && n.tag) {
        out.push(n);
        for (const c of n.children ?? []) collect(c, out);
      }
      return out;
    };
    const all = collect(page.root);
    const list = all.find((n) => n.attrs?.id === "list");
    expect(list.component?.repeat).toBe("ACCOUNTS");
    expect(list.style["background-color"]).toBe("rgb(20, 22, 36)");

    const rows = all.filter((n) => n.component?.name === "AccountRow");
    expect(rows).toHaveLength(3);
    expect(rows[0].name).toBe("AccountRow");
    expect(rows[0].callback).toBe("onSelect");
    expect(rows[0].component.callbacks).toEqual(["onSelect"]);
    expect(rows[0].component.props).toEqual({
      name: "Operating Checking",
      mask: "••4821",
      balance: "$1,420,580.00",
    });
    expect(rows[1].component.props.apy).toBe("5.24% APY");
  });

  test("skips Tailwind preflight when a Pure UI-JSX file uses only inline styles or custom classes", () => {
    const res = lowerJsxSource(
      `export default function Plain() { return <div className="custom-only" style={{ padding: 12 }}>Hi</div>; }`,
      "/tmp/plain.tsx",
    );
    expect(res.tailwindUsed).toBe(false);
    expect(res.html).not.toContain('data-h2f-tailwind="1"');
    expect(res.html).toContain('style="padding: 12px"');
  });
});

describe("Pure UI-JSX security, budgets, CSS cascade, and semantics regressions", () => {
  const find = (n: any, pred: (x: any) => boolean): any =>
    pred(n) ? n : (n?.children ?? []).map((c: any) => find(c, pred)).find(Boolean);

  test("P0.1: blocks symlinked entry files escaping siteRoot in lowerJsxFile and readPage", async () => {
    const outer = scratch("jsx-entry-escape-");
    const site = join(outer, "site");
    mkdirSync(site, { recursive: true });
    put(join(outer, "secret.tsx"), `export default function Secret() { return <div>SECRET_MARKER</div>; }`);
    symlinkSync(join(outer, "secret.tsx"), join(site, "Second.tsx"));

    expect(() => lowerJsxFile(join(site, "Second.tsx"), { siteRoot: site })).toThrow(/outside site root/);
    expect(() => readPage(join(site, "Second.tsx"), { viewport: { width: 390, height: 844 }, siteRoot: site })).toThrow(
      /site root/,
    );
    await expect(
      readPageAsync(join(site, "Second.tsx"), { viewport: { width: 390, height: 844 }, siteRoot: site }),
    ).rejects.toThrow(/site root/);
  });

  test("P0.2: enforces configurable string, node, import-depth, and import-byte budgets before allocation", () => {
    // Padding blowup
    expect(() =>
      lowerJsxSource(
        `export default function A() { return <div>{"x".padStart(5000, "a")}</div>; }`,
        "/tmp/pad.tsx",
        { tailwind: false, limits: { maxStringBytes: 1024 } },
      ),
    ).toThrow(/string\/HTML output budget exceeded/);

    // Shared-fragment DAG exponential blowup
    expect(() =>
      lowerJsxSource(
        `
        const f0 = <span>x</span>;
        const f1 = <>{f0}{f0}{f0}{f0}</>;
        const f2 = <>{f1}{f1}{f1}{f1}</>;
        const f3 = <>{f2}{f2}{f2}{f2}</>;
        const f4 = <>{f3}{f3}{f3}{f3}</>;
        export default function A() { return <div>{f4}</div>; }
        `,
        "/tmp/dag.tsx",
        { tailwind: false, limits: { maxNodes: 64 } },
      ),
    ).toThrow(/virtual node budget exceeded/);

    // Import depth & import bytes caps
    const dir = scratch("jsx-import-limits-");
    put(join(dir, "c.tsx"), `export const C = () => <span>leaf</span>;`);
    put(join(dir, "b.tsx"), `import { C } from "./c"; export const B = () => <C />;`);
    put(join(dir, "a.tsx"), `import { B } from "./b"; export default function A() { return <B />; }`);
    expect(() => lowerJsxFile(join(dir, "a.tsx"), { siteRoot: dir, tailwind: false, limits: { maxImportDepth: 1 } })).toThrow(
      /import depth exceeded/,
    );
    expect(() => lowerJsxFile(join(dir, "a.tsx"), { siteRoot: dir, tailwind: false, limits: { maxImportBytes: 80 } })).toThrow(
      /imported source size exceeded/,
    );
  });

  test("P0.3 + P1.4: resolves Tailwind text-* calc() ratios to exact px line heights, compiled theme fonts, and used keyframes", async () => {
    const dir = scratch("jsx-tw-type-");
    const file = join(dir, "type.tsx");
    put(
      file,
      `
      export default function TypeScreen() {
        return (
          <div id="wrap" className="flex flex-col p-4">
            <span id="sm" className="text-sm">Small</span>
            <span id="lg" className="text-lg">Large</span>
            <span id="xl2" className="text-2xl">Hero</span>
            <span id="lead6" className="text-base leading-6">Fixed</span>
            <code id="code">mono</code>
            <div id="spin" className="animate-spin">Spin</div>
          </div>
        );
      }
      `,
    );
    const { page } = await readPageAsync(file, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const sm = find(page.root, (n) => n?.attrs?.id === "sm");
    const lg = find(page.root, (n) => n?.attrs?.id === "lg");
    const xl2 = find(page.root, (n) => n?.attrs?.id === "xl2");
    const lead6 = find(page.root, (n) => n?.attrs?.id === "lead6");
    const code = find(page.root, (n) => n?.attrs?.id === "code");

    expect(sm.text["font-size"]).toBe("14px");
    expect(parseFloat(sm.text["line-height"])).toBeCloseTo(20, 3);
    expect(lg.text["font-size"]).toBe("18px");
    expect(parseFloat(lg.text["line-height"])).toBeCloseTo(28, 3);
    expect(xl2.text["font-size"]).toBe("24px");
    expect(parseFloat(xl2.text["line-height"])).toBeCloseTo(32, 3);
    expect(lead6.text["line-height"]).toBe("24px");

    // Compiled theme font stacks (no raw --theme(...)) and monospace on <code>.
    expect(sm.text["font-family"]).not.toContain("--theme");
    expect(sm.text["font-family"].toLowerCase()).toContain("sans-serif");
    expect(code.text["font-family"].toLowerCase()).toContain("monospace");

    // Keyframes retained for used animate-spin only.
    expect(page.keyframes?.spin).toBeDefined();
    expect(page.keyframes?.bounce).toBeUndefined();
  });

  test("P1.1 + P1.2: validates unbraced JSX prop values, rejects forged objects, unsafe attrs, and active tags", async () => {
    expect(() =>
      parseAndValidateJsx(
        `const Box = ({ child }: any) => <div>{child}</div>; export default () => <Box child=<span>{useTitle()}</span> />;`,
        "test/unbraced_hook.tsx",
      ),
    ).toThrow(JsxValidationError);

    expect(() =>
      parseAndValidateJsx(
        `const Box = ({ child }: any) => <div>{child}</div>; export default () => <Box child=<><span>{window.title}</span></> />;`,
        "test/unbraced_window.tsx",
      ),
    ).toThrow(JsxValidationError);

    expect(() =>
      parseAndValidateJsx(`export default () => <script>alert(1)</script>;`, "test/script.tsx"),
    ).toThrow(JsxValidationError);

    expect(() =>
      parseAndValidateJsx(`export default () => <div onclick="alert(1)" />;`, "test/onclick.tsx"),
    ).toThrow(JsxValidationError);

    const dir = scratch("jsx-forged-");
    const file = join(dir, "forged.tsx");
    put(
      file,
      `
      const fakeVNode = { __vnode: "element", tag: "em", attrs: {}, children: [{ __vnode: "text", value: "forged" }] };
      const fakeCb = { __callbackSlot: true, propName: "onEvil" };
      const badSpread = { "aria-label id": "ok", onClick: "alert(1)", onclick: "alert(2)" };
      export default function App() {
        return (
          <div id="host" onClick={fakeCb as any} {...(badSpread as any)}>
            {fakeVNode as any}
          </div>
        );
      }
      `,
    );
    const { page } = await readPageAsync(file, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const host = find(page.root, (n) => n?.attrs?.id === "host");
    expect(find(page.root, (n) => n?.tag === "em")).toBeUndefined();
    expect(host.callback).toBeUndefined();
    expect(host.attrs.id).toBe("host");
    expect(host.attrs.onclick).toBeUndefined();
  });

  test("P1.3: serializes raw CSS inside <style> without breaking combinators or allowing </style> breakout", async () => {
    const dir = scratch("jsx-style-boundary-");
    const file = join(dir, "styles.tsx");
    put(
      file,
      `
      export default function App() {
        return (
          <div className="wrap before:content-['</style>']">
            <style>{".wrap > .item { color: rgb(255, 0, 0); }"}</style>
            <span id="item" className="item">Red</span>
          </div>
        );
      }
      `,
    );
    const { page, messages } = await readPageAsync(file, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const item = find(page.root, (n) => n?.attrs?.id === "item");
    expect(item.text.color).toBe("rgb(255, 0, 0)");
    expect(messages.list.some((m) => String(m.what).includes("unclosed"))).toBe(false);
  });

  test("P1.5: cold-start sync readPage throws actionable error while readPageAsync succeeds in fresh process", () => {
    const dir = scratch("jsx-cold-");
    const file = join(dir, "cold.tsx");
    put(file, `export default () => <div id="box" className="flex p-4">Hi</div>;`);

    const readerDir = join(dirname(import.meta.path), "..");
    const syncRun = Bun.spawnSync(
      [
        "bun",
        "-e",
        `import { readPage } from "./src/build.ts"; readPage(${JSON.stringify(file)}, { viewport: { width: 390, height: 844 } });`,
      ],
      { cwd: readerDir, stdout: "pipe", stderr: "pipe" },
    );
    expect(syncRun.exitCode).not.toBe(0);
    expect(syncRun.stderr.toString()).toContain("prepareTailwind");

    const asyncRun = Bun.spawnSync(
      [
        "bun",
        "-e",
        `import { readPageAsync } from "./src/build.ts"; const { page } = await readPageAsync(${JSON.stringify(file)}, { viewport: { width: 390, height: 844 } }); const find = (n: any): any => n?.attrs?.id === "box" ? n : (n?.children ?? []).map(find).find(Boolean); const b = find(page.root); console.log(JSON.stringify({ display: b.style.display, pad: b.style["padding-left"] }));`,
      ],
      { cwd: readerDir, stdout: "pipe", stderr: "pipe" },
    );
    expect(asyncRun.exitCode, asyncRun.stderr.toString()).toBe(0);
    const parsed = JSON.parse(asyncRun.stdout.toString().trim());
    expect(parsed.display).toBe("flex");
    expect(parsed.pad).toBe("calc(16px)");
  });

  test("P1.6: preserves DFS source order of CSS imports and deduplicates shared sheets", async () => {
    const dir = scratch("jsx-css-order-");
    put(join(dir, "row.css"), `.target { color: rgb(0, 0, 255); padding-left: 3px; }`);
    put(join(dir, "later.css"), `.target { color: rgb(255, 0, 0); padding-left: 6px; }`);
    put(join(dir, "Row.tsx"), `import "./row.css"; export const Row = () => <div id="t" className="target p-4">Hi</div>;`);
    put(join(dir, "Other.tsx"), `import "./row.css"; export const Other = () => <span />;`);
    const entry = join(dir, "App.tsx");
    put(
      entry,
      `
      import { Row } from "./Row";
      import { Other } from "./Other";
      import "./later.css";
      export default function App() { return <div><Row /><Other /></div>; }
      `,
    );
    const lowered = lowerJsxFile(entry, { siteRoot: dir });
    expect(lowered.cssFiles).toEqual([
      expect.stringMatching(/row\.css$/),
      expect.stringMatching(/later\.css$/),
    ]);
    const { page } = await readPageAsync(entry, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const t = find(page.root, (n) => n?.attrs?.id === "t");
    expect(t.text.color).toBe("rgb(255, 0, 0)");
    expect(t.style["padding-left"]).toBe("6px");
  });

  test("P1.7 + P1.8 + P1.9 + P1.10 + P1.11 + P1.12: lexical arrows, forwarded children, builtin callbacks, SVG context, booleans, and events", async () => {
    const dir = scratch("jsx-semantics-");
    const file = join(dir, "semantics.tsx");
    put(
      file,
      `
      const LaterArrow = () => <span id="later">{LATER_TITLE}</span>;
      const LATER_TITLE = "from-later";

      const Wrap = (props: any) => <div id="wrap" data-has-key={props.key !== undefined ? "yes" : "no"} {...props} />;
      const ChildPrec = ({ children }: any) => <div id="prec">{children}</div>;
      const SvgPath = () => <path strokeWidth={2} fillRule="evenodd" d="M0 0h10" />;

      export default function App({ onOpen, onHover }: { onOpen?: () => void; onHover?: () => void }) {
        const nums = [0, 1, 2].filter(Boolean).map(String).join("|");
        const rep = "hello".replace("h", (m: string) => m.toUpperCase());
        const spreadClick = { onClick: () => onOpen?.() };
        return (
          <div>
            <style>{'[aria-selected="false"][data-open="false"][aria-hidden="true"] { color: rgb(12, 34, 56); }'}</style>
            <LaterArrow />
            <Wrap key="k1"><b id="inner-b">test</b></Wrap>
            <ChildPrec children="X">Y</ChildPrec>
            <span id="builtins">{nums}:{rep}</span>
            <svg id="svg-comp" viewBox="0 0 24 24">
              <SvgPath />
              {[1].map((i) => <path key={i} strokeWidth={3} fillRule="nonzero" d="M1 1h2" />)}
            </svg>
            <div id="bools" aria-hidden={true} aria-selected={false} data-open={false}>AttrMatch</div>
            <button id="btn-dis" disabled={true}>Off</button>
            <button id="btn-en" disabled={false}>On</button>
            <div id="ev-hover" onMouseEnter={onHover}>Hover only</div>
            <div id="ev-null" onClick={null as any}>Null click</div>
            <div id="ev-both" onClick={onOpen} onMouseEnter={onHover}>Click wins</div>
            <div id="ev-spread" {...spreadClick}>Spread click</div>
            <div id="ev-cleared" {...spreadClick} onClick={null as any}>Cleared click</div>
          </div>
        );
      }
      `,
    );
    const lowered = lowerJsxFile(file, { siteRoot: dir });
    expect(lowered.html).toContain('data-has-key="no"');
    expect(lowered.html).toContain('aria-hidden="true"');
    expect(lowered.html).toContain('aria-selected="false"');
    expect(lowered.html).toContain('data-open="false"');

    const { page } = await readPageAsync(file, { viewport: { width: 390, height: 844 }, siteRoot: dir });

    expect(find(page.root, (n) => n?.attrs?.id === "later").children[0].text).toBe("from-later");
    const wrap = find(page.root, (n) => n?.attrs?.id === "wrap");
    expect(find(wrap, (n) => n?.attrs?.id === "inner-b").children[0].text).toBe("test");
    expect(find(page.root, (n) => n?.attrs?.id === "prec").children[0].text).toBe("Y");
    expect(find(page.root, (n) => n?.attrs?.id === "builtins").children[0].text).toBe("1|2:Hello");

    const svg = find(page.root, (n) => n?.attrs?.id === "svg-comp");
    expect(svg.svg).toContain('stroke-width="2"');
    expect(svg.svg).toContain('fill-rule="evenodd"');
    expect(svg.svg).toContain('stroke-width="3"');
    expect(svg.svg).toContain('fill-rule="nonzero"');

    const bools = find(page.root, (n) => n?.attrs?.id === "bools");
    expect(bools.attrs["aria-hidden"]).toBe("true");
    expect(bools.attrs["aria-selected"]).toBe("false");
    expect(bools.text.color).toBe("rgb(12, 34, 56)");
    expect(find(page.root, (n) => n?.attrs?.id === "btn-dis").attrs.disabled).toBe("");
    expect(find(page.root, (n) => n?.attrs?.id === "btn-en").attrs.disabled).toBeUndefined();

    expect(find(page.root, (n) => n?.attrs?.id === "ev-hover").callback).toBeUndefined();
    expect(find(page.root, (n) => n?.attrs?.id === "ev-null").callback).toBeUndefined();
    expect(find(page.root, (n) => n?.attrs?.id === "ev-both").callback).toBe("onOpen");
    expect(find(page.root, (n) => n?.attrs?.id === "ev-spread").callback).toBe("onOpen");
    expect(find(page.root, (n) => n?.attrs?.id === "ev-cleared").callback).toBeUndefined();
  });

  test("P1.13: discoverJsxRoots uses Babel runtime import graph, traverses barrels, ignores comments/types, and detects cycles", () => {
    const dir = scratch("jsx-discover-");
    put(join(dir, "components/Tile.tsx"), `export const Tile = () => <div>tile</div>;`);
    put(join(dir, "components/index.ts"), `export { Tile } from "./Tile";`);
    put(join(dir, "data.tsx"), `export const DATA = [1, 2];`);
    put(join(dir, "Settings.tsx"), `export type SettingsProps = { title?: string }; export default function Settings() { return <div>Settings</div>; }`);
    put(
      join(dir, "Home.tsx"),
      `
      // import Settings from "./Settings";
      import type { SettingsProps } from "./Settings";
      import { Tile } from"./components";
      import "./data";
      export default function Home(_p: SettingsProps) { return <Tile />; }
      `,
    );
    const res = discoverJsxRoots(
      [
        join(dir, "Home.tsx"),
        join(dir, "Settings.tsx"),
        join(dir, "components/Tile.tsx"),
        join(dir, "data.tsx"),
      ],
      dir,
    );
    expect(res.roots.map((p) => p.split("/").pop()).sort()).toEqual(["Home.tsx", "Settings.tsx"]);
    expect(res.helpers.map((p) => p.split("/").pop()).sort()).toEqual(["Tile.tsx", "data.tsx"]);

    const cyc = scratch("jsx-cycle-");
    put(join(cyc, "A.tsx"), `import { B } from "./B"; export const A = () => <B />;`);
    put(join(cyc, "B.tsx"), `import { A } from "./A"; export const B = () => <A />;`);
    expect(() => discoverJsxRoots([join(cyc, "A.tsx"), join(cyc, "B.tsx")], cyc)).toThrow(/circular JSX module import/);
  });

  test("P2.1 + P2.2 + P2.3 + P2.4: provenance cloning, export/fragment aliases, safe styles, full-doc <header>, and URL-encoded CSS", async () => {
    // P2.3: vendor unitless + single-declaration CSS validation
    const css = styleObjectToCss({
      WebkitFlexGrow: 2,
      MsFlex: 1,
      color: "red; opacity: 0.1",
      backgroundImage: "url(data:image/svg+xml;base64,abc)",
    });
    expect(css).toContain("-webkit-flex-grow: 2");
    expect(css).toContain("-ms-flex: 1");
    expect(css).not.toContain("opacity");
    expect(css).toContain("url(data:image/svg+xml;base64,abc)");

    // P2.1: cloned provenance & non-mixing nested component provenance
    const dir = scratch("jsx-p2-");
    const provFile = join(dir, "prov.tsx");
    put(
      provFile,
      `
      const SHARED = <span className="tag">x</span>;
      const Badge = ({ label }: { label: string }) => SHARED;
      const Small = () => <div id="nested">small</div>;
      const Big = ({ size }: { size: string }) => <Small />;
      export default function App() {
        return (
          <div>
            <Badge label="A" />
            <Badge label="B" />
            <Big size="xl" />
          </div>
        );
      }
      `,
    );
    const { page: provPage } = await readPageAsync(provFile, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const collect = (n: any, out: any[] = []): any[] => {
      if (n && typeof n === "object" && n.tag) {
        out.push(n);
        for (const c of n.children ?? []) collect(c, out);
      }
      return out;
    };
    const badges = collect(provPage.root).filter((n) => n.component?.name === "Badge");
    expect(badges).toHaveLength(2);
    expect(badges[0].component.props.label).toBe("A");
    expect(badges[1].component.props.label).toBe("B");
    const nested = find(provPage.root, (n) => n?.attrs?.id === "nested");
    // Outer domain component wins over wrapped inner primitive (`Outer>Inner`),
    // keeping outer props and `layer-name` atomically while preserving the chain.
    expect(nested.component?.name).toBe("Big");
    expect(nested.component?.chain).toEqual(["Big", "Small"]);
    expect(nested.component?.props).toEqual({ size: "xl" });
    expect(nested.name).toBe("Big");

    // P2.2: export aliases, re-export as default, Fragment alias, type-only specifier import
    put(join(dir, "Tile.tsx"), `import { Fragment as F } from "react"; const Tile = () => <F><span id="t">ok</span></F>; export { Tile };`);
    put(join(dir, "Reexport.tsx"), `import { type NonExistent } from "./Tile"; export { Tile as default } from "./Tile";`);
    const { page: aliasPage } = await readPageAsync(join(dir, "Tile.tsx"), { viewport: { width: 390, height: 844 }, siteRoot: dir });
    expect(find(aliasPage.root, (n) => n?.attrs?.id === "t").children[0].text).toBe("ok");
    const { page: reexpPage } = await readPageAsync(join(dir, "Reexport.tsx"), { viewport: { width: 390, height: 844 }, siteRoot: dir });
    expect(find(reexpPage.root, (n) => n?.attrs?.id === "t").children[0].text).toBe("ok");

    // P2.4: full-document <header> (no <head>) + URL-encoded CSS filenames (`blue#1.css`, `blue%20.css`)
    put(join(dir, "blue#1.css"), `#h { color: rgb(0, 0, 255); }`);
    put(join(dir, "blue%20.css"), `#h { background-color: rgb(0, 128, 0); }`);
    const docFile = join(dir, "Doc.tsx");
    put(
      docFile,
      `
      import "./blue#1.css";
      import "./blue%20.css";
      export default function Doc() {
        return (
          <html>
            <body>
              <header id="h">Header</header>
            </body>
          </html>
        );
      }
      `,
    );
    const loweredDoc = lowerJsxFile(docFile, { siteRoot: dir, tailwind: false });
    expect(loweredDoc.html).toContain('href="blue%231.css"');
    expect(loweredDoc.html).toContain('href="blue%2520.css"');
    expect(loweredDoc.html).toContain("<head>");
    expect(loweredDoc.html).not.toMatch(/<header[^>]*>\s*<meta/);
    const { page: docPage } = await readPageAsync(docFile, { viewport: { width: 390, height: 844 }, siteRoot: dir, tailwind: false });
    const hdr = find(docPage.root, (n) => n?.attrs?.id === "h");
    expect(hdr.text.color).toBe("rgb(0, 0, 255)");
    expect(hdr.style["background-color"]).toBe("rgb(0, 128, 0)");
  });

  test("re-audit P0.2: meters discarded null-leaf DAGs, array-to-string coercion, and replaceAll substitution tokens", () => {
    // Discarded null-leaf DAG (4,096 leaves) must trip budget before traversing all leaves.
    expect(() =>
      lowerJsxSource(
        `
        const a0 = [null];
        const a1 = [a0, a0]; const a2 = [a1, a1]; const a3 = [a2, a2]; const a4 = [a3, a3];
        const a5 = [a4, a4]; const a6 = [a5, a5]; const a7 = [a6, a6]; const a8 = [a7, a7];
        const a9 = [a8, a8]; const a10 = [a9, a9]; const a11 = [a10, a10]; const a12 = [a11, a11];
        export default () => <div>{a12}</div>;
        `,
        "/tmp/null_dag.tsx",
        { tailwind: false, limits: { maxSteps: 64, maxArrayItems: 32, maxNodes: 10 } },
      ),
    ).toThrow(/virtual node budget exceeded/);

    // Array-to-string doubling via `+`, template literal, and `String()` must fail under 256-char budget.
    for (const expr of ["(a8 + a8).length", "`${a8}${a8}`.length", "String(a8).length", "[a8, a8].join(',').length"]) {
      expect(() =>
        lowerJsxSource(
          `
          const a0 = ["x"];
          const a1 = [a0, a0]; const a2 = [a1, a1]; const a3 = [a2, a2]; const a4 = [a3, a3];
          const a5 = [a4, a4]; const a6 = [a5, a5]; const a7 = [a6, a6]; const a8 = [a7, a7];
          export default () => <div>{${expr}}</div>;
          `,
          "/tmp/arr_str.tsx",
          { tailwind: false, limits: { maxStringBytes: 256 } },
        ),
      ).toThrow(/string\/HTML output budget exceeded/);
    }

    // replaceAll("$'") quadratic substitution expansion must trip budget before allocating 2,016 chars.
    expect(() =>
      lowerJsxSource(
        `export default () => <div>{"x".padEnd(64, "x").replaceAll("x", "$'")}</div>;`,
        "/tmp/repl_bomb.tsx",
        { tailwind: false, limits: { maxStringBytes: 256 } },
      ),
    ).toThrow(/string\/HTML output budget exceeded/);

    // Standard `$&` substitution works in both replace and replaceAll.
    const repRes = lowerJsxSource(
      `export default () => <div id="r">{"abc".replace("b", "[$&]")}|{"aba".replaceAll("a", "($&)")}</div>;`,
      "/tmp/repl_ok.tsx",
      { tailwind: false },
    );
    expect(repRes.html).toContain("a[b]c|(a)b(a)");
  });

  test("re-audit P1.1 + P1.2 + P1.3 + P1.5 + P1.6 + P1.7 + P2.2 + P2.4: discovery caps, on* component props, re-export CSS order, callback slots, reserved metadata, forward exports, Fragment alias, and in-root symlink CSS base", async () => {
    // P1.1: discoverJsxRoots enforces import depth and import bytes caps regardless of file ordering.
    const deepDir = scratch("jsx-deep-disc-");
    const chainFiles: string[] = [];
    for (let i = 0; i <= 34; i++) {
      const f = join(deepDir, `m${String(i).padStart(2, "0")}.tsx`);
      chainFiles.push(f);
      if (i < 34) {
        put(f, `import { M } from "./m${String(i + 1).padStart(2, "0")}"; export const M = () => <M />;`);
      } else {
        put(f, `export const M = () => <span>end</span>;`);
      }
    }
    expect(() => discoverJsxRoots(chainFiles, deepDir)).toThrow(/import depth exceeded/);
    expect(() => discoverJsxRoots([...chainFiles].reverse(), deepDir)).toThrow(/import depth exceeded/);

    const bigDir = scratch("jsx-big-disc-");
    put(join(bigDir, "big.tsx"), `export default () => <div>${"a".repeat(200)}</div>;`);
    expect(() => discoverJsxRoots([join(bigDir, "big.tsx")], bigDir, { maxImportBytes: 100 })).toThrow(
      /imported source size exceeded/,
    );

    // P1.2: valid component props starting with `on` (`online`, `one`, `onlyBig`, `onLabel`).
    const compPropsRes = lowerJsxSource(
      `
      const Badge = ({ online, one, onlyBig, onLabel }: any) => (
        <span data-online={online} data-one={one} data-big={onlyBig}>{onLabel}</span>
      );
      export default () => <Badge online={true} one="1" onlyBig onLabel="Active" />;
      `,
      "/tmp/comp_props.tsx",
      { tailwind: false },
    );
    expect(compPropsRes.html).toContain('data-online="true"');
    expect(compPropsRes.html).toContain('data-one="1"');
    expect(compPropsRes.html).toContain('data-big="true"');
    expect(compPropsRes.html).toContain(">Active<");

    // P1.3: re-exports (`export { Row } from "./Row"` and `export * from "./Row"`) preserve DFS CSS cascade order.
    const reexpDir = scratch("jsx-reexp-css-");
    put(join(reexpDir, "row.css"), `.box { color: rgb(0, 0, 255); padding-left: 3px; }`);
    put(join(reexpDir, "later.css"), `.box { color: rgb(255, 0, 0); padding-left: 6px; }`);
    put(join(reexpDir, "Row.tsx"), `import "./row.css"; export const Row = () => <div id="b" className="box">Row</div>;`);
    put(join(reexpDir, "BarrelNamed.tsx"), `export { Row } from "./Row"; import "./later.css";`);
    put(join(reexpDir, "BarrelStar.tsx"), `export * from "./Row"; import "./later.css";`);
    for (const barrel of ["BarrelNamed.tsx", "BarrelStar.tsx"]) {
      const { page } = await readPageAsync(join(reexpDir, barrel), {
        viewport: { width: 390, height: 844 },
        siteRoot: reexpDir,
        tailwind: false,
      });
      const b = find(page.root, (n) => n?.attrs?.id === "b");
      expect(b.text.color, barrel).toBe("rgb(255, 0, 0)");
      expect(b.style["padding-left"], barrel).toBe("6px");
    }

    // P1.5 + P1.6: destructured alias callback, untyped props.onSelect, spread bare onGo, and reserved data-h2f-* protection.
    const cbDir = scratch("jsx-cb-slots-");
    const aliasFile = join(cbDir, "TypedAlias.tsx");
    put(
      aliasFile,
      `
      export default function TypedAlias({ onSelect: choose }: { onSelect?: () => void }) {
        return <div id="a" onClick={choose}>Choose</div>;
      }
      `,
    );
    const { page: aliasPage } = await readPageAsync(aliasFile, { viewport: { width: 390, height: 844 }, siteRoot: cbDir, tailwind: false });
    expect(find(aliasPage.root, (n) => n?.attrs?.id === "a").callback).toBe("onSelect");

    const untypedFile = join(cbDir, "Untyped.tsx");
    put(
      untypedFile,
      `
      export default function Untyped(props: any) {
        return (
          <div>
            <div id="u" onClick={props.onSelect}>Untyped</div>
            <div id="s" {...{ onClick: onGo }}>SpreadBare</div>
            <div id="spoof-null" {...{ "data-h2f-callback": "declared" }} onClick={null as any}>NoTap</div>
            <div id="spoof-override" data-h2f-callback="spoofed" onClick={onGo}>RealTap</div>
          </div>
        );
      }
      `,
    );
    const { page: untypedPage } = await readPageAsync(untypedFile, { viewport: { width: 390, height: 844 }, siteRoot: cbDir, tailwind: false });
    expect(find(untypedPage.root, (n) => n?.attrs?.id === "u").callback).toBe("onSelect");
    expect(find(untypedPage.root, (n) => n?.attrs?.id === "s").callback).toBe("onGo");
    expect(find(untypedPage.root, (n) => n?.attrs?.id === "spoof-null").callback).toBeUndefined();
    expect(find(untypedPage.root, (n) => n?.attrs?.id === "spoof-override").callback).toBe("onGo");

    // P1.7: export specifier before declaration + undeclared export error.
    const fwdFile = join(cbDir, "ForwardExport.tsx");
    put(fwdFile, `export { Card as default }; const Card = () => <div id="ok">OK</div>;`);
    const { page: fwdPage } = await readPageAsync(fwdFile, { viewport: { width: 390, height: 844 }, siteRoot: cbDir, tailwind: false });
    expect(find(fwdPage.root, (n) => n?.attrs?.id === "ok").children[0].text).toBe("OK");
    expect(() => lowerJsxSource(`export { Missing as default };`, "/tmp/missing_exp.tsx", { tailwind: false })).toThrow(
      /not defined|undeclared binding/,
    );
    expect(() =>
      lowerJsxSource(`type OnlyType = string; export { OnlyType as default };`, "/tmp/type_exp.tsx", { tailwind: false }),
    ).toThrow(/undeclared binding "OnlyType"/);

    // P2.2: aliased Fragment (`import { Fragment as F } from "react"`) must NOT stamp component name `F`.
    const fragFile = join(cbDir, "FragAlias.tsx");
    put(fragFile, `import { Fragment as F } from "react"; export default () => <F><span id="fc">hi</span></F>;`);
    const { page: fragPage } = await readPageAsync(fragFile, { viewport: { width: 390, height: 844 }, siteRoot: cbDir, tailwind: false });
    expect(find(fragPage.root, (n) => n?.attrs?.id === "fc").component).toBeUndefined();

    // P2.4: in-root symlink Entry.tsx -> nested/View.tsx loads nested/blue.css with zero missing-sheet warnings.
    const symSite = scratch("jsx-inroot-sym-");
    put(join(symSite, "nested/blue.css"), `#v { color: rgb(0, 0, 255); }`);
    put(join(symSite, "nested/View.tsx"), `import "./blue.css"; export default () => <div id="v">Blue</div>;`);
    symlinkSync(join(symSite, "nested/View.tsx"), join(symSite, "Entry.tsx"));
    const { page: symPage, messages: symMsgs } = await readPageAsync(join(symSite, "Entry.tsx"), {
      viewport: { width: 390, height: 844 },
      siteRoot: symSite,
      tailwind: false,
    });
    expect(find(symPage.root, (n) => n?.attrs?.id === "v").text.color).toBe("rgb(0, 0, 255)");
    expect(symMsgs.list.some((m) => String(m.what).includes("blue.css"))).toBe(false);
  });

  test("final re-audit regressions: empty substitution steps, object spread budgets, row.onClick, scalar/default onX props, deferred export order, dir-symlink CSS base, and array comparisons", async () => {
    // P0.2a: empty-match `$&` substitution must charge steps per scanned token.
    expect(() =>
      lowerJsxSource(
        `export default () => <div>{"x".padEnd(64, "x").replaceAll("", "".padEnd(128, "$&")).length}</div>;`,
        "/tmp/empty_subst.tsx",
        { tailwind: false, limits: { maxSteps: 100, maxStringBytes: 512 } },
      ),
    ).toThrow(/exceeded step limit/);

    // P0.2b: object spread inside `.map()` must charge copied properties against item budget.
    expect(() =>
      lowerJsxSource(
        `
        const xs = "x".padEnd(64, "x").split("");
        const copies = xs.map(() => ({ ...xs }));
        export default () => <div>{copies.length}</div>;
        `,
        "/tmp/obj_spread.tsx",
        { tailwind: false, limits: { maxSteps: 180, maxArrayItems: 128 } },
      ),
    ).toThrow(/budget exceeded|step limit/);

    // P1.2 + P1.3: missing row.onClick must NOT invent taps; typed/default scalar onX props must NOT be seeded as callbacks.
    const dir = scratch("jsx-final-reg-");
    const rowsFile = join(dir, "RowsAndDefaults.tsx");
    put(
      rowsFile,
      `
      function LabelRow({ onLabel = "Active" }: { onLabel?: string }) {
        return <div id="lbl">{onLabel}</div>;
      }
      function ExplicitLabelRow({ onLabel = "Active" }: { onLabel?: string }) {
        return <div id="lbl2">{onLabel}</div>;
      }
      function SaleRow({ onSale = false }) {
        return <div id="sale">{onSale ? "sale" : "regular"}</div>;
      }
      export default function Screen({ onOpen }: { onOpen?: () => void }) {
        const rows = [
          { id: "r1", label: "WithTap", onClick: onOpen },
          { id: "r2", label: "NoTap" },
        ];
        return (
          <div>
            {rows.map((row) => (
              <span key={row.id} id={row.id} onClick={(row as any).onClick}>{row.label}</span>
            ))}
            <LabelRow />
            <ExplicitLabelRow onLabel="Custom" />
            <SaleRow />
          </div>
        );
      }
      `,
    );
    const { page: rowsPage } = await readPageAsync(rowsFile, { viewport: { width: 390, height: 844 }, siteRoot: dir, tailwind: false });
    expect(find(rowsPage.root, (n) => n?.attrs?.id === "r1").callback).toBe("onOpen");
    expect(find(rowsPage.root, (n) => n?.attrs?.id === "r2").callback).toBeUndefined();
    const lbl = find(rowsPage.root, (n) => n?.attrs?.id === "lbl");
    expect(lbl.children[0].text).toBe("Active");
    expect(lbl.component?.callbacks).toBeUndefined();
    const lbl2 = find(rowsPage.root, (n) => n?.attrs?.id === "lbl2");
    expect(lbl2.children[0].text).toBe("Custom");
    expect(lbl2.component?.callbacks).toBeUndefined();
    expect(lbl2.component?.props?.onLabel).toBe("Custom");
    expect(find(rowsPage.root, (n) => n?.attrs?.id === "sale").children[0].text).toBe("regular");

    // P2.1: deferred local export specifier preserves source order (`Last` stays last).
    const ordRes = lowerJsxSource(
      `const Old = () => <div>first</div>; export { Old }; export const Last = () => <div>last</div>;`,
      "/tmp/ordered.tsx",
      { tailwind: false },
    );
    expect(ordRes.html).toContain(">last<");
    expect(ordRes.html).not.toContain(">first<");

    // P2.2: in-root directory symlink `alias -> real/sub` importing `../master.css` loads `/real/master.css`.
    const dirSymSite = scratch("jsx-dir-sym-");
    put(join(dirSymSite, "real/master.css"), `#m { color: rgb(0, 0, 255); }`);
    put(join(dirSymSite, "real/sub/Screen.tsx"), `import "../master.css"; export default () => <div id="m">Blue</div>;`);
    symlinkSync(join(dirSymSite, "real/sub"), join(dirSymSite, "alias"));
    const { page: dirSymPage, messages: dirSymMsgs } = await readPageAsync(join(dirSymSite, "alias/Screen.tsx"), {
      viewport: { width: 390, height: 844 },
      siteRoot: dirSymSite,
      tailwind: false,
    });
    expect(find(dirSymPage.root, (n) => n?.attrs?.id === "m").text.color).toBe("rgb(0, 0, 255)");
    expect(dirSymMsgs.list.some((m) => String(m.what).includes("master.css"))).toBe(false);

    // P2.3: JS array comparisons match JS semantics (`[1] == 1` true, `[2] < [10]` false) while staying metered.
    const cmpRes = lowerJsxSource(
      `export default () => <div>{String(([1] as any) == 1)}|{String(([2] as any) < ([10] as any))}|{String(([2] as any) < 10)}</div>;`,
      "/tmp/arr_cmp.tsx",
      { tailwind: false },
    );
    expect(cmpRes.html).toContain("true|false|true");

    // Sign-off P0: synthesized callback slots and intermediate JSX metadata must respect step/item/string budgets.
    const cbDecls = Array.from({ length: 64 }, (_, i) => `onA${i}?: () => void`).join("; ");
    expect(() =>
      lowerJsxSource(
        `
        function Row(props: { ${cbDecls} }) { return props; }
        const items = "x".padEnd(64, "x").split("");
        const res = items.map(() => Row({}));
        export default () => <div>{res.length}:{Object.keys(res[63]!).length}</div>;
        `,
        "/tmp/seeded_direct.tsx",
        { tailwind: false, limits: { maxSteps: 600, maxArrayItems: 200 } },
      ),
    ).toThrow(/budget exceeded|step limit/);

    expect(() =>
      lowerJsxSource(
        `
        function Row(_props: { ${cbDecls} }) { return <span />; }
        const items = "x".padEnd(64, "x").split("");
        const rows = items.map(() => <Row />);
        export default () => <div>{rows.length}</div>;
        `,
        "/tmp/seeded_jsx.tsx",
        { tailwind: false, limits: { maxSteps: 600, maxArrayItems: 200, maxStringBytes: 512 } },
      ),
    ).toThrow(/budget exceeded|step limit/);

    // Sign-off P1: named TypeScript handler aliases, qualified React.*EventHandler, and unknown imported handler types preserve callback slots while scalar aliases stay non-callbacks.
    const namedHandlerDir = scratch("jsx-named-handlers-");
    put(
      join(namedHandlerDir, "Named.tsx"),
      `
      type Handler = () => void;
      type LabelText = string;
      type Cyclic = Cyclic;
      export default function App({
        onSelect,
        onReactClick,
        onExternal,
        onCyclic,
        onTitle = "Hello",
      }: {
        onSelect?: Handler;
        onReactClick?: React.MouseEventHandler<HTMLSpanElement>;
        onExternal?: ImportedHandler;
        onCyclic?: Cyclic;
        onTitle?: LabelText;
      }) {
        return (
          <div>
            <span id="h1" onClick={onSelect}>Named</span>
            <span id="h2" onClick={onReactClick}>Qualified</span>
            <span id="h3" onClick={onExternal}>External</span>
            <span id="h4" onClick={onCyclic}>Cyclic</span>
            <span id="h5">{onTitle}</span>
          </div>
        );
      }
      `,
    );
    const { page: hPage } = await readPageAsync(join(namedHandlerDir, "Named.tsx"), {
      viewport: { width: 390, height: 844 },
      siteRoot: namedHandlerDir,
      tailwind: false,
    });
    expect(find(hPage.root, (n) => n?.attrs?.id === "h1").callback).toBe("onSelect");
    expect(find(hPage.root, (n) => n?.attrs?.id === "h2").callback).toBe("onReactClick");
    expect(find(hPage.root, (n) => n?.attrs?.id === "h3").callback).toBe("onExternal");
    expect(find(hPage.root, (n) => n?.attrs?.id === "h4").callback).toBe("onCyclic");
    expect(find(hPage.root, (n) => n?.attrs?.id === "h5").children[0].text).toBe("Hello");

    // Sign-off type-graph memoization: depth-20 union DAG and depth-20 forward intersection DAG stay O(N), never 2^N.
    const unionDecls = Array.from({ length: 20 }, (_, i) => `type U${i} = U${i + 1} | U${i + 1};`).join("\n");
    const unionSrc = `${unionDecls}\ntype U20 = string;\nexport default function App({ onTitle }: { onTitle?: U0 }) { return <div>{onTitle}</div>; }`;
    const unionVal = parseAndValidateJsx(unionSrc, "/tmp/union_dag.tsx");
    expect(unionVal.typeVisits).toBeLessThan(150);
    expect(unionVal.components[0]?.callbackProps).toEqual([]);
    const fnUnionDecls = Array.from({ length: 20 }, (_, i) => `type F${i} = F${i + 1} | F${i + 1};`).join("\n");
    const fnUnionVal = parseAndValidateJsx(
      `${fnUnionDecls}\ntype F20 = () => void;\nexport default function App({ onAction }: { onAction?: F0 }) { return <div onClick={onAction} />; }`,
      "/tmp/fn_union_dag.tsx",
    );
    expect(fnUnionVal.typeVisits).toBeLessThan(150);
    expect(fnUnionVal.components[0]?.callbackProps).toEqual(["onAction"]);
    expect(() => parseAndValidateJsx(unionSrc, "/tmp/union_dag.tsx", { maxTypeVisits: 10 })).toThrow(
      /type validation exceeded work limit/,
    );
    expect(() => parseAndValidateJsx(unionSrc, "/tmp/union_dag.tsx", { maxTypeDepth: 8 })).toThrow(
      /type nesting exceeded depth limit/,
    );

    const interDecls = Array.from({ length: 20 }, (_, i) => `type I${i} = I${i + 1} & I${i + 1};`).join("\n");
    const interSrc = `${interDecls}\ntype I20 = { onTap?: () => void; onLabel?: string };\nexport default function App({ onTap, onLabel = "Hi" }: I0) { return <div onClick={onTap}>{onLabel}</div>; }`;
    const interVal = parseAndValidateJsx(interSrc, "/tmp/inter_dag.tsx");
    expect(interVal.typeVisits).toBeLessThan(150);
    expect(interVal.components[0]?.callbackProps).toEqual(["onTap"]);
    expect(() => parseAndValidateJsx(interSrc, "/tmp/inter_dag.tsx", { maxTypeVisits: 10 })).toThrow(
      /type validation exceeded work limit/,
    );
  });

  test("Tailwind v4 rounded-full, CSS Values 4 math constants, clean preflight on <a>, and viewport meta", async () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-jsx-tw4-polish-"));
    try {
      const entry = join(dir, "PillLink.tsx");
      writeFileSync(
        entry,
        `
        export default function PillLink() {
          return (
            <div className="flex items-center gap-3 p-4">
              <div id="avatar" className="w-10 h-10 rounded-full bg-indigo-500">JD</div>
              <a id="link" href="#details" className="rounded-full px-4 py-2 underline text-sm">Details</a>
              <div id="clamped" style={{ fontSize: "min(calc(infinity * 1px), 24px)", letterSpacing: "calc(pi * 1px)" }}>X</div>
              <div id="unbounded" style={{ lineHeight: "calc(infinity * 1px)" }}>Y</div>
            </div>
          );
        }
        `,
      );
      const lowered = lowerJsxFile(entry, { siteRoot: dir });
      expect(lowered.html).toContain('<meta name="viewport" content="width=device-width, initial-scale=1">');

      const { page, messages } = await readPageAsync(entry, {
        viewport: { width: 390, height: 844 },
        siteRoot: dir,
      });
      const findById = (n: any, id: string): any =>
        n?.attrs?.id === id ? n : (n?.children ?? []).map((c: any) => findById(c, id)).find(Boolean);

      // Tailwind v4 rounded-full compiles to calc(infinity * 1px) and stays valid without emitting Infinitypx.
      const avatar = findById(page.root, "avatar");
      expect(avatar.style["border-top-left-radius"]).toBe("calc(infinity * 1px)");
      expect(avatar.style["border-bottom-right-radius"]).toBe("calc(infinity * 1px)");

      // Bounded CSS Values 4 math expressions with infinity/pi compute cleanly; unbounded ones never emit Infinitypx.
      const clamped = findById(page.root, "clamped");
      expect(clamped.text["font-size"]).toBe("24px");
      expect(clamped.text["letter-spacing"]).toBe("3.1416px");
      const unbounded = findById(page.root, "unbounded");
      expect(unbounded.text["line-height"]).not.toContain("Infinity");

      // Preflight strips vendor declarations (-webkit-text-decoration) so <a> emits zero vendor-declaration warnings.
      const vendorWarnings = messages.list.filter((m: any) => String(m.what ?? m).includes("-webkit-text-decoration"));
      expect(vendorWarnings).toEqual([]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("React form controls: textarea defaultValue/value becomes inner text and select defaultValue/value marks option selected", async () => {
    const src = `
      export default function FormDemo() {
        return (
          <form>
            <textarea id="bio" defaultValue="Product designer at Alpine." placeholder="Bio..." />
            <textarea id="ctrl" value="Controlled wins" defaultValue="Ignored" />
            <textarea id="explicit" defaultValue="Ignored">Child text wins</textarea>
            <select id="tz" defaultValue="pst">
              <option value="est" selected>Eastern</option>
              <optgroup label="West">
                <option value="pst">Pacific</option>
              </optgroup>
            </select>
            <select id="tags" multiple value={["alpha", "Gamma", "A B"]}>
              <option value="alpha">Alpha</option>
              <option value="beta">Beta</option>
              <option>Gamma</option>
              <option>{"A   B"}</option>
            </select>
            <textarea id="leadnl" value={"\\nFirst line"} />
          </form>
        );
      }
    `;
    const lowered = lowerJsxSource(src, "/tmp/FormDemo.tsx");
    expect(lowered.html).toContain('<textarea id="bio" placeholder="Bio...">Product designer at Alpine.</textarea>');
    expect(lowered.html).not.toContain('id="bio" value=');
    expect(lowered.html).toContain('<textarea id="ctrl">Controlled wins</textarea>');
    expect(lowered.html).toContain('<textarea id="explicit">Child text wins</textarea>');
    expect(lowered.html).toContain('<textarea id="leadnl">\n\nFirst line</textarea>');
    expect(lowered.html).toContain('<select id="tz">');
    expect(lowered.html).not.toContain('<select id="tz" value=');
    expect(lowered.html).toContain('<option value="est">Eastern</option>');
    expect(lowered.html).toContain('<option value="pst" selected>Pacific</option>');
    expect(lowered.html).toContain('<option value="alpha" selected>Alpha</option>');
    expect(lowered.html).toContain('<option value="beta">Beta</option>');
    expect(lowered.html).toContain('<option selected>Gamma</option>');
    expect(lowered.html).toContain('<option selected>A   B</option>');

    // Verify parse5 preserves the leading newline in <textarea> and matches normalized option values end-to-end.
    const dir = mkdtempSync(join(tmpdir(), "h2f-jsx-forms-"));
    try {
      const entry = join(dir, "FormDemo.tsx");
      writeFileSync(entry, src);
      const { page } = await readPageAsync(entry, { viewport: { width: 390, height: 844 }, siteRoot: dir });
      const findById = (n: any, id: string): any =>
        n?.attrs?.id === id ? n : (n?.children ?? []).map((c: any) => findById(c, id)).find(Boolean);
      expect(findById(page.root, "leadnl").control.value).toBe("\nFirst line");
      expect(findById(page.root, "tz").control.value).toBe("pst");
      const tagsOpts = findById(page.root, "tags").control.options;
      expect(tagsOpts.filter((o: any) => o.selected).map((o: any) => o.value)).toEqual(["alpha", "Gamma", "A B"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }

    // Repeated references to a large shared <select value={big}> array stay metered by maxSteps.
    const bigSrc = `
      const BIG = ${JSON.stringify(Array.from({ length: 40 }, (_, i) => `v${i}`))};
      export default function ManySelects() {
        return <div>{BIG.map((k) => <select key={k} multiple value={BIG}><option value="v0">0</option></select>)}</div>;
      }
    `;
    expect(() => lowerJsxSource(bigSrc, "/tmp/ManySelects.tsx", { limits: { maxSteps: 500 } })).toThrow(/budget|steps|limit/i);
  });

  test("Wave 16B: Outer>Inner wrapper chain, data-h2f-slot, array pipelines + data-h2f-item, bumped props cap, and clean SVG stripping", async () => {
    const dir = scratch("jsx-wave16-proto-");
    put(
      join(dir, "components/GlassCard.tsx"),
      `
      export function GlassCard({ children, onClick }: { children?: any; onClick?: () => void }) {
        return (
          <div className="rounded-2xl bg-[#141624] p-4" onClick={onClick}>
            {children}
          </div>
        );
      }
      `,
    );
    put(
      join(dir, "components/PricingCard.tsx"),
      `
      import { GlassCard } from "./GlassCard";
      export function PricingCard({
        title,
        price,
        featured = false,
        icon,
        footer,
        children,
        onSelect,
      }: {
        title: string;
        price: string;
        featured?: boolean;
        icon?: any;
        footer?: any;
        children?: any;
        onSelect?: () => void;
      }) {
        return (
          <GlassCard onClick={onSelect}>
            <div className="flex items-center gap-2">
              {icon}
              <span>{title}</span>
              <span>{price}</span>
            </div>
            {children}
            {footer}
          </GlassCard>
        );
      }
      `,
    );
    const entry = join(dir, "Plans.tsx");
    put(
      entry,
      `
      import { PricingCard } from "./components/PricingCard";
      const PLANS = [
        { id: "a", title: "Starter", price: "$0", featured: false, active: true },
        { id: "b", title: "Pro", price: "$29", featured: true, active: true },
        { id: "c", title: "Hidden", price: "$99", featured: false, active: false },
      ];
      const BigProps = (p: Record<string, any>) => <div id="bigprops">{p.p15}</div>;
      export default function Plans() {
        const many = Object.fromEntries(Array.from({ length: 16 }, (_, i) => [\`p\${i}\`, \`v\${i}\`]));
        return (
          <div className="flex flex-col gap-4">
            <div id="plan-list" className="flex flex-col gap-3">
              {PLANS.filter((x) => x.active).slice(0, 2).reverse().map((plan) => (
                <PricingCard
                  key={plan.id}
                  title={plan.title}
                  price={plan.price}
                  featured={plan.featured}
                  icon={
                    <svg id={\`icon-\${plan.id}\`} width={16} height={16} viewBox="0 0 24 24">
                      <path d="M4 12h16" />
                    </svg>
                  }
                  footer={plan.featured ? <button id={\`foot-\${plan.id}\`}>Choose</button> : null}
                >
                  <p id={\`body-\${plan.id}\`}>Plan body</p>
                </PricingCard>
              ))}
            </div>
            <BigProps {...many} />
          </div>
        );
      }
      `,
    );

    const { page } = await readPageAsync(entry, { viewport: { width: 390, height: 844 }, siteRoot: dir });
    const collect = (n: any, out: any[] = []): any[] => {
      if (n && typeof n === "object" && n.tag) {
        out.push(n);
        for (const c of n.children ?? []) collect(c, out);
      }
      return out;
    };
    const all = collect(page.root);

    // 1. Array pipeline `.filter().slice().reverse().map()` extracts `PLANS` into `repeat`
    //    and stamps `itemOf` (`PLANS:0`, `PLANS:1`) on each mapped card.
    const list = all.find((n) => n.attrs?.id === "plan-list");
    expect(list.component?.repeat).toBe("PLANS");

    const cards = all.filter((n) => n.component?.name === "PricingCard");
    expect(cards).toHaveLength(2);
    expect(cards[0].component.chain).toEqual(["PricingCard", "GlassCard"]);
    expect(cards[0].name).toBe("PricingCard");
    expect(cards[0].component.props).toEqual({ title: "Pro", price: "$29", featured: true });
    expect(cards[0].component.callbacks).toEqual(["onSelect"]);
    expect(cards[0].component.itemOf).toBe("PLANS:0");
    expect(cards[0].component.sourceModule).toBe("components/PricingCard.tsx");
    expect(cards[1].component.props).toEqual({ title: "Starter", price: "$0", featured: false });
    expect(cards[1].component.itemOf).toBe("PLANS:1");

    // 2. Slot provenance (`icon`, `footer`, `children`) stamped cleanly AND stripped from SVG XML.
    const iconB = all.find((n) => n.attrs?.id === "icon-b");
    expect(iconB.component?.slot).toBe("icon");
    expect(iconB.svg).not.toContain("data-h2f-");
    const footB = all.find((n) => n.attrs?.id === "foot-b");
    expect(footB.component?.slot).toBe("footer");
    const bodyB = all.find((n) => n.attrs?.id === "body-b");
    expect(bodyB.component?.slot).toBe("children");

    // 3. `data-h2f-props` preserves all 16 scalar props.
    const big = all.find((n) => n.attrs?.id === "bigprops");
    expect(Object.keys(big.component?.props ?? {}).length).toBe(16);
    expect(big.component?.props?.p15).toBe("v15");
  });
});

describe("Wave 24B authored component provenance", () => {
  test("keeps imported frames, defaults, lexical object paths and conditional sources on the same DOM root", async () => {
    const dir = scratch("jsx-frames-");
    put(join(dir, "Surface.tsx"), `
      interface Props { tone: string; onPress?: () => void; children: any }
      export function Surface(props: Props) {
        return <section id="frame" title={props.tone} onClick={props.onPress}>{props.children}</section>;
      }
    `);
    const file = join(dir, "App.tsx");
    put(file, `
      import {Surface} from "./Surface";
      function PlanCard({user: person, admin, badge = "Guest", onSelect}) {
        const {name: label} = person;
        return <Surface tone="blue" onPress={onSelect}>
          <div id="body">
            <span id="label" title={person.avatar} style={{color: person.color}}>{label}</span>
            {admin && <b>Admin</b>}{badge ? <i>{badge}</i> : null}
          </div>
        </Surface>;
      }
      export default function App() {
        return <main><PlanCard user={{name:"Ava", avatar:"same", color:"red"}} admin={false} /></main>;
      }
    `);
    const { page } = await readPageAsync(file, { siteRoot: dir, viewport: { width: 390, height: 844 } });
    expect(page.components.Surface).toEqual({
      props: ["tone", "onPress", "children"], callbacks: ["onPress"], source: "Surface.tsx",
      propTypes: { tone: "string", onPress: "callback" },
    });
    expect(page.components.PlanCard).toEqual({
      props: ["user", "admin", "badge", "onSelect"], defaults: { badge: "Guest" },
      callbacks: ["onSelect"], source: "App.tsx",
    });
    const find = (n: any, id: string): any => n.attrs?.id === id ? n : n.children?.map((c: any) => find(c, id)).find(Boolean);
    const frame = find(page.root, "frame").component;
    const props = { "user.name": "Ava", "user.avatar": "same", "user.color": "red", admin: false };
    expect(frame.name).toBe("PlanCard");
    expect(frame.props).toEqual(props);
    expect(frame.frames).toEqual([
      { name: "PlanCard", props, callbacks: ["onSelect"], source: "App.tsx" },
      { name: "Surface", props: { tone: "blue" }, callbacks: ["onPress", "onSelect"], source: "Surface.tsx",
        owner: "PlanCard", bind: { onPress: "onSelect" } },
    ]);
    expect(frame.bind).toEqual({ title: "tone", onClick: "onPress" });
    expect(find(page.root, "body").component).toMatchObject({
      owner: "PlanCard", slot: "children", slotOwner: "Surface", cond: ["admin", "badge"],
    });
    expect(find(page.root, "label").component.bind).toEqual({
      text: "user.name", title: "user.avatar", "style.color": "user.color",
    });
    expect(JSON.stringify(page.components)).not.toContain(dir);
  });

  test("bounded metadata keeps fields past 20 props and 1024 characters, without serializing VNodes or spoofed bindings", async () => {
    const dir = scratch("jsx-props-");
    const file = join(dir, "Example.jsx");
    put(file, `
      function Detail(props) {
        return <div data-h2f-frames="[]" data-h2f-owner="fake" data-h2f-cond='["bad"]' data-h2f-bind='{"text":"bad"}'>{props.p28}</div>;
      }
      export default function Example() {
        return <Detail value="${"x".repeat(1200)}" extra={{icon: <i/>, name: "Jane"}} ${Array.from({length: 30}, (_, i) => 'p' + i + '={' + i + '}').join(' ')} />;
      }
    `);
    const { page } = await readPageAsync(file, { viewport: { width: 390, height: 844 } });
    const find = (n: any): any => n.component?.name ? n.component : n.children?.map(find).find(Boolean);
    const detail = find(page.root);
    expect(detail.frames).toHaveLength(1);
    expect(detail.props.value).toHaveLength(1200);
    expect(detail.props.p29).toBe(29);
    expect(detail.props["extra.name"]).toBe("Jane");
    expect(Object.keys(detail.props)).toHaveLength(32);
    expect(detail.bind).toEqual({ text: "p28" });
    expect(detail.cond).toBeUndefined();
  });
});
