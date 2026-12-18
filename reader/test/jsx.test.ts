import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { readPageAsync } from "../src/build.ts";
import {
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
      ["imported hook", `import { useState } from "react"; export default function A() { return <div />; }`, "FORBIDDEN_HOOK"],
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
