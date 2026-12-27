// Stateless, in-process Tailwind CSS v4 compiler for Pure UI-JSX inputs.
// Embeds Tailwind's built-in theme, preflight, and utilities sheets via text
// imports so `bun build --compile` produces a self-contained `h2f-reader`.

import postcss from "postcss";
import { __unstable__loadDesignSystem, compile } from "tailwindcss";
import themeCss from "tailwindcss/theme.css" with { type: "text" };
import preflightCss from "tailwindcss/preflight.css" with { type: "text" };
import utilitiesCss from "tailwindcss/utilities.css" with { type: "text" };

const INDEX_CSS = [
  "@layer theme, base, components, utilities;",
  '@import "./theme.css" layer(theme);',
  '@import "./preflight.css" layer(base);',
  '@import "./utilities.css" layer(utilities);',
].join("\n");

const STATIC_THEME_CSS = themeCss.replace("@theme default {", "@theme default static {");
const BUILTIN_ANIMATE_UTILITIES = ["animate-spin", "animate-ping", "animate-pulse", "animate-bounce"];

type DesignSystem = Awaited<ReturnType<typeof __unstable__loadDesignSystem>>;

let cachedDesignSystem: DesignSystem | null = null;
let cachedThemeLayer = "";
let cachedPreflightLayer = "";
let cachedKeyframes = new Map<string, string>();
let initPromise: Promise<DesignSystem> | null = null;

function makeLoader(themeSource: string) {
  return async (id: string) => {
    if (id === "tailwindcss" || id === "tailwindcss/index.css") {
      return { path: "tailwindcss/index.css", base: "/", content: INDEX_CSS };
    }
    if (id === "./theme.css" || id === "tailwindcss/theme.css") {
      return { path: "tailwindcss/theme.css", base: "/", content: themeSource };
    }
    if (id === "./preflight.css" || id === "tailwindcss/preflight.css") {
      return { path: "tailwindcss/preflight.css", base: "/", content: preflightCss };
    }
    if (id === "./utilities.css" || id === "tailwindcss/utilities.css") {
      return { path: "tailwindcss/utilities.css", base: "/", content: utilitiesCss };
    }
    throw new Error(`unsupported Tailwind stylesheet import: ${id}`);
  };
}

/** Strips Firefox/WebKit vendor form-control quirk selectors and vendor-prefixed
 *  preflight fallback declarations (`-webkit-text-decoration`, `-webkit-text-size-adjust`,
 *  `-webkit-tap-highlight-color`) from compiled Tailwind preflight via PostCSS AST
 *  so h2f's static reader emits no spurious vendor warnings while preserving every
 *  standard preflight reset and compiled theme font stack. */
function stripVendorPreflight(atRule: postcss.AtRule): string {
  atRule.walkDecls((decl) => {
    if (/^-(?:webkit|moz|ms)-/i.test(decl.prop)) {
      decl.remove();
    }
  });
  atRule.walkRules((rule) => {
    const kept = rule.selectors.filter((sel) => !/(?::-moz-|::-webkit-)/.test(sel));
    if (kept.length === 0 || rule.nodes.length === 0) {
      rule.remove();
    } else if (kept.length !== rule.selectors.length) {
      rule.selectors = kept;
    }
  });
  return atRule.toString();
}

async function loadDesignSystem(): Promise<DesignSystem> {
  const [compiled, ds] = await Promise.all([
    compile(INDEX_CSS, { loadStylesheet: makeLoader(STATIC_THEME_CSS) }),
    __unstable__loadDesignSystem('@import "tailwindcss";', { loadStylesheet: makeLoader(themeCss) }),
  ]);

  // Compile theme, preflight, and built-in keyframes through Tailwind's own
  // compiler once so `--theme(...)` expressions and `@keyframes` are fully resolved.
  const fullCompiled = compiled.build(BUILTIN_ANIMATE_UTILITIES);
  const root = postcss.parse(fullCompiled);

  let themeLayer = "";
  let baseLayer = "";
  const keyframes = new Map<string, string>();

  for (const node of root.nodes) {
    if (node.type !== "atrule") continue;
    if (node.name === "layer" && node.params.trim() === "theme") {
      themeLayer = node.toString();
    } else if (node.name === "layer" && node.params.trim() === "base") {
      baseLayer = stripVendorPreflight(node);
    } else if (node.name === "keyframes") {
      const name = node.params.trim();
      if (name) keyframes.set(name, node.toString());
    }
  }

  cachedThemeLayer = themeLayer;
  cachedPreflightLayer = baseLayer;
  cachedKeyframes = keyframes;
  cachedDesignSystem = ds;
  return ds;
}

/** Pre-warms the in-process Tailwind v4 design system so synchronous `readPage()`
 *  calls can compile utility classes for `.jsx`/`.tsx` inputs with zero leakage. */
export async function prepareTailwind(): Promise<void> {
  if (cachedDesignSystem) return;
  initPromise ??= loadDesignSystem().catch((err) => {
    initPromise = null;
    throw err;
  });
  await initPromise;
}

export function isTailwindReady(): boolean {
  return cachedDesignSystem !== null;
}

/** Orders candidates by Tailwind's canonical specificity/cascade order. */
export function sortUtilities(candidates: string[]): string[] {
  if (!cachedDesignSystem) return candidates;
  return cachedDesignSystem
    .getClassOrder(candidates)
    .sort(([, a], [, b]) => {
      if (a === b) return 0;
      if (a === null) return -1;
      if (b === null) return 1;
      return a < b ? -1 : 1;
    })
    .map(([name]) => name);
}

/** The rule of one utility class with [selector] in place of the class, or null where Tailwind has no such utility. */
export function utilityRule(token: string, selector: string): string | null {
  const css = cachedDesignSystem?.candidatesToCss([token])[0];
  if (!css) return null;
  const rules = postcss.parse(css).nodes.filter((n) => n.type === "rule");
  for (const rule of rules) rule.selector = selector;
  return rules.join("\n");
}

/** Compiles only the Tailwind utility classes actually present in [candidates].
 *  Stateless across calls; returns "" when no Tailwind utility matched (so pure
 *  custom-CSS / inline-style JSX files are not altered by Tailwind preflight).
 *  Throws an actionable error if called synchronously on a cold process with
 *  non-empty candidates before `prepareTailwind()` / `readPageAsync()`. */
export function compileTailwindClasses(candidates: Iterable<string>): string {
  const unique = [...new Set(candidates)].filter(Boolean);
  if (unique.length === 0) return "";
  if (!cachedDesignSystem) {
    throw new Error(
      "Tailwind CSS compiler is not initialized for synchronous readPage() on JSX/TSX inputs; " +
        "call `await prepareTailwind()` first, use `readPageAsync()`, or pass `{ tailwind: false }`.",
    );
  }

  const rawRules = cachedDesignSystem.candidatesToCss(sortUtilities(unique)).filter((r): r is string => r !== null);
  if (rawRules.length === 0) return "";

  // Hoist `@property` rules to top level (CSS requires `@property` outside `@layer` blocks),
  // deduplicate them across utilities, and collect any referenced built-in `@keyframes`.
  const properties = new Map<string, string>();
  const usedKeyframes = new Map<string, string>();
  const utilityRules: string[] = [];

  const trackKeyframes = (declValue: string) => {
    for (const [kfName, kfCss] of cachedKeyframes) {
      if (usedKeyframes.has(kfName)) continue;
      const rx = new RegExp(`(?:--animate-${kfName}\\b|\\b${kfName}\\b)`);
      if (rx.test(declValue)) usedKeyframes.set(kfName, kfCss);
    }
  };

  for (const rawRule of rawRules) {
    const ast = postcss.parse(rawRule);
    ast.walkAtRules("property", (atRule) => {
      const name = atRule.params.trim();
      if (name && !properties.has(name)) properties.set(name, atRule.toString().trim());
      atRule.remove();
    });
    ast.walkDecls((decl) => {
      if (decl.prop === "animation" || decl.prop === "animation-name") {
        trackKeyframes(decl.value);
      }
    });
    const stripped = ast.toString().trim();
    if (stripped) utilityRules.push(stripped);
  }

  return [
    "@layer theme, base, components, utilities;",
    cachedThemeLayer,
    cachedPreflightLayer,
    `@layer utilities {\n${utilityRules.join("\n")}\n}`,
    ...[...usedKeyframes.values()],
    ...[...properties.values()],
  ]
    .filter(Boolean)
    .join("\n");
}
