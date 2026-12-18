// Stateless, in-process Tailwind CSS v4 compiler for Pure UI-JSX inputs.
// Embeds Tailwind's built-in theme, preflight, and utilities sheets via text
// imports so `bun build --compile` produces a self-contained `h2f-reader`.

import postcss from "postcss";
import { __unstable__loadDesignSystem } from "tailwindcss";
import themeCss from "tailwindcss/theme.css" with { type: "text" };
import preflightCss from "tailwindcss/preflight.css" with { type: "text" };
import utilitiesCss from "tailwindcss/utilities.css" with { type: "text" };

const INDEX_CSS = [
  "@layer theme, base, components, utilities;",
  '@import "./theme.css" layer(theme);',
  '@import "./preflight.css" layer(base);',
  '@import "./utilities.css" layer(utilities);',
].join("\n");

type DesignSystem = Awaited<ReturnType<typeof __unstable__loadDesignSystem>>;

let cachedDesignSystem: DesignSystem | null = null;
let cachedThemeLayer = "";
let cachedPreflightLayer = "";
let initPromise: Promise<DesignSystem> | null = null;

/** Drops standalone Firefox/WebKit vendor form-control quirk rules from
 *  Tailwind's preflight via PostCSS AST so h2f's static reader emits no
 *  spurious vendor-selector warnings while keeping all standard preflight
 *  resets (`box-sizing: border-box`, `margin: 0`, `padding: 0`, etc.) intact. */
function cleanPreflightCss(css: string): string {
  const root = postcss.parse(css);
  root.walkRules((rule) => {
    if (/(?::-moz-|::-webkit-)/.test(rule.selector)) {
      rule.remove();
    }
  });
  return `@layer base {\n${root.toString()}\n}`;
}

function buildThemeLayer(ds: DesignSystem): string {
  const decls: string[] = [];
  for (const [key, entry] of ds.theme.entries()) {
    const val = (entry as any)?.value;
    if (typeof val === "string" && key.startsWith("--")) {
      decls.push(`  ${key}: ${val};`);
    }
  }
  return `@layer theme {\n  :root, :host {\n${decls.join("\n")}\n  }\n}`;
}

async function loadDesignSystem(): Promise<DesignSystem> {
  const ds = await __unstable__loadDesignSystem('@import "tailwindcss";', {
    loadStylesheet: async (id: string) => {
      if (id === "tailwindcss" || id === "tailwindcss/index.css") {
        return { path: "tailwindcss/index.css", base: "/", content: INDEX_CSS };
      }
      if (id === "./theme.css" || id === "tailwindcss/theme.css") {
        return { path: "tailwindcss/theme.css", base: "/", content: themeCss };
      }
      if (id === "./preflight.css" || id === "tailwindcss/preflight.css") {
        return { path: "tailwindcss/preflight.css", base: "/", content: preflightCss };
      }
      if (id === "./utilities.css" || id === "tailwindcss/utilities.css") {
        return { path: "tailwindcss/utilities.css", base: "/", content: utilitiesCss };
      }
      throw new Error(`unsupported Tailwind stylesheet import: ${id}`);
    },
  });
  cachedThemeLayer = buildThemeLayer(ds);
  cachedPreflightLayer = cleanPreflightCss(preflightCss);
  cachedDesignSystem = ds;
  return ds;
}

/** Pre-warms the in-process Tailwind v4 design system so synchronous `readPage()`
 *  calls can compile utility classes for `.jsx`/`.tsx` inputs with zero leakage. */
export async function prepareTailwind(): Promise<void> {
  if (cachedDesignSystem) return;
  initPromise ??= loadDesignSystem();
  await initPromise;
}

export function isTailwindReady(): boolean {
  return cachedDesignSystem !== null;
}

/** Compiles only the Tailwind utility classes actually present in [candidates].
 *  Stateless across calls; returns "" when no Tailwind utility matched (so pure
 *  custom-CSS / inline-style JSX files are not altered by Tailwind preflight). */
export function compileTailwindClasses(candidates: Iterable<string>): string {
  if (!cachedDesignSystem) return "";
  const unique = [...new Set(candidates)].filter(Boolean);
  if (unique.length === 0) return "";

  // Order candidates by Tailwind's canonical specificity/cascade order.
  const ordered = cachedDesignSystem
    .getClassOrder(unique)
    .sort(([, a], [, b]) => {
      if (a === b) return 0;
      if (a === null) return -1;
      if (b === null) return 1;
      return a < b ? -1 : 1;
    })
    .map(([name]) => name);

  const rawRules = cachedDesignSystem.candidatesToCss(ordered).filter((r): r is string => r !== null);
  if (rawRules.length === 0) return "";

  // Hoist `@property` rules to top level (CSS requires `@property` outside `@layer` blocks)
  // and deduplicate them across utilities.
  const properties = new Map<string, string>();
  const utilityRules: string[] = [];
  const propRx = /@property\s+(--[\w-]+)\s*\{[^}]*\}/g;

  for (const rule of rawRules) {
    const stripped = rule
      .replace(propRx, (match, name: string) => {
        if (!properties.has(name)) properties.set(name, match.trim());
        return "";
      })
      .trim();
    if (stripped) utilityRules.push(stripped);
  }

  return [
    "@layer theme, base, components, utilities;",
    cachedThemeLayer,
    cachedPreflightLayer,
    `@layer utilities {\n${utilityRules.join("\n")}\n}`,
    ...[...properties.values()],
  ].join("\n");
}
