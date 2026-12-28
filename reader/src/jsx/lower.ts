// Sandboxed Pure UI-JSX AST evaluator and HTML/CSS lowerer.
// Evaluates validated Pure UI-JSX modules with ZERO eval/new Function/arbitrary JS
// execution, resolves confined relative imports, compiles used Tailwind v4 utility
// classes, and stamps explicit component/prop/callback provenance attributes for h2f.
// Handlers are never run: the calls they would make are resolved to typed event
// bindings (events.ts) and to actions on bounded component state (state.ts).

import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { dirname, relative, resolve, sep } from "node:path";
import {
  ALLOWED_GLOBAL_FUNCTIONS,
  ALLOWED_NAMESPACE_CONSTANTS,
  ALLOWED_NAMESPACE_METHODS,
  ALLOWED_PURE_METHODS,
  extractRuntimeRelativeImports,
  JsxValidationError,
  parseAndValidateJsx,
  stateLiteral,
  type ComponentDeclInfo,
  type ValidatedModule,
} from "./validate.ts";
import {
  ENUMERATED_BOOLEAN_ATTRS,
  escapeHtmlAttr,
  escapeHtmlText,
  FORBIDDEN_INTRINSIC_TAGS,
  HTML_BOOLEAN_ATTRS,
  jsxAttrToHtml,
  serializeRawStyleText,
  styleObjectToCss,
  VALID_HTML_ATTR_RX,
  VALID_TAG_RX,
  VOID_HTML_TAGS,
} from "./style.ts";
import { compileTailwindClasses, sortUtilities, utilityRule } from "./tailwind.ts";
import {
  dropEventArgs,
  eventTrigger,
  isPlainClick,
  type CallbackHop,
  type EventArg,
  type EventBinding,
  type EventTrigger,
  type ItemKey,
} from "./events.ts";
import {
  addStateValue,
  lowerStates,
  type StateAction,
  type StateAssignment,
  type StateRender,
  type StateSlot,
  type StateValue,
} from "./state.ts";
import {
  isVElement,
  isVNode,
  VNODE,
  type ComponentFrame,
  type PropBindings,
  type VElement,
  type VFragment,
  type VNode,
} from "./vnode.ts";

const DEFAULT_MAX_STEPS = 100_000;
const DEFAULT_MAX_DEPTH = 64;
const DEFAULT_MAX_IMPORT_DEPTH = 32;
const DEFAULT_MAX_IMPORT_BYTES = 2 * 1024 * 1024;
const DEFAULT_MAX_NODES = 50_000;
const DEFAULT_MAX_STRING_BYTES = 2 * 1024 * 1024;
const DEFAULT_MAX_ARRAY_ITEMS = 50_000;

const EVENT_PROP_RX = /^on[A-Z]/;
const FORBIDDEN_KEYS = new Set(["__proto__", "prototype", "constructor"]);
const RESERVED_H2F_ATTRS = new Set([
  "data-h2f-callback",
  "data-h2f-events",
  "data-h2f-key",
  "data-h2f-set",
  "data-h2f-state",
  "data-h2f-when",
  "data-h2f-component",
  "data-h2f-frames",
  "data-h2f-bind",
  "data-h2f-cond",
  "data-h2f-owner",
  "data-h2f-slot-owner",
  "data-h2f-props",
  "data-h2f-callbacks",
  "data-h2f-repeat",
  "data-h2f-list",
  "data-h2f-item",
  "data-h2f-slot",
  "data-h2f-source",
]);
const ARRAY_PIPELINE_METHODS = new Set([
  "filter",
  "slice",
  "toSorted",
  "sort",
  "reverse",
  "toReversed",
  "concat",
  "flat",
  "flatMap",
  "map",
]);
export const MODULE_EXTS = ["", ".tsx", ".jsx", ".ts", ".js", "/index.tsx", "/index.jsx", "/index.ts", "/index.js"];

export type JsxLimits = {
  maxSteps?: number;
  maxDepth?: number;
  maxImportDepth?: number;
  maxImportBytes?: number;
  maxNodes?: number;
  maxStringBytes?: number;
  maxArrayItems?: number;
  maxTypeVisits?: number;
};

export type JsxLowerOpts = {
  siteRoot?: string;
  componentName?: string;
  tailwind?: boolean;
  limits?: JsxLimits;
};

export type JsxLowerResult = {
  html: string;
  cssFiles: string[];
  tailwindUsed: boolean;
  components: ComponentDeclInfo[];
  warnings: string[];
};

// Private identity brands so untrusted input data can never forge evaluator
// values (VNodes, functions, callback slots, or builtins).
const PURE_FN = Symbol("PureFn");
const CALLBACK_SLOT = Symbol("CallbackSlot");
const BUILTIN_FN = Symbol("BuiltinFn");
const RETURN_SIGNAL = Symbol("ReturnSignal");
const COMPONENT_PROPS = Symbol("ComponentProps");
const STATE_SETTER = Symbol("StateSetter");
const EVENT_OBJECT = Object.freeze(Object.create(null));

class Scope {
  readonly bindings = new Map<string, unknown>();
  // Keep provenance separate from runtime values. Two props can have exactly
  // the same value, and a nested lambda can shadow either name.
  readonly propPaths = new Map<string, string>();
  /** A local initialized from an unresolved value cannot decide a handler guard. */
  readonly runtimeBindings = new Set<string>();
  /** Parameters of a handler, by the argument each one takes. */
  readonly handlerParams = new Map<string, number>();
  readonly states = new Map<string, StateSlot>();
  constructor(readonly parent: Scope | null = null, readonly owner: string | undefined = parent?.owner) {}
  path(key: string): string | undefined {
    return this.bindings.has(key) ? this.propPaths.get(key) : this.parent?.path(key);
  }
  dependsOnRuntime(key: string): boolean {
    if (!this.bindings.has(key)) return this.parent?.dependsOnRuntime(key) ?? false;
    return this.runtimeBindings.has(key) || (this.propPaths.has(key) && this.bindings.get(key) === undefined);
  }
  handlerParam(key: string): number | undefined {
    return this.bindings.has(key) ? this.handlerParams.get(key) : this.parent?.handlerParam(key);
  }
  state(key: string): StateSlot | undefined {
    return this.bindings.has(key) ? this.states.get(key) : this.parent?.state(key);
  }
  get(key: string): unknown {
    if (this.bindings.has(key)) return this.bindings.get(key);
    return this.parent?.get(key);
  }
  has(key: string): boolean {
    if (this.bindings.has(key)) return true;
    return this.parent?.has(key) ?? false;
  }
  set(key: string, val: unknown): void {
    this.bindings.set(key, val);
  }
}

type PureFn = {
  readonly [PURE_FN]: true;
  name: string;
  node: any;
  env: Scope;
  callbackProps: readonly string[];
  isComponent: boolean;
  isFragment?: boolean;
  sourceFile?: string;
};

type BuiltinFn = {
  readonly [BUILTIN_FN]: string;
};

type CallbackSlot = {
  readonly [CALLBACK_SLOT]: true;
  propName: string;
  /** The component whose prop this is; none for a callback of the screen. */
  owner?: string;
  /** What the caller passed for the prop, if anything. */
  handler?: unknown;
};

type StateSetter = {
  readonly [STATE_SETTER]: true;
  slot: StateSlot;
};

/** An argument of a handler call, with the value a further handler would be given. */
type HandlerArg = { arg: EventArg; raw: unknown };

type Effects = { calls: { name: string; args: EventArg[]; hops: CallbackHop[] }[]; sets: StateAction[] };

/** Handler statements use the ordinary block completion rules. Only their
 *  effects are collected, and their control flow must be decidable here. */
type HandlerEvaluation = {
  visit(expr: any, env: Scope): void;
  guard(expr: any, env: Scope): unknown;
};

const BREAK_SIGNAL = Symbol("BreakSignal");
const BUILTIN_NS = Symbol("BuiltinNs");
const INTL_FORMATTER = Symbol("IntlFormatter");

type ReturnSignal = { readonly [RETURN_SIGNAL]: true; value: unknown };
type BreakSignal = { readonly [BREAK_SIGNAL]: true };
type BuiltinNs = { readonly [BUILTIN_NS]: string };
type IntlFormatterObj = { readonly [INTL_FORMATTER]: Intl.NumberFormat };

function isBreakSignal(v: unknown): v is BreakSignal {
  return typeof v === "object" && v !== null && (v as any)[BREAK_SIGNAL] === true;
}

function isBuiltinNs(v: unknown): v is BuiltinNs {
  return typeof v === "object" && v !== null && typeof (v as any)[BUILTIN_NS] === "string";
}

function isIntlFormatter(v: unknown): v is IntlFormatterObj {
  return typeof v === "object" && v !== null && (v as any)[INTL_FORMATTER] instanceof Intl.NumberFormat;
}

function evalFail(file: string, node: any, message: string): never {
  const start = node?.loc?.start;
  throw new JsxValidationError("FORBIDDEN_EXPRESSION", message, file, start?.line ?? 1, (start?.column ?? 0) + 1);
}

const ALLOWED_NUMBER_FORMAT_OPTS = new Set([
  "style",
  "currency",
  "currencyDisplay",
  "currencySign",
  "unit",
  "unitDisplay",
  "notation",
  "compactDisplay",
  "signDisplay",
  "useGrouping",
  "minimumIntegerDigits",
  "minimumFractionDigits",
  "maximumFractionDigits",
  "minimumSignificantDigits",
  "maximumSignificantDigits",
]);

function makeNumberFormatter(args: unknown[], file: string, node: any): IntlFormatterObj {
  const rawLocale = args[0];
  const locale = typeof rawLocale === "string" && rawLocale.trim() ? rawLocale.trim() : "en-US";
  const rawOpts = args[1];
  const safeOpts: Record<string, unknown> = {};
  if (rawOpts && typeof rawOpts === "object" && !Array.isArray(rawOpts)) {
    for (const k of Object.keys(rawOpts as Record<string, unknown>)) {
      if (!ALLOWED_NUMBER_FORMAT_OPTS.has(k)) continue;
      const v = (rawOpts as Record<string, unknown>)[k];
      if (typeof v === "string" || typeof v === "number" || typeof v === "boolean") safeOpts[k] = v;
    }
  }
  try {
    return { [INTL_FORMATTER]: new Intl.NumberFormat(locale, safeOpts as Intl.NumberFormatOptions) };
  } catch (err) {
    evalFail(file, node, `invalid Intl.NumberFormat options: ${(err as Error).message}`);
  }
}

function isPureFn(v: unknown): v is PureFn {
  return typeof v === "object" && v !== null && (v as any)[PURE_FN] === true;
}

function isBuiltinFn(v: unknown): v is BuiltinFn {
  return typeof v === "object" && v !== null && typeof (v as any)[BUILTIN_FN] === "string";
}

function isCallbackSlot(v: unknown): v is CallbackSlot {
  return typeof v === "object" && v !== null && (v as any)[CALLBACK_SLOT] === true;
}

function isStateSetter(v: unknown): v is StateSetter {
  return typeof v === "object" && v !== null && (v as any)[STATE_SETTER] === true;
}

/** Whether [v] can stand for an event handler. */
function isHandler(v: unknown): v is PureFn | CallbackSlot | StateSetter {
  return isPureFn(v) || isCallbackSlot(v) || isStateSetter(v);
}

function isReturnSignal(v: unknown): v is ReturnSignal {
  return typeof v === "object" && v !== null && (v as any)[RETURN_SIGNAL] === true;
}

function isComponentProps(v: unknown): boolean {
  return typeof v === "object" && v !== null && (v as any)[COMPONENT_PROPS] === true;
}

export function isJsxPath(filePath: string): boolean {
  return /\.(?:jsx|tsx)$/i.test(filePath);
}

/** React-compatible JSX text whitespace normalization. */
function cleanJsxText(raw: string): string {
  if (!raw.includes("\n") && !raw.includes("\r")) return raw;
  const lines = raw.split(/\r\n|\n|\r/);
  let lastNonEmpty = -1;
  for (let i = 0; i < lines.length; i++) {
    if (/[^ \t]/.test(lines[i]!)) lastNonEmpty = i;
  }
  if (lastNonEmpty < 0) return "";
  let out = "";
  for (let i = 0; i < lines.length; i++) {
    const isFirst = i === 0;
    const isLast = i === lines.length - 1;
    let line = lines[i]!.replace(/\t/g, " ");
    if (!isFirst) line = line.replace(/^[ ]+/, "");
    if (!isLast) line = line.replace(/[ ]+$/, "");
    if (line !== "") {
      if (out !== "") out += " ";
      out += line;
    }
  }
  return out;
}

function insideRoot(realPath: string, rootReal: string): boolean {
  const cleanRoot = rootReal.endsWith(sep) && rootReal.length > 1 ? rootReal.slice(0, -1) : rootReal;
  return realPath === cleanRoot || realPath.startsWith(cleanRoot + sep);
}

function safeCanonicalFileInside(target: string, rootReal: string): string | null {
  try {
    const real = realpathSync(target);
    if (!statSync(real).isFile()) return null;
    return insideRoot(real, rootReal) ? real : null;
  } catch {
    return null;
  }
}

function canonicalRootDir(siteRoot: string): string {
  const abs = resolve(siteRoot);
  if (!existsSync(abs)) return abs;
  const real = realpathSync(abs);
  if (!statSync(real).isDirectory()) {
    throw new Error(`site root "${siteRoot}" is not a directory`);
  }
  return real;
}

function resolveConfinedModule(fromFile: string, specifier: string, rootReal: string): string {
  const baseDir = dirname(fromFile);
  for (const ext of MODULE_EXTS) {
    const candidate = resolve(baseDir, specifier + ext);
    if (!existsSync(candidate)) continue;
    try {
      if (!statSync(candidate).isFile()) continue;
    } catch {
      continue;
    }
    const real = safeCanonicalFileInside(candidate, rootReal);
    if (!real) {
      throw new JsxValidationError("FORBIDDEN_IMPORT", `import "${specifier}" escapes site root`, fromFile);
    }
    return real;
  }
  throw new Error(`${fromFile}: cannot resolve relative import "${specifier}"`);
}

function resolveConfinedCss(fromFile: string, specifier: string, rootReal: string): string {
  const candidate = resolve(dirname(fromFile), specifier);
  if (!existsSync(candidate)) {
    throw new Error(`${fromFile}: cannot resolve CSS import "${specifier}"`);
  }
  const real = safeCanonicalFileInside(candidate, rootReal);
  if (!real) {
    throw new JsxValidationError("FORBIDDEN_IMPORT", `CSS import "${specifier}" escapes site root`, fromFile);
  }
  return real;
}

class Budget {
  readonly maxSteps: number;
  readonly maxDepth: number;
  readonly maxImportDepth: number;
  readonly maxImportBytes: number;
  readonly maxNodes: number;
  readonly maxStringBytes: number;
  readonly maxArrayItems: number;
  readonly maxTypeVisits?: number;

  steps = 0;
  importBytes = 0;
  nodes = 0;
  stringBytes = 0;
  arrayItems = 0;

  constructor(limits?: JsxLimits) {
    this.maxSteps = limits?.maxSteps ?? DEFAULT_MAX_STEPS;
    this.maxDepth = limits?.maxDepth ?? DEFAULT_MAX_DEPTH;
    this.maxImportDepth = limits?.maxImportDepth ?? DEFAULT_MAX_IMPORT_DEPTH;
    this.maxImportBytes = limits?.maxImportBytes ?? DEFAULT_MAX_IMPORT_BYTES;
    this.maxNodes = limits?.maxNodes ?? DEFAULT_MAX_NODES;
    this.maxStringBytes = limits?.maxStringBytes ?? DEFAULT_MAX_STRING_BYTES;
    this.maxArrayItems = limits?.maxArrayItems ?? DEFAULT_MAX_ARRAY_ITEMS;
    this.maxTypeVisits = limits?.maxTypeVisits;
  }

  step(file: string, node?: any): void {
    if (++this.steps > this.maxSteps) {
      const line = node?.loc?.start?.line ?? 1;
      throw new Error(`${file}:${line}: Pure UI-JSX evaluation exceeded step limit (${this.maxSteps})`);
    }
  }

  chargeImport(bytes: number, file: string): void {
    if (bytes < 0) return;
    this.importBytes += bytes;
    if (this.importBytes > this.maxImportBytes) {
      throw new Error(`${file}: Pure UI-JSX total imported source size exceeded limit (${this.maxImportBytes} bytes)`);
    }
  }

  chargeNodes(count: number, file: string): void {
    if (count <= 0) return;
    this.nodes += count;
    if (this.nodes > this.maxNodes) {
      throw new Error(`${file}: Pure UI-JSX virtual node budget exceeded (${this.maxNodes})`);
    }
  }

  chargeString(len: number, file: string): void {
    if (len <= 0) return;
    if (!Number.isFinite(len) || len > this.maxStringBytes || this.stringBytes + len > this.maxStringBytes) {
      throw new Error(`${file}: Pure UI-JSX string/HTML output budget exceeded (${this.maxStringBytes} chars)`);
    }
    this.stringBytes += len;
  }

  chargeArray(count: number, file: string): void {
    if (count <= 0) return;
    if (!Number.isFinite(count) || count > this.maxArrayItems || this.arrayItems + count > this.maxArrayItems) {
      throw new Error(`${file}: Pure UI-JSX array item budget exceeded (${this.maxArrayItems})`);
    }
    this.arrayItems += count;
  }
}

type ModuleExports = {
  validated: ValidatedModule;
  named: Map<string, unknown>;
  defaultExport?: unknown;
  /** Evaluates a default export written as JSX again, for another state of the screen. */
  renderDefault?: () => unknown;
  hasDefault: boolean;
};

class Evaluator {
  readonly budget: Budget;
  /** Where the evaluation is in the tree: elements, loop items and component instances. */
  private place: string[] = [""];
  private assignment: StateAssignment = new Map();
  private rendered: StateSlot[] = [];
  private readonly slots = new Map<string, StateSlot>();
  private evaluatingGuard = false;
  private runtimeReads = 0;
  usesState = false;
  screenName = "";
  private depth = 0;
  private importDepth = 0;
  private readonly loaded = new Map<string, ModuleExports>();
  private readonly loading = new Set<string>();
  readonly cssFiles: string[] = [];
  private readonly cssSeen = new Set<string>();
  readonly warnings: string[] = [];
  private readonly warnSeen = new Set<string>();
  readonly rootReal: string;

  declarations(): ComponentDeclInfo[] {
    const result: ComponentDeclInfo[] = [];
    for (const [file, mod] of this.loaded) {
      const source = relative(this.rootReal, file).split(sep).join("/");
      if (source.startsWith("../") || source.startsWith("/")) continue;
      for (const c of mod.validated.components) result.push({ ...c, source });
    }
    return result;
  }

  warn(msg: string): void {
    if (this.warnSeen.has(msg)) return;
    this.warnSeen.add(msg);
    this.warnings.push(msg);
  }

  constructor(siteRoot: string, limits?: JsxLimits) {
    this.rootReal = canonicalRootDir(siteRoot);
    this.budget = new Budget(limits);
  }

  loadFile(filePath: string): ModuleExports {
    const abs = resolve(filePath);
    if (!existsSync(abs)) {
      throw new Error(`${abs}: file not found`);
    }
    const real = safeCanonicalFileInside(abs, this.rootReal);
    if (!real) {
      throw new JsxValidationError("FORBIDDEN_IMPORT", `file "${filePath}" resolves outside site root`, filePath);
    }
    const cached = this.loaded.get(real);
    if (cached) return cached;
    if (this.loading.has(real)) {
      throw new Error(`${real}: circular module import detected`);
    }
    if (this.importDepth >= this.budget.maxImportDepth) {
      throw new Error(`${real}: Pure UI-JSX import depth exceeded limit (${this.budget.maxImportDepth})`);
    }
    const size = statSync(real).size;
    this.budget.chargeImport(size, real);
    const source = readFileSync(real, "utf8");
    this.importDepth++;
    try {
      return this.loadSource(source, real, /* alreadyCharged */ true);
    } finally {
      this.importDepth--;
    }
  }

  loadSource(source: string, filePath: string, alreadyCharged = false): ModuleExports {
    if (!alreadyCharged) {
      this.budget.chargeImport(Buffer.byteLength(source, "utf8"), filePath);
    }
    const validated = parseAndValidateJsx(source, filePath, {
      maxTypeVisits: this.budget.maxTypeVisits,
      maxTypeDepth: this.budget.maxDepth,
    });
    this.usesState ||= validated.usesState;
    this.loading.add(filePath);
    try {
      const env = new Scope(null);
      const named = new Map<string, unknown>();
      let defaultExport: unknown = undefined;
      let renderDefault: (() => unknown) | undefined;
      let hasDefault = false;

      // Built-in Fragment sentinel (for React.Fragment / Fragment and any alias).
      const fragmentSentinel: PureFn = {
        [PURE_FN]: true,
        name: "Fragment",
        node: null,
        env: new Scope(null),
        callbackProps: [],
        isComponent: false,
        isFragment: true,
      };
      const useState = { [BUILTIN_FN]: "useState" } satisfies BuiltinFn;
      const reactObj = { Fragment: fragmentSentinel, useState };
      env.set("Fragment", fragmentSentinel);
      env.set("React", reactObj);
      for (const alias of validated.reactBindings.fragmentAliases) {
        env.set(alias, fragmentSentinel);
      }
      for (const alias of validated.reactBindings.reactAliases) {
        env.set(alias, reactObj);
      }
      for (const alias of validated.reactBindings.useStateAliases) {
        env.set(alias, useState);
      }

      // Traverse CSS imports, module imports, and runtime re-exports in exact
      // source order (depth-first) so transitive stylesheets follow ESM cascade order.
      for (const imp of validated.imports) {
        if (imp.kind === "css") {
          const cssPath = resolveConfinedCss(filePath, imp.source, this.rootReal);
          if (!this.cssSeen.has(cssPath)) {
            this.cssSeen.add(cssPath);
            this.cssFiles.push(cssPath);
          }
          continue;
        }
        const target = resolveConfinedModule(filePath, imp.source, this.rootReal);
        const mod = this.loadFile(target);
        if (imp.kind === "reexport") continue;
        if (imp.defaultName) {
          if (!mod.hasDefault) throw new Error(`${filePath}: "${imp.source}" has no default export`);
          env.set(imp.defaultName, mod.defaultExport);
        }
        if (imp.namespaceName) {
          const ns: Record<string, unknown> = Object.create(null);
          for (const [k, v] of mod.named) ns[k] = v;
          if (mod.hasDefault) ns.default = mod.defaultExport;
          env.set(imp.namespaceName, ns);
        }
        for (const s of imp.named) {
          if (s.imported === "default") {
            if (!mod.hasDefault) throw new Error(`${filePath}: "${imp.source}" has no default export`);
            env.set(s.local, mod.defaultExport);
            continue;
          }
          if (!mod.named.has(s.imported)) {
            throw new Error(`${filePath}: "${imp.source}" does not export "${s.imported}"`);
          }
          env.set(s.local, mod.named.get(s.imported));
        }
      }

      const compMetaByName = new Map(validated.components.map((c) => [c.name, c]));

      // Bare JSX file (e.g. Paper `get_jsx` snippet).
      if (validated.isBareJsx) {
        const stmt = validated.ast.program.body.find((s: any) => s.type === "ExpressionStatement");
        const renderDefault = () => this.evalExpr(stmt.expression, env, filePath);
        defaultExport = renderDefault();
        hasDefault = true;
        const result: ModuleExports = { validated, named, defaultExport, renderDefault, hasDefault };
        this.loaded.set(filePath, result);
        return result;
      }

      // Pass 1: hoist function declarations so components can reference helpers declared below them.
      for (const stmt of validated.ast.program.body) {
        const decl =
          stmt.type === "ExportNamedDeclaration" || stmt.type === "ExportDefaultDeclaration"
            ? stmt.declaration
            : stmt;
        if (decl?.type === "FunctionDeclaration" && decl.id?.name) {
          const name = decl.id.name;
          const meta = compMetaByName.get(name);
          const fn: PureFn = {
            [PURE_FN]: true,
            name,
            node: decl,
            env,
            callbackProps: meta?.callbackProps ?? [],
            isComponent: /^[A-Z]/.test(name),
            sourceFile: filePath,
          };
          env.set(name, fn);
        }
      }

      // Pass 2: evaluate top-level declarations and exports in order, deferring
      // local export specifiers (`export { Card as default }`) until after all
      // top-level bindings are initialized.
      const pendingLocalExports: { local: string; exported: string; line: number }[] = [];
      for (const stmt of validated.ast.program.body) {
        switch (stmt.type) {
          case "VariableDeclaration":
            this.evalVarDecl(stmt, env, filePath, compMetaByName);
            break;
          case "ExportNamedDeclaration": {
            if (stmt.exportKind === "type") break;
            if (stmt.source) {
              const specs: any[] = stmt.specifiers ?? [];
              if (specs.length > 0 && specs.every((s) => s.exportKind === "type")) break;
              const target = resolveConfinedModule(filePath, stmt.source.value, this.rootReal);
              const mod = this.loadFile(target);
              for (const spec of specs) {
                if (spec.exportKind === "type") continue;
                if (spec.type === "ExportNamespaceSpecifier") {
                  const exported = spec.exported?.name ?? spec.exported?.value ?? "";
                  const ns: Record<string, unknown> = Object.create(null);
                  for (const [k, v] of mod.named) ns[k] = v;
                  if (mod.hasDefault) ns.default = mod.defaultExport;
                  named.set(exported, ns);
                } else if (spec.type === "ExportSpecifier") {
                  const local = spec.local?.name ?? spec.local?.value ?? "";
                  const exported = spec.exported?.name ?? spec.exported?.value ?? "";
                  let resolvedVal: unknown;
                  let found = false;
                  if (local === "default" && mod.hasDefault) {
                    resolvedVal = mod.defaultExport;
                    found = true;
                  } else if (mod.named.has(local)) {
                    resolvedVal = mod.named.get(local);
                    found = true;
                  }
                  if (!found) {
                    throw new Error(`${filePath}: "${stmt.source.value}" does not export "${local}"`);
                  }
                  if (exported === "default") {
                    defaultExport = resolvedVal;
                    hasDefault = true;
                  } else {
                    named.set(exported, resolvedVal);
                  }
                }
              }
              break;
            }
            if (stmt.declaration) {
              if (stmt.declaration.type === "FunctionDeclaration" && stmt.declaration.id?.name) {
                const name = stmt.declaration.id.name;
                named.set(name, env.get(name));
              } else if (stmt.declaration.type === "VariableDeclaration") {
                const bound = this.evalVarDecl(stmt.declaration, env, filePath, compMetaByName);
                for (const k of bound) named.set(k, env.get(k));
              }
            }
            for (const spec of stmt.specifiers ?? []) {
              if (spec.exportKind === "type") continue;
              if (spec.type === "ExportSpecifier") {
                const local = spec.local?.name ?? "";
                const exported = spec.exported?.name ?? spec.exported?.value ?? "";
                // Reserve key slot in source order so Pass 3 updates the binding
                // in-place without reordering `named` ahead of later exports.
                if (exported !== "default" && !named.has(exported)) {
                  named.set(exported, undefined);
                }
                pendingLocalExports.push({ local, exported, line: spec.loc?.start?.line ?? 1 });
              }
            }
            break;
          }
          case "ExportAllDeclaration": {
            if (stmt.exportKind === "type") break;
            const target = resolveConfinedModule(filePath, stmt.source.value, this.rootReal);
            const mod = this.loadFile(target);
            for (const [k, v] of mod.named) {
              if (k !== "default") named.set(k, v);
            }
            break;
          }
          case "ExportDefaultDeclaration": {
            const decl = stmt.declaration;
            hasDefault = true;
            if (decl.type === "FunctionDeclaration") {
              const name = decl.id?.name || "DefaultScreen";
              if (decl.id?.name && env.has(decl.id.name)) {
                defaultExport = env.get(decl.id.name);
              } else {
                const meta = compMetaByName.get(name);
                defaultExport = {
                  [PURE_FN]: true,
                  name,
                  node: decl,
                  env,
                  callbackProps: meta?.callbackProps ?? [],
                  isComponent: true,
                  sourceFile: filePath,
                } satisfies PureFn;
              }
            } else if (decl.type === "ArrowFunctionExpression") {
              const meta = compMetaByName.get("DefaultScreen");
              defaultExport = {
                [PURE_FN]: true,
                name: "DefaultScreen",
                node: decl,
                env,
                callbackProps: meta?.callbackProps ?? [],
                isComponent: true,
                sourceFile: filePath,
              } satisfies PureFn;
            } else {
              renderDefault = () => this.evalExpr(decl, env, filePath);
              defaultExport = renderDefault();
            }
            break;
          }
        }
      }

      // Pass 3: resolve deferred local export specifiers once all bindings exist.
      for (const exp of pendingLocalExports) {
        if (!env.has(exp.local)) {
          throw new Error(`${filePath}:${exp.line}: cannot export undeclared binding "${exp.local}"`);
        }
        const val = env.get(exp.local);
        if (exp.exported === "default") {
          defaultExport = val;
          hasDefault = true;
        } else {
          named.set(exp.exported, val);
        }
      }

      const result: ModuleExports = { validated, named, defaultExport, renderDefault, hasDefault };
      this.loaded.set(filePath, result);
      return result;
    } finally {
      this.loading.delete(filePath);
    }
  }

  private evalVarDecl(
    stmt: any,
    env: Scope,
    file: string,
    compMetaByName?: Map<string, ComponentDeclInfo>,
  ): string[] {
    const names: string[] = [];
    for (const d of stmt.declarations ?? []) {
      if (this.isStateDecl(d, env)) {
        this.declareState(d, env, file);
        continue;
      }
      // A guard can read a local declared outside the handler, including an
      // expression whose operations would otherwise hide a missing input.
      const reads = this.runtimeReads;
      let val = this.evalExpr(d.init, env, file);
      if (d.id?.type === "Identifier" && isPureFn(val) && !val.name) {
        const meta = compMetaByName?.get(d.id.name);
        val = {
          ...val,
          name: d.id.name,
          callbackProps: meta?.callbackProps ?? val.callbackProps,
          isComponent: /^[A-Z]/.test(d.id.name),
        };
      }
      const start = names.length;
      this.bindPattern(d.id, val, env, file, names, this.propPath(d.init, env));
      if (reads !== this.runtimeReads) {
        for (let i = start; i < names.length; i++) env.runtimeBindings.add(names[i]!);
      }
    }
    return names;
  }

  private propPath(raw: any, env: Scope, depth = 0): string | undefined {
    if (!env.owner || depth > 8 || !raw) return;
    const expr = this.unwrapTsExpr(raw);
    if (expr.type === "Identifier") return env.path(expr.name);
    if (expr.type === "MemberExpression" || expr.type === "OptionalMemberExpression") {
      const key = expr.computed ? expr.property.value : expr.property.name;
      const parent = this.propPath(expr.object, env, depth + 1);
      if (parent !== undefined && typeof key === "string" && /^[a-zA-Z_$][\w$]*$/.test(key)) {
        return parent ? parent + "." + key : key;
      }
    }
    if (expr.type === "LogicalExpression" && expr.operator === "??") return this.propPath(expr.left, env, depth + 1);
    if (expr.type === "CallExpression" && expr.callee.name === "Boolean" && expr.arguments.length === 1) {
      return this.propPath(expr.arguments[0], env, depth + 1);
    }
    return;
  }

  private bindPattern(pat: any, val: unknown, env: Scope, file: string, boundOut?: string[], path?: string): void {
    if (!pat) return;
    switch (pat.type) {
      case "Identifier":
        env.set(pat.name, val);
        if (path !== undefined) env.propPaths.set(pat.name, path);
        boundOut?.push(pat.name);
        return;
      case "AssignmentPattern": {
        const resolved = val === undefined ? this.evalExpr(pat.right, env, file) : val;
        this.bindPattern(pat.left, resolved, env, file, boundOut, path);
        return;
      }
      case "ObjectPattern": {
        const obj = (val && typeof val === "object" ? val : {}) as Record<string, unknown>;
        const used = new Set<string>();
        for (const prop of pat.properties ?? []) {
          if (prop.type === "RestElement") {
            const rest: Record<string, unknown> = Object.create(null);
            this.copyOwnEntriesBounded(obj, rest, file, used);
            if (isComponentProps(obj)) (rest as any)[COMPONENT_PROPS] = true;
            this.bindPattern(prop.argument, rest, env, file, boundOut, path);
          } else if (prop.type === "ObjectProperty") {
            const key = prop.computed
              ? this.toBoundedString(this.evalExpr(prop.key, env, file), file)
              : prop.key.type === "Identifier"
                ? prop.key.name
                : String(prop.key.value);
            if (FORBIDDEN_KEYS.has(key)) continue;
            used.add(key);
            const propVal = obj === EVENT_OBJECT ? EVENT_OBJECT : Object.prototype.hasOwnProperty.call(obj, key) ? obj[key] : undefined;
            const childPath = path === undefined ? undefined : path ? path + "." + key : key;
            this.bindPattern(prop.value, propVal, env, file, boundOut, childPath);
          }
        }
        return;
      }
      case "ArrayPattern": {
        const arr = Array.isArray(val) ? val : [];
        for (let i = 0; i < (pat.elements ?? []).length; i++) {
          const elem = pat.elements[i];
          if (!elem) continue;
          if (elem.type === "RestElement") {
            const sliced = arr.slice(i);
            this.budget.chargeArray(sliced.length, file);
            this.bindPattern(elem.argument, sliced, env, file, boundOut);
          } else {
            this.bindPattern(elem, arr[i], env, file, boundOut);
          }
        }
        return;
      }
    }
  }

  private evalBlock(stmts: any[], env: Scope, file: string, handler?: HandlerEvaluation): unknown {
    const test = (expr: any) => handler ? handler.guard(expr, env) : this.evalExpr(expr, env, file);
    for (const stmt of stmts) {
      this.budget.step(file, stmt);
      switch (stmt.type) {
        case "EmptyStatement":
          continue;
        case "BlockStatement": {
          const res = this.evalBlock(stmt.body ?? [], new Scope(env), file, handler);
          if (isReturnSignal(res) || isBreakSignal(res)) return res;
          break;
        }
        case "VariableDeclaration":
          this.evalVarDecl(stmt, env, file);
          break;
        case "ExpressionStatement":
          handler?.visit(stmt.expression, env);
          break;
        case "ReturnStatement":
          return {
            [RETURN_SIGNAL]: true,
            value: !stmt.argument ? undefined : handler ? handler.visit(stmt.argument, env) : this.evalExpr(stmt.argument, env, file),
          } satisfies ReturnSignal;
        case "BreakStatement":
          return { [BREAK_SIGNAL]: true } satisfies BreakSignal;
        case "IfStatement": {
          const cond = test(stmt.test);
          const branch = cond ? stmt.consequent : stmt.alternate;
          if (!branch) break;
          const res =
            branch.type === "BlockStatement"
              ? this.evalBlock(branch.body, new Scope(env), file, handler)
              : this.evalBlock([branch], new Scope(env), file, handler);
          if (isReturnSignal(res) || isBreakSignal(res)) return res;
          break;
        }
        case "SwitchStatement": {
          const disc = test(stmt.discriminant);
          const cases: any[] = stmt.cases ?? [];
          let startIdx = -1;
          let defaultIdx = -1;
          for (let i = 0; i < cases.length; i++) {
            this.budget.step(file, cases[i]);
            if (cases[i].test === null || cases[i].test === undefined) {
              if (defaultIdx < 0) defaultIdx = i;
            } else {
              const testVal = test(cases[i].test);
              if (testVal === disc) {
                startIdx = i;
                break;
              }
            }
          }
          if (startIdx < 0) startIdx = defaultIdx;
          if (startIdx >= 0) {
            const switchEnv = new Scope(env);
            for (let i = startIdx; i < cases.length; i++) {
              const res = this.evalBlock(cases[i].consequent ?? [], switchEnv, file, handler);
              if (isReturnSignal(res)) return res;
              if (isBreakSignal(res)) break;
            }
          }
          break;
        }
      }
    }
    return undefined;
  }

  /** Converts any evaluator value to string while strictly metering array
   *  flattening and total allocated characters BEFORE allocation, so nested
   *  array-reference DAGs (`a8 + a8`, `String(a8)`, `` `${a8}` ``) can never
   *  bypass string/step budgets via native `Array.prototype.toString()`. */
  private toBoundedString(val: unknown, file: string, emptyNullish = false): string {
    if (val === null) return emptyNullish ? "" : "null";
    if (val === undefined) return emptyNullish ? "" : "undefined";
    if (typeof val === "string") return val;
    if (typeof val === "number" || typeof val === "boolean") return String(val);
    if (!Array.isArray(val)) return "[object Object]";
    const parts: string[] = [];
    const work: ({ kind: "val"; v: unknown } | { kind: "sep" })[] = [];
    for (let i = val.length - 1; i >= 0; i--) {
      work.push({ kind: "val", v: val[i] });
      if (i > 0) work.push({ kind: "sep" });
    }
    while (work.length > 0) {
      this.budget.step(file);
      const item = work.pop()!;
      if (item.kind === "sep") {
        this.budget.chargeString(1, file);
        parts.push(",");
        continue;
      }
      const v = item.v;
      if (v === null || v === undefined) continue;
      if (Array.isArray(v)) {
        for (let i = v.length - 1; i >= 0; i--) {
          work.push({ kind: "val", v: v[i] });
          if (i > 0) work.push({ kind: "sep" });
        }
        continue;
      }
      const piece = typeof v === "string" ? v : typeof v === "number" || typeof v === "boolean" ? String(v) : "[object Object]";
      this.budget.chargeString(piece.length, file);
      parts.push(piece);
    }
    return parts.join("");
  }

  /** Copies own enumerable properties without allocating an unmetered
   *  `Object.entries()` array, charging both step and item budgets per property. */
  private copyOwnEntriesBounded(
    src: Record<string, unknown>,
    dst: Record<string, unknown>,
    file: string,
    skip?: Set<string>,
  ): void {
    for (const k in src) {
      if (!Object.prototype.hasOwnProperty.call(src, k)) continue;
      if (FORBIDDEN_KEYS.has(k) || skip?.has(k)) continue;
      this.budget.step(file);
      this.budget.chargeArray(1, file);
      dst[k] = src[k];
    }
  }

  private toBoundedPrimitive(val: unknown, file: string): string | number | boolean | null | undefined {
    if (val === null || val === undefined || typeof val !== "object") {
      return val as string | number | boolean | null | undefined;
    }
    return this.toBoundedString(val, file);
  }

  private toBoundedNumber(val: unknown, file: string): number {
    if (typeof val === "number") return val;
    if (val === null || val === false) return 0;
    if (val === true) return 1;
    if (val === undefined) return NaN;
    if (typeof val === "string") return Number(val);
    if (Array.isArray(val)) return Number(this.toBoundedString(val, file));
    return NaN;
  }

  /** Standard ECMAScript GetSubstitution (`$$`, `$&`, `` $` ``, `$'`) with
   *  strict per-token step metering (even for empty expansions) and per-chunk
   *  string metering BEFORE allocation. */
  private expandSubstitution(repl: string, target: string, match: string, matchIdx: number, file: string): string {
    if (!repl.includes("$")) {
      this.budget.chargeString(repl.length, file);
      return repl;
    }
    let out = "";
    for (let i = 0; i < repl.length; i++) {
      this.budget.step(file);
      const ch = repl[i]!;
      if (ch === "$" && i + 1 < repl.length) {
        const next = repl[i + 1]!;
        if (next === "$") {
          this.budget.chargeString(1, file);
          out += "$";
          i++;
          continue;
        }
        if (next === "&") {
          this.budget.chargeString(match.length, file);
          out += match;
          i++;
          continue;
        }
        if (next === "`") {
          this.budget.chargeString(matchIdx, file);
          out += target.slice(0, matchIdx);
          i++;
          continue;
        }
        if (next === "'") {
          const tailStart = matchIdx + match.length;
          const tailLen = target.length - tailStart;
          this.budget.chargeString(tailLen, file);
          out += target.slice(tailStart);
          i++;
          continue;
        }
      }
      this.budget.chargeString(1, file);
      out += ch;
    }
    return out;
  }

  private applyStringReplacement(
    target: string,
    search: string,
    replArg: unknown,
    all: boolean,
    file: string,
    exprNode: any,
  ): string {
    const isCallableRepl = isPureFn(replArg) || isBuiltinFn(replArg);
    const literalRepl = isCallableRepl ? "" : this.toBoundedString(replArg ?? "", file);
    const computePiece = (idx: number): string => {
      if (isCallableRepl) {
        const raw = this.invokeCallable(replArg, [search, idx, target], file, all ? "replaceAll" : "replace");
        const s = raw === null || raw === undefined ? "" : this.toBoundedString(raw, file);
        this.budget.chargeString(s.length, file);
        return s;
      }
      return this.expandSubstitution(literalRepl, target, search, idx, file);
    };

    if (!all) {
      const idx = target.indexOf(search);
      if (idx < 0) return target;
      const prefix = target.slice(0, idx);
      const rep = computePiece(idx);
      const suffix = target.slice(idx + search.length);
      this.budget.chargeString(prefix.length + suffix.length, file);
      return prefix + rep + suffix;
    }

    if (search === "") {
      let out = "";
      for (let i = 0; i <= target.length; i++) {
        this.budget.step(file, exprNode);
        out += computePiece(i);
        if (i < target.length) {
          this.budget.chargeString(1, file);
          out += target[i]!;
        }
      }
      return out;
    }

    let out = "";
    let pos = 0;
    while (true) {
      const found = target.indexOf(search, pos);
      if (found < 0) {
        const tailLen = target.length - pos;
        this.budget.chargeString(tailLen, file);
        out += target.slice(pos);
        break;
      }
      this.budget.step(file, exprNode);
      const prefixLen = found - pos;
      this.budget.chargeString(prefixLen, file);
      out += target.slice(pos, found);
      out += computePiece(found);
      pos = found + search.length;
    }
    return out;
  }

  private invokeBuiltin(name: string, args: unknown[], file: string): unknown {
    switch (name) {
      case "Boolean":
        return Boolean(args[0]);
      case "String": {
        const s = args[0] === undefined ? "" : this.toBoundedString(args[0], file);
        this.budget.chargeString(s.length, file);
        return s;
      }
      case "Number":
        return this.toBoundedNumber(args[0], file);
      case "Array": {
        if (args.length === 1 && typeof args[0] === "number") {
          const len = args[0];
          if (!Number.isInteger(len) || len < 0) {
            throw new JsxValidationError("FORBIDDEN_EXPRESSION", `invalid Array(${len}) length in Pure UI-JSX`, file);
          }
          this.budget.chargeArray(len, file);
          return Array.from({ length: len }, () => undefined);
        }
        this.budget.chargeArray(args.length, file);
        return [...args];
      }
      case "parseInt":
        return parseInt(this.toBoundedString(args[0] ?? "", file), args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file));
      case "parseFloat":
        return parseFloat(this.toBoundedString(args[0] ?? "", file));
      case "isNaN":
        return Number.isNaN(this.toBoundedNumber(args[0], file));
      case "isFinite":
        return Number.isFinite(this.toBoundedNumber(args[0], file));
      default:
        throw new JsxValidationError("FORBIDDEN_CALL", `unsupported builtin function "${name}()" in Pure UI-JSX`, file);
    }
  }

  private invokeCallable(fn: unknown, args: unknown[], file: string, methodHint?: string): unknown {
    if (isPureFn(fn)) return this.callPureFn(fn, args, file);
    if (isBuiltinFn(fn)) return this.invokeBuiltin(fn[BUILTIN_FN], args, file);
    throw new Error(`${file}: ${methodHint ? `.${methodHint}() ` : ""}callback must be a pure function or allowed builtin`);
  }

  callPureFn(fn: PureFn, args: unknown[], file: string, activeCallbacks?: Set<string>, owner?: string): unknown {
    if (!fn.node) {
      // Built-in Fragment
      const props = (args[0] ?? {}) as Record<string, unknown>;
      const children = this.normalizeChildren(props.children, file);
      this.budget.chargeNodes(1, file);
      return { [VNODE]: "fragment", children } satisfies VFragment;
    }
    if (++this.depth > this.budget.maxDepth) {
      throw new Error(`${file}: component recursion depth exceeded (${this.budget.maxDepth}) in "${fn.name || "anonymous"}"`);
    }
    try {
      const localEnv = new Scope(fn.env, owner);
      const params: any[] = fn.node.params ?? [];
      const effectiveArgs = [...args];

      // Seed declared callback props onto the component props object BEFORE
      // parameter destructuring so destructuring aliases (`{ onSelect: choose }`),
      // default patterns, and `props.onSelect` all receive the CallbackSlot
      // uniformly while still respecting explicit `null` / `false` overrides.
      if (fn.isComponent) {
        const rawPropsArg = (args[0] && typeof args[0] === "object" ? args[0] : {}) as Record<string, unknown>;
        const seeded: Record<string, unknown> = Object.create(null);
        this.copyOwnEntriesBounded(rawPropsArg, seeded, file);
        (seeded as any)[COMPONENT_PROPS] = true;
        for (const cbName of fn.callbackProps) {
          this.budget.step(file);
          const hasProp = Object.prototype.hasOwnProperty.call(rawPropsArg, cbName);
          const rawPassed = hasProp ? rawPropsArg[cbName] : undefined;
          if (hasProp && (rawPassed === null || rawPassed === false)) continue;
          if (isCallbackSlot(seeded[cbName])) continue;
          if (seeded[cbName] === undefined) {
            this.budget.chargeArray(1, file);
            seeded[cbName] = { [CALLBACK_SLOT]: true, propName: cbName, owner } satisfies CallbackSlot;
          } else if (isPureFn(seeded[cbName]) || isStateSetter(seeded[cbName])) {
            this.budget.chargeArray(1, file);
            seeded[cbName] = { [CALLBACK_SLOT]: true, propName: cbName, owner, handler: seeded[cbName] } satisfies CallbackSlot;
          }
        }
        effectiveArgs[0] = seeded;
      }

      for (let i = 0; i < params.length; i++) {
        this.bindPattern(params[i], effectiveArgs[i], localEnv, file, undefined, fn.isComponent && i === 0 ? "" : undefined);
      }
      const prevCallbacks = this.currentComponentCallbacks;
      if (activeCallbacks) this.currentComponentCallbacks = activeCallbacks;
      try {
        const body = fn.node.body;
        if (body.type === "BlockStatement") {
          const res = this.evalBlock(body.body, localEnv, file);
          return isReturnSignal(res) ? res.value : undefined;
        }
        return this.evalExpr(body, localEnv, file);
      } finally {
        this.currentComponentCallbacks = prevCallbacks;
      }
    } finally {
      this.depth--;
    }
  }

  private currentComponentCallbacks: Set<string> | null = null;

  /** What firing [handler] with [args] comes to: the screen callbacks it calls
   *  and the state it sets. Only a prop left unhandled is itself a callback.
   *  A supplied handler can deliberately complete without calling anything. */
  private fire(handler: unknown, args: HandlerArg[], hops: CallbackHop[], out: Effects, file: string): void {
    this.budget.step(file);
    if (hops.length > this.budget.maxDepth) throw new Error(`${file}: event handler forwarding depth exceeded (${this.budget.maxDepth})`);
    if (isStateSetter(handler)) {
      out.sets.push(this.setState(handler.slot, args[0]?.raw, file));
      return;
    }
    if (isPureFn(handler)) {
      this.runHandler(handler, args, hops, out, file);
      return;
    }
    if (!isCallbackSlot(handler)) return;
    const next = handler.owner ? [...hops, { owner: handler.owner, prop: handler.propName, args: args.map((a) => a.arg) }] : hops;
    const forwarded = args.map(({ arg: { from: _, ...arg }, raw }, i) => ({ arg: { ...arg, from: i }, raw }));
    if (handler.handler !== undefined) this.fire(handler.handler, forwarded, next, out, file);
    else {
      out.calls.push({ name: handler.propName, args: (handler.owner ? forwarded : args).map((a) => a.arg), hops: next });
    }
  }

  private runHandler(fn: PureFn, args: HandlerArg[], hops: CallbackHop[], out: Effects, file: string): void {
    if (!fn.node) return;
    const scope = new Scope(fn.env);
    for (const [i, param] of (fn.node.params ?? []).entries()) {
      this.bindPattern(param, args[i]?.raw, scope, file);
      if (param.type === "Identifier") scope.handlerParams.set(param.name, i);
    }
    const attempt = <T>(read: () => T): T | undefined => {
      try {
        return read();
      } catch (err) {
        // A handler may name what only a running app has.
        const outOfBudget = err instanceof Error && / exceeded /.test(err.message);
        if (outOfBudget || (err instanceof JsxValidationError && err.code === "FORBIDDEN_HOOK")) throw err;
        return undefined;
      }
    };
    const guard = (expr: any, env: Scope): unknown => {
      // Do not use attempt here. An unknown guard must never select the
      // false branch of an if, or let execution pass a conditional return.
      // Check values as they are read so unreachable operands stay unevaluated.
      const previous = this.evaluatingGuard;
      this.evaluatingGuard = true;
      try {
        return this.evalExpr(expr, env, file);
      } finally {
        this.evaluatingGuard = previous;
      }
    };
    const visit = (raw: any, env: Scope): void => {
      const node = this.unwrapTsExpr(raw);
      if (!node) return;
      this.budget.step(file, node);
      switch (node.type) {
        case "ConditionalExpression": return visit(guard(node.test, env) ? node.consequent : node.alternate, env);
        case "LogicalExpression": {
          // A callback slot represents an optional host function. The
          // generated null-aware invocation implements `onSave && onSave(...)`.
          const right = this.unwrapTsExpr(node.right);
          const name = this.lexicalPath(node.left);
          if (node.operator === "&&" && name && right.type.endsWith("CallExpression") &&
              this.lexicalPath(right.callee) === name && isCallbackSlot(this.evalEventPropExpr(node.left, env, file))) {
            return visit(right, env);
          }
          const left = guard(node.left, env);
          const takeRight = node.operator === "&&" ? !!left : node.operator === "||" ? !left : left == null;
          if (takeRight) visit(node.right, env);
          return;
        }
        case "UnaryExpression": return visit(node.argument, env);
        case "CallExpression":
        case "OptionalCallExpression": {
          const callee = this.unwrapTsExpr(node.callee);
          const target = attempt(() => this.evalEventPropExpr(callee, env, file));
          const name: string | undefined = callee.type === "Identifier" ? callee.name : callee.computed ? undefined : callee.property?.name;
          if (isStateSetter(target)) {
            out.sets.push(this.stateUpdate(target.slot, node.arguments?.[0], env, file));
            return;
          }
          const passed = () => (node.arguments ?? []).map((a: any) => this.handlerArg(a, env, file, attempt));
          if (isHandler(target)) this.fire(target, passed(), hops, out, file);
          else if (name && EVENT_PROP_RX.test(name) && target !== null && target !== false) {
            out.calls.push({ name, args: passed().map((a: HandlerArg) => a.arg), hops });
          }
          return;
        }
        default:
          return;
      }
    };
    const body = fn.node.body;
    if (body.type === "BlockStatement") this.evalBlock(body.body, scope, file, { visit, guard });
    else visit(body, scope);
  }

  private handlerArg(raw: any, env: Scope, file: string, attempt: <T>(read: () => T) => T | undefined): HandlerArg {
    const expr = this.unwrapTsExpr(raw.type === "SpreadElement" ? raw.argument : raw);
    const event = this.eventPath(expr, env);
    if (event) {
      const from = expr.type === "Identifier" ? env.handlerParam(expr.name) : undefined;
      return { arg: { path: event, type: "event", ...(from !== undefined && { from }) }, raw: EVENT_OBJECT };
    }
    const nested = this.findEventPath(expr, env);
    if (nested) {
      this.warn(`passed "${nested}" of a JSX event handler on without the expression around it`);
      return { arg: { path: nested, type: "event" }, raw: EVENT_OBJECT };
    }
    const value = attempt(() => this.evalExpr(expr, env, file));
    const path = this.propPath(expr, env) || this.lexicalPath(expr);
    const from = expr.type === "Identifier" ? env.handlerParam(expr.name) : undefined;
    const arg: EventArg =
      value === null || value === undefined
        ? { type: "null", value: null }
        : typeof value === "string" || typeof value === "number" || typeof value === "boolean"
          ? { type: typeof value as "string" | "number" | "boolean", value }
          : { type: "object" };
    return { arg: { ...(path && { path }), ...arg, ...(from !== undefined && { from }) }, raw: value };
  }

  /** `event.target.value` for a member chain on a handler's event parameter. */
  private eventPath(expr: any, env: Scope): string | null {
    if (expr?.type === "Identifier") return env.get(expr.name) === EVENT_OBJECT ? "event" : null;
    if (expr?.type !== "MemberExpression" && expr?.type !== "OptionalMemberExpression") return null;
    const root = this.eventPath(this.unwrapTsExpr(expr.object), env);
    return root && !expr.computed ? `${root}.${expr.property.name === "currentTarget" ? "target" : expr.property.name}` : null;
  }

  private findEventPath(expr: any, env: Scope): string | null {
    if (!expr || typeof expr !== "object") return null;
    const own = this.eventPath(expr, env);
    if (own) return own;
    for (const key in expr) {
      if (key === "loc" || key === "property") continue;
      const child = expr[key];
      for (const node of Array.isArray(child) ? child : [child]) {
        const found = node && typeof node === "object" && typeof node.type === "string" ? this.findEventPath(node, env) : null;
        if (found) return found;
      }
    }
    return null;
  }

  private lexicalPath(raw: any): string | undefined {
    const expr = this.unwrapTsExpr(raw);
    if (expr?.type === "Identifier") return expr.name;
    if (expr?.type !== "MemberExpression" && expr?.type !== "OptionalMemberExpression") return undefined;
    const root = expr.computed ? undefined : this.lexicalPath(expr.object);
    return root && `${root}.${expr.property.name}`;
  }

  private isStateDecl(d: any, env: Scope): boolean {
    const callee = d.id?.type === "ArrayPattern" && d.init?.type === "CallExpression" ? d.init.callee : null;
    const fn =
      callee?.type === "Identifier"
        ? env.get(callee.name)
        : callee?.type === "MemberExpression" && !callee.computed && callee.object.type === "Identifier"
          ? (env.get(callee.object.name) as any)?.[callee.property.name]
          : null;
    return isBuiltinFn(fn) && fn[BUILTIN_FN] === "useState";
  }

  /** The state a `useState` declaration of the component being evaluated stands for. */
  private declareState(d: any, env: Scope, file: string): void {
    const [value, setter] = d.id.elements;
    const path = this.place.join("/");
    const id = `${path}#${value.name}`;
    let slot = this.slots.get(id);
    if (!slot) {
      const initial = stateLiteral(d.init.arguments[0])!.value;
      slot = { id, path, name: value.name, owner: env.owner ?? this.screenName, initial, values: [initial] };
      this.slots.set(id, slot);
    }
    this.rendered.push(slot);
    this.bindPattern(value, this.assignment.has(id) ? this.assignment.get(id) : slot.initial, env, file);
    env.states.set(value.name, slot);
    if (setter) this.bindPattern(setter, { [STATE_SETTER]: true, slot } satisfies StateSetter, env, file);
  }

  /** `setOpen(!open)` and `setOpen(v => !v)` toggle; any other argument is a value. */
  private stateUpdate(slot: StateSlot, raw: any, env: Scope, file: string): StateAction {
    const expr = this.unwrapTsExpr(raw);
    const negated = (e: any) => (e?.type === "UnaryExpression" && e.operator === "!" ? this.unwrapTsExpr(e.argument) : null);
    const isFn = expr?.type === "ArrowFunctionExpression";
    const subject = negated(isFn ? this.unwrapTsExpr(expr.body) : expr);
    const toggles =
      subject?.type === "Identifier" &&
      (isFn ? expr.params[0]?.type === "Identifier" && subject.name === expr.params[0].name : env.state(subject.name) === slot);
    if (toggles && typeof slot.initial === "boolean") {
      this.setState(slot, !slot.initial, file);
      return { slot: slot.id, op: "toggle", ...(!isFn && { snapshot: true as const }) };
    }
    if (isFn || !expr) {
      throw new JsxValidationError(
        "FORBIDDEN_HOOK",
        `state "${slot.name}" can only be set to a value or toggled with "v => !v" in Pure UI-JSX`,
        file,
        raw?.loc?.start?.line ?? 1,
        (raw?.loc?.start?.column ?? 0) + 1,
      );
    }
    return this.setState(slot, this.findEventPath(expr, env) ? EVENT_OBJECT : this.evalExpr(expr, env, file), file, raw);
  }

  private setState(slot: StateSlot, value: unknown, file: string, node?: any): StateAction {
    const fail = (message: string): never => {
      throw new JsxValidationError("FORBIDDEN_HOOK", message, file, node?.loc?.start?.line ?? 1, (node?.loc?.start?.column ?? 0) + 1);
    };
    const scalar = value === null || typeof value === "string" || typeof value === "boolean" || Number.isInteger(value);
    if (!scalar) {
      fail(`state "${slot.name}" can only be set to a boolean, integer, string or null known without running the app`);
    }
    addStateValue(slot, value as StateValue, fail);
    return { slot: slot.id, op: "set", value: value as StateValue };
  }

  /** The screen's nodes in one assignment of its states, and the states met. */
  renderState(assignment: StateAssignment, render: () => VNode[]): StateRender {
    const { steps, nodes, stringBytes, arrayItems } = this.budget;
    this.assignment = assignment;
    this.rendered = [];
    this.place = [""];
    const out = { nodes: render(), slots: this.rendered };
    // Every render is one evaluation of the same source: each has the whole budget.
    if (assignment.size) Object.assign(this.budget, { steps, nodes, stringBytes, arrayItems });
    return out;
  }

  private within<T>(step: string, body: () => T): T {
    this.place.push(step);
    try {
      return body();
    } finally {
      this.place.pop();
    }
  }

  private runtimeInput(file: string, expr: any): void {
    if (this.evaluatingGuard) evalFail(file, expr, "a JSX handler guard depends on a runtime value");
    this.runtimeReads++;
  }

  private evalExpr(expr: any, env: Scope, file: string): unknown {
    this.budget.step(file, expr);
    if (!expr) return undefined;
    switch (expr.type) {
      case "StringLiteral":
      case "NumericLiteral":
      case "BooleanLiteral":
        return expr.value;
      case "NullLiteral":
        return null;
      case "JSXEmptyExpression":
        return undefined;
      case "Identifier":
        if (expr.name === "undefined") return undefined;
        if (expr.name === "NaN") return NaN;
        if (expr.name === "Infinity") return Infinity;
        if (env.has(expr.name)) {
          const value = env.get(expr.name);
          if (value === EVENT_OBJECT || isCallbackSlot(value) || env.dependsOnRuntime(expr.name)) this.runtimeInput(file, expr);
          return value;
        }
        if (ALLOWED_GLOBAL_FUNCTIONS.has(expr.name)) {
          return { [BUILTIN_FN]: expr.name } satisfies BuiltinFn;
        }
        if (expr.name in ALLOWED_NAMESPACE_METHODS || expr.name in ALLOWED_NAMESPACE_CONSTANTS) {
          return { [BUILTIN_NS]: expr.name } satisfies BuiltinNs;
        }
        evalFail(file, expr, `identifier "${expr.name}" is not defined in Pure UI-JSX`);
      case "TemplateLiteral": {
        let out = "";
        const quasis: any[] = expr.quasis ?? [];
        const exprs: any[] = expr.expressions ?? [];
        for (let i = 0; i < quasis.length; i++) {
          const q = quasis[i].value?.cooked ?? quasis[i].value?.raw ?? "";
          this.budget.chargeString(q.length, file);
          out += q;
          if (i < exprs.length) {
            const v = this.evalExpr(exprs[i], env, file);
            const s = this.toBoundedString(v, file, /* emptyNullish */ true);
            this.budget.chargeString(s.length, file);
            out += s;
          }
        }
        return out;
      }
      case "ArrayExpression": {
        const out: unknown[] = [];
        for (const el of expr.elements ?? []) {
          if (!el) {
            this.budget.chargeArray(1, file);
            out.push(undefined);
          } else if (el.type === "SpreadElement") {
            const iter = this.evalExpr(el.argument, env, file);
            if (Array.isArray(iter)) {
              this.budget.chargeArray(iter.length, file);
              out.push(...iter);
            } else if (typeof iter === "string") {
              const chars = [...iter];
              this.budget.chargeArray(chars.length, file);
              this.budget.chargeString(iter.length, file);
              out.push(...chars);
            } else {
              evalFail(file, el, `cannot spread non-iterable value (${iter === null ? "null" : typeof iter}) into array in Pure UI-JSX`);
            }
          } else {
            this.budget.chargeArray(1, file);
            out.push(this.evalExpr(el, env, file));
          }
        }
        return out;
      }
      case "ObjectExpression": {
        const obj: Record<string, unknown> = Object.create(null);
        for (const prop of expr.properties ?? []) {
          if (prop.type === "SpreadElement") {
            const src = this.evalExpr(prop.argument, env, file);
            if (src && typeof src === "object" && !isVNode(src) && !isPureFn(src) && !isCallbackSlot(src) && !isBuiltinFn(src)) {
              this.copyOwnEntriesBounded(src as Record<string, unknown>, obj, file);
            }
          } else if (prop.type === "ObjectProperty") {
            this.budget.chargeArray(1, file);
            const key = prop.computed
              ? this.toBoundedString(this.evalExpr(prop.key, env, file), file)
              : prop.key.type === "Identifier"
                ? prop.key.name
                : String(prop.key.value);
            if (!FORBIDDEN_KEYS.has(key)) {
              obj[key] = !prop.computed && EVENT_PROP_RX.test(key)
                ? this.evalEventPropExpr(prop.value, env, file)
                : this.evalExpr(prop.value, env, file);
            }
          }
        }
        return obj;
      }
      case "MemberExpression":
      case "OptionalMemberExpression": {
        const obj = this.evalExpr(expr.object, env, file);
        if (obj === null || obj === undefined) return undefined;
        const key = expr.computed
          ? this.toBoundedString(this.evalExpr(expr.property, env, file), file)
          : expr.property.name;
        if (FORBIDDEN_KEYS.has(key)) return undefined;
        if (isBuiltinNs(obj) || isBuiltinFn(obj)) {
          const nsKey = isBuiltinNs(obj) ? obj[BUILTIN_NS] : obj[BUILTIN_FN];
          const constants = ALLOWED_NAMESPACE_CONSTANTS[nsKey];
          if (constants && Object.prototype.hasOwnProperty.call(constants, key)) {
            return constants[key];
          }
          return undefined;
        }
        if (Array.isArray(obj) || typeof obj === "string") {
          if (key === "length") return obj.length;
          const idx = Number(key);
          if (Number.isInteger(idx) && idx >= 0) return obj[idx];
          return undefined;
        }
        if (typeof obj === "object" && Object.prototype.hasOwnProperty.call(obj, key)) {
          const value = (obj as Record<string, unknown>)[key];
          if (isCallbackSlot(value) || value === EVENT_OBJECT) this.runtimeInput(file, expr);
          return value;
        }
        if (isComponentProps(obj)) this.runtimeInput(file, expr);
        return undefined;
      }
      case "UnaryExpression": {
        if (expr.operator === "typeof" && expr.argument?.type === "Identifier") {
          const nm: string = expr.argument.name;
          if (!env.has(nm) && nm !== "undefined" && nm !== "NaN" && nm !== "Infinity" && !ALLOWED_GLOBAL_FUNCTIONS.has(nm) && !(nm in ALLOWED_NAMESPACE_METHODS) && !(nm in ALLOWED_NAMESPACE_CONSTANTS)) {
            return "undefined";
          }
        }
        const v = this.evalExpr(expr.argument, env, file);
        switch (expr.operator) {
          case "!": return !v;
          case "+": return this.toBoundedNumber(v, file);
          case "-": return -this.toBoundedNumber(v, file);
          case "~": return ~this.toBoundedNumber(v, file);
          case "typeof": return isPureFn(v) || isBuiltinFn(v) ? "function" : typeof v;
          case "void": return undefined;
          default: evalFail(file, expr, `unsupported unary operator "${expr.operator}" in Pure UI-JSX`);
        }
      }
      case "BinaryExpression": {
        const l = this.evalExpr(expr.left, env, file) as any;
        const r = this.evalExpr(expr.right, env, file) as any;
        switch (expr.operator) {
          case "+": {
            const lObj = l !== null && typeof l === "object";
            const rObj = r !== null && typeof r === "object";
            if (typeof l === "string" || typeof r === "string" || lObj || rObj) {
              const ls = this.toBoundedString(l, file);
              const rs = this.toBoundedString(r, file);
              this.budget.chargeString(ls.length + rs.length, file);
              return ls + rs;
            }
            return l + r;
          }
          case "-": return this.toBoundedNumber(l, file) - this.toBoundedNumber(r, file);
          case "*": return this.toBoundedNumber(l, file) * this.toBoundedNumber(r, file);
          case "/": return this.toBoundedNumber(l, file) / this.toBoundedNumber(r, file);
          case "%": return this.toBoundedNumber(l, file) % this.toBoundedNumber(r, file);
          case "**": return this.toBoundedNumber(l, file) ** this.toBoundedNumber(r, file);
          case "===": return l === r;
          case "!==": return l !== r;
          case "==": {
            const lObj = l !== null && typeof l === "object";
            const rObj = r !== null && typeof r === "object";
            if (lObj && rObj) return l === r;
            return this.toBoundedPrimitive(l, file) == this.toBoundedPrimitive(r, file);
          }
          case "!=": {
            const lObj = l !== null && typeof l === "object";
            const rObj = r !== null && typeof r === "object";
            if (lObj && rObj) return l !== r;
            return this.toBoundedPrimitive(l, file) != this.toBoundedPrimitive(r, file);
          }
          case "<": {
            const lp = this.toBoundedPrimitive(l, file);
            const rp = this.toBoundedPrimitive(r, file);
            return typeof lp === "string" && typeof rp === "string"
              ? lp < rp
              : this.toBoundedNumber(lp, file) < this.toBoundedNumber(rp, file);
          }
          case "<=": {
            const lp = this.toBoundedPrimitive(l, file);
            const rp = this.toBoundedPrimitive(r, file);
            return typeof lp === "string" && typeof rp === "string"
              ? lp <= rp
              : this.toBoundedNumber(lp, file) <= this.toBoundedNumber(rp, file);
          }
          case ">": {
            const lp = this.toBoundedPrimitive(l, file);
            const rp = this.toBoundedPrimitive(r, file);
            return typeof lp === "string" && typeof rp === "string"
              ? lp > rp
              : this.toBoundedNumber(lp, file) > this.toBoundedNumber(rp, file);
          }
          case ">=": {
            const lp = this.toBoundedPrimitive(l, file);
            const rp = this.toBoundedPrimitive(r, file);
            return typeof lp === "string" && typeof rp === "string"
              ? lp >= rp
              : this.toBoundedNumber(lp, file) >= this.toBoundedNumber(rp, file);
          }
          case "|": return this.toBoundedNumber(l, file) | this.toBoundedNumber(r, file);
          case "&": return this.toBoundedNumber(l, file) & this.toBoundedNumber(r, file);
          case "^": return this.toBoundedNumber(l, file) ^ this.toBoundedNumber(r, file);
          case "<<": return this.toBoundedNumber(l, file) << this.toBoundedNumber(r, file);
          case ">>": return this.toBoundedNumber(l, file) >> this.toBoundedNumber(r, file);
          case ">>>": return this.toBoundedNumber(l, file) >>> this.toBoundedNumber(r, file);
          case "in": return l != null && r != null && typeof r === "object" && Object.prototype.hasOwnProperty.call(r, this.toBoundedString(l, file));
          default: evalFail(file, expr, `unsupported binary operator "${expr.operator}" in Pure UI-JSX`);
        }
      }
      case "LogicalExpression": {
        const l = this.evalExpr(expr.left, env, file);
        if (expr.operator === "&&") return l ? this.evalExpr(expr.right, env, file) : l;
        if (expr.operator === "||") return l ? l : this.evalExpr(expr.right, env, file);
        if (expr.operator === "??") return l !== null && l !== undefined ? l : this.evalExpr(expr.right, env, file);
        return undefined;
      }
      case "ConditionalExpression": {
        const cond = this.evalExpr(expr.test, env, file);
        return cond
          ? this.evalExpr(expr.consequent, env, file)
          : this.evalExpr(expr.alternate, env, file);
      }
      case "ArrowFunctionExpression":
        // Capture live lexical Scope reference so top-level declarations defined
        // later in the module remain visible when the component is invoked.
        return {
          [PURE_FN]: true,
          name: "",
          node: expr,
          env,
          callbackProps: [],
          isComponent: false,
          sourceFile: file,
        } satisfies PureFn;
      case "CallExpression":
      case "OptionalCallExpression":
        return this.evalCall(expr, env, file);
      case "JSXElement":
        return this.evalJsxElement(expr, env, file);
      case "JSXFragment": {
        const { nodes } = this.evalJsxChildren(expr.children ?? [], env, file);
        const normalized = this.normalizeChildren(nodes, file);
        this.budget.chargeNodes(1, file);
        return { [VNODE]: "fragment", children: normalized } satisfies VFragment;
      }
      case "NewExpression": {
        const callee = expr.callee;
        const evalNewArgs = () => {
          const out: unknown[] = [];
          for (const a of expr.arguments ?? []) {
            if (a.type === "SpreadElement") {
              const v = this.evalExpr(a.argument, env, file);
              if (Array.isArray(v)) { this.budget.chargeArray(v.length, file); out.push(...v); }
              else if (typeof v === "string") { const ch = [...v]; this.budget.chargeArray(ch.length, file); out.push(...ch); }
              else evalFail(file, a, `cannot spread non-iterable value in new expression`);
            } else {
              out.push(this.evalExpr(a, env, file));
            }
          }
          return out;
        };
        if (
          callee?.type === "MemberExpression" &&
          !callee.computed &&
          callee.object?.type === "Identifier" &&
          callee.object.name === "Intl" &&
          callee.property?.type === "Identifier" &&
          callee.property.name === "NumberFormat"
        ) {
          return makeNumberFormatter(evalNewArgs(), file, expr);
        }
        if (callee?.type === "Identifier" && callee.name === "Array") {
          return this.invokeBuiltin("Array", evalNewArgs(), file);
        }
        evalFail(file, expr, `unsupported "new" expression in Pure UI-JSX`);
      }
      case "TSAsExpression":
      case "TSSatisfiesExpression":
      case "TSNonNullExpression":
      case "TSTypeAssertion":
      case "ParenthesizedExpression":
        return this.evalExpr(expr.expression, env, file);
      default:
        evalFail(file, expr, `unsupported expression "${expr.type}" in Pure UI-JSX`);
    }
  }

  private evalCall(expr: any, env: Scope, file: string): unknown {
    const callee = expr.callee;
    const evalArgs = () => {
      const out: unknown[] = [];
      for (const a of expr.arguments ?? []) {
        if (a.type === "SpreadElement") {
          const v = this.evalExpr(a.argument, env, file);
          if (Array.isArray(v)) {
            this.budget.chargeArray(v.length, file);
            out.push(...v);
          } else if (typeof v === "string") {
            const chars = [...v];
            this.budget.chargeArray(chars.length, file);
            this.budget.chargeString(v.length, file);
            out.push(...chars);
          } else {
            evalFail(file, a, `cannot spread non-iterable value (${v === null ? "null" : typeof v}) into call arguments in Pure UI-JSX`);
          }
        } else {
          out.push(this.evalExpr(a, env, file));
        }
      }
      return out;
    };

    if (callee.type === "MemberExpression" || callee.type === "OptionalMemberExpression") {
      const method = callee.computed
        ? this.toBoundedString(this.evalExpr(callee.property, env, file), file)
        : callee.property?.type === "Identifier"
          ? callee.property.name
          : null;
      if (!method || FORBIDDEN_KEYS.has(method)) {
        evalFail(file, callee, `cannot call disallowed or invalid member "${method ?? ""}" in Pure UI-JSX`);
      }
      // Built-in namespace calls: Math.*, Object.*, Array.*, Number.*, Intl.NumberFormat
      if (callee.object?.type === "Identifier" && callee.object.name in ALLOWED_NAMESPACE_METHODS && !env.has(callee.object.name)) {
        const nsName = callee.object.name;
        const allowed = ALLOWED_NAMESPACE_METHODS[nsName]!;
        if (!allowed.has(method)) {
          evalFail(file, callee, `method "${nsName}.${method}()" is not allowed in Pure UI-JSX`);
        }
        const args = evalArgs();
        if (nsName === "Math") return (Math as any)[method](...args.map((a) => this.toBoundedNumber(a, file)));
        if (nsName === "Number") {
          if (method === "isFinite") return Number.isFinite(args[0]);
          if (method === "isNaN") return Number.isNaN(args[0]);
          if (method === "isInteger") return Number.isInteger(args[0]);
          if (method === "parseInt") return Number.parseInt(this.toBoundedString(args[0] ?? "", file), args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file));
          if (method === "parseFloat") return Number.parseFloat(this.toBoundedString(args[0] ?? "", file));
        }
        if (nsName === "Intl" && method === "NumberFormat") {
          return makeNumberFormatter(args, file, expr);
        }
        if (nsName === "Object") {
          if (method === "fromEntries") {
            const src = args[0];
            if (!Array.isArray(src)) evalFail(file, expr, `Object.fromEntries() expects an array of [key, value] pairs`);
            const obj: Record<string, unknown> = Object.create(null);
            for (const pair of src) {
              this.budget.step(file, expr);
              if (!Array.isArray(pair) || pair.length < 2) continue;
              const k = this.toBoundedString(pair[0], file);
              if (!FORBIDDEN_KEYS.has(k)) {
                this.budget.chargeArray(1, file);
                obj[k] = pair[1];
              }
            }
            return obj;
          }
          const target = args[0];
          if (!target || typeof target !== "object" || isVNode(target) || isPureFn(target) || isCallbackSlot(target) || isBuiltinFn(target)) return [];
          const out: unknown[] = [];
          const rec = target as Record<string, unknown>;
          for (const k in rec) {
            if (!Object.prototype.hasOwnProperty.call(rec, k)) continue;
            this.budget.step(file);
            this.budget.chargeArray(1, file);
            if (method === "keys") out.push(k);
            else if (method === "values") out.push(rec[k]);
            else if (method === "entries") out.push([k, rec[k]]);
          }
          return out;
        }
        if (nsName === "Array") {
          if (method === "isArray") return Array.isArray(args[0]);
          if (method === "from") {
            const src = args[0];
            const mapFn = args[1];
            let items: unknown[];
            if (Array.isArray(src)) {
              this.budget.chargeArray(src.length, file);
              items = [...src];
            } else if (typeof src === "string") {
              items = [...src];
              this.budget.chargeArray(items.length, file);
              this.budget.chargeString(src.length, file);
            } else if (src && typeof src === "object" && Object.prototype.hasOwnProperty.call(src, "length")) {
              const rawLen = this.toBoundedNumber((src as Record<string, unknown>).length, file);
              const len = Number.isFinite(rawLen) && rawLen > 0 ? Math.floor(rawLen) : 0;
              this.budget.chargeArray(len, file);
              items = new Array<unknown>(len);
              for (let i = 0; i < len; i++) {
                this.budget.step(file, expr);
                items[i] = Object.prototype.hasOwnProperty.call(src, String(i)) ? (src as Record<string, unknown>)[String(i)] : undefined;
              }
            } else {
              evalFail(file, expr, `Array.from() expects an array, string, or { length } object`);
            }
            if (mapFn !== undefined) {
              return items.map((item, idx) => this.invokeCallable(mapFn, [item, idx], file, "Array.from"));
            }
            return items;
          }
        }
        evalFail(file, callee, `unsupported namespace call "${nsName}.${method}()" in Pure UI-JSX`);
      }

      const target = this.evalExpr(callee.object, env, file);
      if (target === null || target === undefined) {
        if (expr.optional || callee.optional) return undefined;
        evalFail(file, callee, `cannot call ".${method}()" on ${target}`);
      }
      if (isIntlFormatter(target)) {
        if (method === "format") {
          const args = evalArgs();
          const formatted = target[INTL_FORMATTER].format(this.toBoundedNumber(args[0], file));
          this.budget.chargeString(formatted.length, file);
          return formatted;
        }
        evalFail(file, callee, `unsupported method ".${method}()" on Intl.NumberFormat`);
      }
      // Calling a namespaced component function (e.g. Components.Card(props))
      if (typeof target === "object" && !Array.isArray(target) && Object.prototype.hasOwnProperty.call(target, method)) {
        const member = (target as Record<string, unknown>)[method];
        if (isPureFn(member)) return this.callPureFn(member, evalArgs(), file);
        if (isBuiltinFn(member)) return this.invokeBuiltin(member[BUILTIN_FN], evalArgs(), file);
        if ((member === null || member === undefined) && expr.optional) return undefined;
      }

      if (!ALLOWED_PURE_METHODS.has(method)) {
        evalFail(file, callee, `method ".${method}()" is not allowed in Pure UI-JSX`);
      }
      const args = evalArgs();

      if (Array.isArray(target)) {
        switch (method) {
          case "map": {
            this.budget.chargeArray(target.length, file);
            const listName = this.extractRepeatSourceName(callee.object);
            const items = target.map((item, idx) =>
              this.within(`#${idx}`, () => {
                const res = this.invokeCallable(args[0], [item, idx, target], file, "map");
                return listName ? this.stampItemProvenance(res, `${listName}:${idx}`, file) : res;
              }),
            );
            this.checkItemKeys(items, listName);
            return items;
          }
          case "filter": {
            const out: unknown[] = [];
            for (let idx = 0; idx < target.length; idx++) {
              if (Boolean(this.invokeCallable(args[0], [target[idx], idx, target], file, "filter"))) {
                this.budget.chargeArray(1, file);
                out.push(target[idx]);
              }
            }
            return out;
          }
          case "flatMap": {
            const out: unknown[] = [];
            for (let idx = 0; idx < target.length; idx++) {
              const r = this.invokeCallable(args[0], [target[idx], idx, target], file, "flatMap");
              if (Array.isArray(r)) {
                this.budget.chargeArray(r.length, file);
                out.push(...r);
              } else {
                this.budget.chargeArray(1, file);
                out.push(r);
              }
            }
            return out;
          }
          case "reduce":
          case "reduceRight": {
            const hasInit = args.length >= 2;
            if (!hasInit && target.length === 0) {
              evalFail(file, expr, `cannot call .${method}() on empty array without initial value`);
            }
            const right = method === "reduceRight";
            let acc = hasInit ? args[1] : (right ? target[target.length - 1] : target[0]);
            if (right) {
              for (let idx = hasInit ? target.length - 1 : target.length - 2; idx >= 0; idx--) {
                this.budget.step(file, expr);
                acc = this.invokeCallable(args[0], [acc, target[idx], idx, target], file, method);
              }
            } else {
              for (let idx = hasInit ? 0 : 1; idx < target.length; idx++) {
                this.budget.step(file, expr);
                acc = this.invokeCallable(args[0], [acc, target[idx], idx, target], file, method);
              }
            }
            return acc;
          }
          case "sort":
          case "toSorted": {
            this.budget.chargeArray(target.length, file);
            const copy = [...target];
            const cmp = args[0];
            if (cmp !== undefined) {
              copy.sort((a, b) => {
                this.budget.step(file, expr);
                return this.toBoundedNumber(this.invokeCallable(cmp, [a, b], file, method), file);
              });
            } else {
              copy.sort((a, b) => {
                this.budget.step(file, expr);
                const sa = this.toBoundedString(a, file);
                const sb = this.toBoundedString(b, file);
                return sa < sb ? -1 : sa > sb ? 1 : 0;
              });
            }
            return copy;
          }
          case "reverse":
          case "toReversed": {
            this.budget.chargeArray(target.length, file);
            return [...target].reverse();
          }
          case "fill": {
            this.budget.chargeArray(target.length, file);
            const start = args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file);
            const end = args[2] === undefined ? undefined : this.toBoundedNumber(args[2], file);
            return [...target].fill(args[0], start, end);
          }
          case "flat": {
            const rawDepth = args[0] === undefined ? 1 : this.toBoundedNumber(args[0], file);
            const depth = Number.isFinite(rawDepth) ? Math.min(16, Math.max(0, Math.floor(rawDepth))) : (rawDepth === Infinity ? 16 : 0);
            const out: unknown[] = [];
            const flatten = (arr: unknown[], d: number) => {
              for (const item of arr) {
                this.budget.step(file, expr);
                if (d > 0 && Array.isArray(item)) flatten(item, d - 1);
                else {
                  this.budget.chargeArray(1, file);
                  out.push(item);
                }
              }
            };
            flatten(target, depth);
            return out;
          }
          case "keys": {
            this.budget.chargeArray(target.length, file);
            return Array.from({ length: target.length }, (_, i) => i);
          }
          case "values": {
            this.budget.chargeArray(target.length, file);
            return [...target];
          }
          case "entries": {
            this.budget.chargeArray(target.length, file);
            return target.map((v, i) => [i, v]);
          }
          case "find":
            return target.find((item, idx) => Boolean(this.invokeCallable(args[0], [item, idx, target], file, "find")));
          case "findIndex":
            return target.findIndex((item, idx) => Boolean(this.invokeCallable(args[0], [item, idx, target], file, "findIndex")));
          case "findLast": {
            for (let idx = target.length - 1; idx >= 0; idx--) {
              if (Boolean(this.invokeCallable(args[0], [target[idx], idx, target], file, "findLast"))) return target[idx];
            }
            return undefined;
          }
          case "findLastIndex": {
            for (let idx = target.length - 1; idx >= 0; idx--) {
              if (Boolean(this.invokeCallable(args[0], [target[idx], idx, target], file, "findLastIndex"))) return idx;
            }
            return -1;
          }
          case "some":
            return target.some((item, idx) => Boolean(this.invokeCallable(args[0], [item, idx, target], file, "some")));
          case "every":
            return target.every((item, idx) => Boolean(this.invokeCallable(args[0], [item, idx, target], file, "every")));
          case "slice": {
            const start = args[0] === undefined ? undefined : this.toBoundedNumber(args[0], file);
            const end = args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file);
            const res = target.slice(start, end);
            this.budget.chargeArray(res.length, file);
            return res;
          }
          case "join": {
            const sepStr = args[0] === undefined ? "," : this.toBoundedString(args[0], file);
            if (target.length > 1 && sepStr.length > 0) {
              this.budget.chargeString((target.length - 1) * sepStr.length, file);
            }
            const parts: string[] = [];
            for (const item of target) {
              const s = this.toBoundedString(item, file, /* emptyNullish */ true);
              this.budget.chargeString(s.length, file);
              parts.push(s);
            }
            return parts.join(sepStr);
          }
          case "includes": return target.includes(args[0]);
          case "indexOf": return target.indexOf(args[0]);
          case "lastIndexOf": return target.lastIndexOf(args[0]);
          case "at": return target.at(args[0] === undefined ? 0 : this.toBoundedNumber(args[0], file));
          case "concat": {
            let addCount = target.length;
            for (const a of args) addCount += Array.isArray(a) ? a.length : 1;
            this.budget.chargeArray(addCount, file);
            return target.concat(...args);
          }
          case "toString": return this.toBoundedString(target, file);
          default:
            evalFail(file, callee, `method ".${method}()" is not supported on Array in Pure UI-JSX`);
        }
      }
      if (typeof target === "string") {
        switch (method) {
          case "trim": return target.trim();
          case "trimStart": return target.trimStart();
          case "trimEnd": return target.trimEnd();
          case "toUpperCase": {
            this.budget.chargeString(target.length, file);
            return target.toUpperCase();
          }
          case "toLowerCase": {
            this.budget.chargeString(target.length, file);
            return target.toLowerCase();
          }
          case "startsWith": return target.startsWith(this.toBoundedString(args[0] ?? "", file));
          case "endsWith": return target.endsWith(this.toBoundedString(args[0] ?? "", file));
          case "includes": return target.includes(this.toBoundedString(args[0] ?? "", file));
          case "indexOf": return target.indexOf(this.toBoundedString(args[0] ?? "", file));
          case "lastIndexOf": return target.lastIndexOf(this.toBoundedString(args[0] ?? "", file));
          case "at": return target.at(args[0] === undefined ? 0 : this.toBoundedNumber(args[0], file));
          case "charAt": return target.charAt(args[0] === undefined ? 0 : this.toBoundedNumber(args[0], file));
          case "charCodeAt": return target.charCodeAt(args[0] === undefined ? 0 : this.toBoundedNumber(args[0], file));
          case "substring": {
            const start = args[0] === undefined ? 0 : this.toBoundedNumber(args[0], file);
            const end = args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file);
            const res = target.substring(start, end);
            this.budget.chargeString(res.length, file);
            return res;
          }
          case "slice": {
            const start = args[0] === undefined ? undefined : this.toBoundedNumber(args[0], file);
            const end = args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file);
            const res = target.slice(start, end);
            this.budget.chargeString(res.length, file);
            return res;
          }
          case "split": {
            const sepStr = args[0] === undefined ? undefined : this.toBoundedString(args[0], file);
            const limit = args[1] === undefined ? undefined : this.toBoundedNumber(args[1], file);
            const res = sepStr === undefined ? [target] : target.split(sepStr, limit);
            this.budget.chargeArray(res.length, file);
            this.budget.chargeString(target.length, file);
            return res;
          }
          case "replace":
          case "replaceAll": {
            const search = this.toBoundedString(args[0] ?? "", file);
            return this.applyStringReplacement(target, search, args[1], method === "replaceAll", file, expr);
          }
          case "padStart":
          case "padEnd": {
            const rawLen = this.toBoundedNumber(args[0] ?? 0, file);
            const targetLen = Number.isFinite(rawLen) && rawLen > 0 ? Math.floor(rawLen) : 0;
            const finalLen = Math.max(target.length, targetLen);
            this.budget.chargeString(finalLen, file);
            const fill = args[1] === undefined ? undefined : this.toBoundedString(args[1], file);
            return method === "padStart" ? target.padStart(targetLen, fill) : target.padEnd(targetLen, fill);
          }
          case "repeat": {
            const rawCount = this.toBoundedNumber(args[0] ?? 0, file);
            const count = Number.isFinite(rawCount) && rawCount > 0 ? Math.floor(rawCount) : 0;
            this.budget.chargeString(target.length * count, file);
            return target.repeat(count);
          }
          case "toString": return target;
          default:
            evalFail(file, callee, `method ".${method}()" is not supported on string in Pure UI-JSX`);
        }
      }
      if (typeof target === "number") {
        if (method === "toFixed") return target.toFixed(args[0] === undefined ? undefined : this.toBoundedNumber(args[0], file));
        if (method === "toLocaleString") {
          const fmtObj = makeNumberFormatter(args, file, expr);
          const s = fmtObj[INTL_FORMATTER].format(target);
          this.budget.chargeString(s.length, file);
          return s;
        }
        if (method === "toString") return target.toString(args[0] === undefined ? undefined : this.toBoundedNumber(args[0], file));
        evalFail(file, callee, `method ".${method}()" is not supported on number in Pure UI-JSX`);
      }
      if (typeof target === "boolean" && method === "toString") return String(target);
      evalFail(file, callee, `method ".${method}()" is not supported on receiver of type "${typeof target}" in Pure UI-JSX`);
    }

    if (callee.type === "Identifier" && ALLOWED_GLOBAL_FUNCTIONS.has(callee.name) && !env.has(callee.name)) {
      return this.invokeBuiltin(callee.name, evalArgs(), file);
    }

    const fn = this.evalExpr(callee, env, file);
    if (isPureFn(fn) || isBuiltinFn(fn)) return this.invokeCallable(fn, evalArgs(), file);
    if ((fn === null || fn === undefined) && expr.optional) return undefined;
    evalFail(file, expr, `value is not callable in Pure UI-JSX`);
  }

  private resolveJsxTagName(nameNode: any, env: Scope): { kind: "intrinsic"; tag: string } | { kind: "component"; name: string; fn: PureFn } {
    if (nameNode.type === "JSXIdentifier") {
      const name: string = nameNode.name;
      if (/^[A-Z]/.test(name)) {
        const resolved = env.get(name);
        if (!isPureFn(resolved)) {
          throw new Error(`component <${name}> is not defined`);
        }
        return { kind: "component", name, fn: resolved };
      }
      return { kind: "intrinsic", tag: name };
    }
    if (nameNode.type === "JSXMemberExpression") {
      const parts: string[] = [];
      let cur = nameNode;
      while (cur.type === "JSXMemberExpression") {
        parts.unshift(cur.property.name);
        cur = cur.object;
      }
      parts.unshift(cur.name);
      let val: any = env.get(parts[0]!);
      for (let i = 1; i < parts.length; i++) {
        if (val && typeof val === "object" && !FORBIDDEN_KEYS.has(parts[i]!)) val = val[parts[i]!];
        else val = undefined;
      }
      if (!isPureFn(val)) {
        throw new Error(`component <${parts.join(".")}> is not defined`);
      }
      return { kind: "component", name: parts.at(-1)!, fn: val };
    }
    if (nameNode.type === "JSXNamespacedName") {
      return { kind: "intrinsic", tag: `${nameNode.namespace.name}:${nameNode.name.name}` };
    }
    throw new Error(`unsupported JSX tag node "${nameNode.type}"`);
  }

  /** Evaluates a JSX event prop expression while preserving explicit nulls,
   *  callback slots, pure arrow functions, untyped `props.onSelect` references,
   *  and bare undeclared `onX` identifiers (e.g. Paper snippets `<span onClick={onGo}>`). */
  private evalEventPropExpr(expr: any, env: Scope, file: string): unknown {
    if (!expr || expr.type === "JSXEmptyExpression") return undefined;
    // Unwrap TS casts/parens to inspect bare event identifiers or member slots.
    let inner = expr;
    while (
      inner &&
      (inner.type === "TSAsExpression" ||
        inner.type === "TSSatisfiesExpression" ||
        inner.type === "TSNonNullExpression" ||
        inner.type === "TSTypeAssertion" ||
        inner.type === "ParenthesizedExpression")
    ) {
      inner = inner.expression;
    }
    if (inner?.type === "Identifier" && inner.name !== "undefined" && !env.has(inner.name) && EVENT_PROP_RX.test(inner.name)) {
      return { [CALLBACK_SLOT]: true, propName: inner.name } satisfies CallbackSlot;
    }
    if (
      (inner?.type === "MemberExpression" || inner?.type === "OptionalMemberExpression") &&
      !inner.computed &&
      inner.property?.type === "Identifier" &&
      EVENT_PROP_RX.test(inner.property.name)
    ) {
      const propName: string = inner.property.name;
      const obj = this.evalExpr(inner.object, env, file);
      if (obj && typeof obj === "object") {
        if (Object.prototype.hasOwnProperty.call(obj, propName)) {
          return (obj as Record<string, unknown>)[propName];
        }
        // Only synthesize a missing `onX` callback slot on component props
        // objects (e.g. untyped `Screen(props)`), never on arbitrary data rows.
        if (isComponentProps(obj)) {
          return { [CALLBACK_SLOT]: true, propName } satisfies CallbackSlot;
        }
      }
      return undefined;
    }
    return this.evalExpr(expr, env, file);
  }

  /** What the control's [prop] does when it fires, or null for no handler at all. */
  private bindEvent(prop: string, event: EventTrigger, handler: unknown, file: string): { binding: EventBinding | null; sets: StateAction[] } | null {
    if (!isHandler(handler)) return null;
    const effects: Effects = { calls: [], sets: [] };
    this.fire(handler, [{ arg: { path: "event", type: "event" }, raw: EVENT_OBJECT }], [], effects, file);
    if (effects.calls.length > 1) {
      this.warn(`bound only "${effects.calls[0]!.name}" of the ${effects.calls.length} callbacks one "${prop}" handler calls`);
    }
    const call = effects.calls[0] ?? null;
    return {
      binding: call && dropEventArgs({ event, callback: call.name, args: call.args, hops: call.hops }),
      sets: effects.sets,
    };
  }

  /** The screen callback a component prop ends in, or null where it only sets state. */
  private callbackNameOf(handler: unknown, file: string): string | null {
    const effects: Effects = { calls: [], sets: [] };
    this.fire(handler, [], [], effects, file);
    return effects.calls[0]?.name ?? null;
  }

  private itemKey(el: any, value: unknown, env: Scope): ItemKey | undefined {
    if (typeof value !== "string" && typeof value !== "number") return undefined;
    const attr = el.openingElement.attributes.find((a: any) => a.type === "JSXAttribute" && a.name.name === "key");
    const expr = attr?.value?.type === "JSXExpressionContainer" ? attr.value.expression : null;
    const path = expr && (this.propPath(expr, env) || this.lexicalPath(expr));
    return { ...(path && { path }), value };
  }

  private checkItemKeys(items: unknown[], listName: string | null): void {
    const seen = new Set<unknown>();
    for (const item of items) {
      const key = isVElement(item) ? item.key?.value : undefined;
      if (key === undefined) continue;
      if (seen.has(key)) this.warn(`two items of the list "${listName ?? ""}" have the key "${key}"`);
      seen.add(key);
    }
  }

  // Object props can be deeply shared DAGs. Bound traversal as well as
  // output, skip executable/JSX values, and keep earlier fields on overflow.
  private scalarProps(props: Record<string, unknown>, file: string): ComponentFrame["props"] {
    const out: Record<string, string | number | boolean> = Object.create(null);
    let visits = 0, count = 0, chars = 2;
    const visit = (obj: Record<string, unknown>, prefix: string, depth: number) => {
      for (const key in obj) {
        if (++visits > 512 || count >= 128) return;
        this.budget.step(file);
        if (!Object.hasOwn(obj, key) || (!prefix && key === "children") || key.includes(".") ||
            FORBIDDEN_KEYS.has(key) || key.length > 128) continue;
        const path = prefix + key;
        const val = obj[key];
        if (typeof val === "string" || typeof val === "number" || typeof val === "boolean") {
          const size = path.length + String(val).length + 6;
          if (chars + size > 16384) continue;
          chars += size;
          count++;
          out[path] = val;
        } else if (depth < 5 && val && typeof val === "object" && !Array.isArray(val) &&
                   !isVNode(val) && !isPureFn(val) && !isCallbackSlot(val) && !isBuiltinFn(val) &&
                   !isIntlFormatter(val) && !isBuiltinNs(val)) {
          visit(val as Record<string, unknown>, path + ".", depth + 1);
        }
      }
    };
    visit(props, "", 0);
    this.budget.chargeString(chars, file);
    return out;
  }

  // Read paths from the lexical scope, without evaluating any expression a
  // second time. Keep branch sources even when the element was omitted.
  private propBindings(el: any, env: Scope, file: string): PropBindings {
    if (!env.owner) return {};
    const bind: Record<string, string> = Object.create(null);
    const cond = new Set<string>();
    let remaining = 128;
    const record = (key: string, raw: any) => {
      if (!raw || remaining <= 0 || key.length > 128) return;
      this.budget.step(file);
      const expr = this.unwrapTsExpr(raw);
      const path = this.propPath(expr, env);
      if (path && path !== "children" && path.length <= 512) {
        bind[key] = path;
        remaining--;
      }
      const test = expr.type === "ConditionalExpression" ? expr.test
        : expr.type === "LogicalExpression" && expr.operator !== "??" ? expr.left : null;
      if (test) {
        const flag = this.propPath(test.type === "UnaryExpression" && test.operator === "!" ? test.argument : test, env);
        if (flag && flag.length <= 512 && !cond.has(flag)) {
          cond.add(flag);
          remaining--;
        }
      }
    };
    for (const a of el.openingElement.attributes) {
      if (a.value?.type !== "JSXExpressionContainer" || a.name?.type !== "JSXIdentifier") continue;
      const expr = this.unwrapTsExpr(a.value.expression);
      record(a.name.name, expr);
      if (a.name.name === "style" && expr.type === "ObjectExpression") {
        for (const p of expr.properties) {
          if (p.type === "ObjectProperty" && !p.computed) record("style." + (p.key.name ?? p.key.value), p.value);
        }
      }
    }
    let i = 0;
    for (const child of el.children) {
      if (child.type === "JSXExpressionContainer") record(i++ ? "text:" + i : "text", child.expression);
    }
    if (!cond.size && !Object.keys(bind).length) return {};
    return {
      owner: env.owner,
      ...(Object.keys(bind).length && { bind }),
      ...(cond.size && { cond: [...cond] }),
    };
  }

  private evalJsxElement(el: any, env: Scope, file: string): VNode | null {
    const tag = this.resolveJsxTagName(el.openingElement.name, env);

    // Merge explicit and spread props in exact JSX source order.
    const rawProps: Record<string, unknown> = Object.create(null);

    for (const attr of el.openingElement.attributes ?? []) {
      if (attr.type === "JSXSpreadAttribute") {
        const spread = this.evalExpr(attr.argument, env, file);
        if (spread && typeof spread === "object" && !isVNode(spread) && !isPureFn(spread) && !isCallbackSlot(spread) && !isBuiltinFn(spread)) {
          this.copyOwnEntriesBounded(spread as Record<string, unknown>, rawProps, file);
        } else if (spread !== null && spread !== undefined && spread !== false) {
          this.warn(`ignored unsupported JSX spread attribute on <${tag.kind === "component" ? tag.name : tag.tag}>`);
        }
      } else if (attr.type === "JSXAttribute") {
        const name =
          attr.name.type === "JSXIdentifier"
            ? attr.name.name
            : `${attr.name.namespace.name}:${attr.name.name.name}`;
        if (EVENT_PROP_RX.test(name)) {
          if (attr.value?.type === "JSXExpressionContainer") {
            rawProps[name] = this.evalEventPropExpr(attr.value.expression, env, file);
          } else if (tag.kind === "component" && attr.value?.type === "StringLiteral") {
            rawProps[name] = attr.value.value;
          } else if (tag.kind === "component" && !attr.value) {
            rawProps[name] = true;
          } else {
            rawProps[name] = null;
          }
          continue;
        }
        if (!attr.value) {
          rawProps[name] = true;
        } else if (attr.value.type === "StringLiteral") {
          rawProps[name] = attr.value.value;
        } else if (attr.value.type === "JSXExpressionContainer") {
          rawProps[name] = this.evalExpr(attr.value.expression, env, file);
        } else if (attr.value.type === "JSXElement" || attr.value.type === "JSXFragment") {
          rawProps[name] = this.evalExpr(attr.value, env, file);
        }
      }
    }

    // Detect if this element directly contains a `.map(...)` repeat expression
    // (including pure array pipelines like `items.filter(...).slice(...).map(...)`).
    let repeatName: string | null = null;
    for (const child of el.children ?? []) {
      if (child.type === "JSXExpressionContainer") {
        const innerExpr = this.unwrapTsExpr(child.expression);
        if (
          innerExpr &&
          (innerExpr.type === "CallExpression" || innerExpr.type === "OptionalCallExpression") &&
          (innerExpr.callee.type === "MemberExpression" || innerExpr.callee.type === "OptionalMemberExpression") &&
          !innerExpr.callee.computed &&
          innerExpr.callee.property?.name === "map"
        ) {
          const srcName = this.extractRepeatSourceName(innerExpr.callee.object);
          if (srcName) repeatName = srcName;
        }
      }
    }

    const key = this.itemKey(el, rawProps.key, env);
    // A key tells an item apart whatever its index in this state of the screen.
    const loop = key && this.place.at(-1)!.startsWith("#") ? this.place.pop() : undefined;
    const name = tag.kind === "component" ? tag.name : tag.tag;
    try {
      return this.within(`${name}@${el.start}${key ? ":" + encodeURIComponent(key.value) : ""}`, () =>
        this.renderJsxElement(el, tag, rawProps, repeatName, key, env, file),
      );
    } finally {
      if (loop) this.place.push(loop);
    }
  }

  private renderJsxElement(
    el: any,
    tag: ReturnType<Evaluator["resolveJsxTagName"]>,
    rawProps: Record<string, unknown>,
    repeatName: string | null,
    key: ItemKey | undefined,
    env: Scope,
    file: string,
  ): VNode | null {
    const { nodes: bodyValues, hasBodyChildren } = this.evalJsxChildren(el.children ?? [], env, file);

    if (tag.kind === "component") {
      // Strip reserved React keys (`key`, `ref`) before binding component props.
      const componentProps: Record<string, unknown> = Object.create(null);
      const passedCallbackNames = new Set<string>();
      for (const k in rawProps) {
        if (!Object.prototype.hasOwnProperty.call(rawProps, k)) continue;
        if (k === "key") continue;
        if (k === "ref") {
          if (rawProps[k] !== null && rawProps[k] !== undefined) {
            this.warn(`ignored unsupported JSX prop "ref" on <${tag.name}>`);
          }
          continue;
        }
        this.budget.step(file);
        this.budget.chargeArray(1, file);
        const v = rawProps[k];
        if (EVENT_PROP_RX.test(k)) {
          if (isHandler(v)) {
            const slot = { [CALLBACK_SLOT]: true, propName: k, owner: tag.name, handler: v } satisfies CallbackSlot;
            const derived = this.callbackNameOf(slot, file);
            if (derived) passedCallbackNames.add(derived);
            componentProps[k] = tag.fn.isFragment ? v : slot;
          } else {
            componentProps[k] = v;
          }
          continue;
        }
        componentProps[k] = v;
      }
      // JSX body children always take precedence over an explicit `children` prop.
      if (hasBodyChildren) {
        componentProps.children = bodyValues.length === 1 ? bodyValues[0] : bodyValues;
      }

      // Stamp slot provenance (`data-h2f-slot="<propName>"`) on VNode-valued props
      // and `children` VNodes before invoking the pure JSX component function.
      if (!tag.fn.isFragment) {
        for (const k in componentProps) {
          if (!Object.prototype.hasOwnProperty.call(componentProps, k)) continue;
          const v = componentProps[k];
          if (isVNode(v) || Array.isArray(v)) {
            componentProps[k] = this.stampSlotProvenance(v, k, file, tag.name);
          }
        }
      }

      const wiredCallbacks = new Set<string>();
      const rendered = this.callPureFn(tag.fn, [componentProps], file, wiredCallbacks, tag.name);
      // Propagate caller-supplied wired callbacks upward so outer wrapper components
      // (e.g. `<PricingCard>` wrapping `<GlassCard onClick={onSelect}>`) keep their
      // wired callback provenance.
      if (this.currentComponentCallbacks && passedCallbackNames.size > 0) {
        for (const cb of wiredCallbacks) {
          if (passedCallbackNames.has(cb)) this.currentComponentCallbacks.add(cb);
        }
      }
      const nodes = this.normalizeChildren(rendered, file).map((n) => (key ? this.stampKey(n, key, file) : n));
      if (nodes.length === 0) return null;

      // Stamp explicit component provenance onto cloned root element(s) atomically,
      // metering callback-list and metadata-string construction before allocation.
      if (!tag.fn.isFragment) {
        const props = this.scalarProps(componentProps, file);
        const cbSet = new Set<string>();
        let cbChars = 0;
        for (const cb of wiredCallbacks) {
          this.budget.step(file);
          if (!cbSet.has(cb)) {
            this.budget.chargeArray(1, file);
            cbSet.add(cb);
            cbChars += cb.length + 1;
          }
        }
        for (const cb of tag.fn.callbackProps) {
          this.budget.step(file);
          if (!cbSet.has(cb)) {
            this.budget.chargeArray(1, file);
            cbSet.add(cb);
            cbChars += cb.length + 1;
          }
        }
        this.budget.chargeString(cbChars, file);
        const frame: ComponentFrame = {
          name: tag.name, props, callbacks: [...cbSet].sort(), ...this.propBindings(el, env, file),
        };
        if (tag.fn.sourceFile) {
          const rel = relative(this.rootReal, tag.fn.sourceFile).split(sep).join("/");
          if (rel && !rel.startsWith("..") && !rel.startsWith("/")) frame.source = rel;
        }
        const stamped = nodes.map((n) => this.stampComponentProvenance(n, frame, file));
        if (stamped.length === 1) return stamped[0]!;
        this.budget.chargeNodes(1, file);
        return { [VNODE]: "fragment", children: stamped };
      }

      if (nodes.length === 1) return nodes[0]!;
      this.budget.chargeNodes(1, file);
      return { [VNODE]: "fragment", children: nodes };
    }

    // Intrinsic HTML / SVG element.
    const tagLower = tag.tag.toLowerCase();
    if (!VALID_TAG_RX.test(tag.tag) || FORBIDDEN_INTRINSIC_TAGS.has(tagLower)) {
      throw new JsxValidationError("FORBIDDEN_EXPRESSION", `active or invalid HTML element <${tag.tag}> is not allowed in Pure UI-JSX`, file);
    }

    // Bind the events a static page can fire (never hover/focus/null/strings).
    const events = new Map<EventTrigger, EventBinding>();
    let sets: StateAction[] = [];
    const rawAttrs: [string, unknown][] = [];
    for (const k in rawProps) {
      if (!Object.prototype.hasOwnProperty.call(rawProps, k)) continue;
      if (k === "key" || k === "children" || k === "dangerouslySetInnerHTML") continue;
      if (k === "ref") {
        if (rawProps[k] !== null && rawProps[k] !== undefined) {
          this.warn(`ignored unsupported JSX prop "ref" on <${tag.tag}>`);
        }
        continue;
      }
      this.budget.step(file);
      const v = rawProps[k];
      if (EVENT_PROP_RX.test(k)) {
        const event = eventTrigger(tagLower, k);
        const absent = v === null || v === undefined || v === false;
        const bound = event && this.bindEvent(k, event, v, file);
        if (bound) {
          events.delete(event);
          if (bound.binding) {
            events.set(event, bound.binding);
            this.currentComponentCallbacks?.add(bound.binding.callback);
          }
          sets = bound.sets;
        } else if (event && absent) {
          events.delete(event);
          sets = [];
        } else if (!absent) {
          this.warn(`dropped ${event ? "non-callable" : "unsupported"} JSX event handler "${k}" on <${tag.tag}>`);
        }
        continue;
      }
      if (/^on[a-z]/i.test(k)) {
        if (v !== null && v !== undefined && v !== false) {
          this.warn(`dropped inline event attribute "${k}" on <${tag.tag}>`);
        }
        continue;
      }
      this.budget.chargeArray(1, file);
      rawAttrs.push([k, v]);
    }

    const metaAttrs: Record<string, string> = Object.create(null);
    const { owner, bind, cond } = this.propBindings(el, env, file);
    if (owner) metaAttrs["data-h2f-owner"] = owner;
    if (bind) metaAttrs["data-h2f-bind"] = JSON.stringify(bind);
    if (cond) metaAttrs["data-h2f-cond"] = JSON.stringify(cond);
    const click = events.get("click");
    if (click) metaAttrs["data-h2f-callback"] = click.callback;
    const bindings = [...events.values()];
    if (!bindings.every(isPlainClick)) metaAttrs["data-h2f-events"] = JSON.stringify(bindings);
    if (key) metaAttrs["data-h2f-key"] = JSON.stringify(key);
    if (repeatName) {
      metaAttrs["data-h2f-repeat"] = repeatName;
      metaAttrs["data-h2f-list"] = repeatName;
    }

    // JSX body children take precedence; otherwise honor forwarded `props.children`.
    const finalChildren = hasBodyChildren
      ? this.normalizeChildren(bodyValues, file)
      : rawProps.children !== undefined
        ? this.normalizeChildren(rawProps.children, file)
        : [];

    this.budget.chargeNodes(1, file);
    const node: VElement = { [VNODE]: "element", tag: tag.tag, rawAttrs, metaAttrs, children: finalChildren };
    if (key) node.key = key;
    if (bindings.length) node.events = bindings;
    if (sets.length) node.sets = sets;
    if (this.usesState) {
      node.origin = this.place.join("/");
      this.budget.chargeArray(1, file);
    }
    return node;
  }

  private unwrapTsExpr(expr: any): any {
    let cur = expr;
    while (
      cur &&
      (cur.type === "TSAsExpression" ||
        cur.type === "TSSatisfiesExpression" ||
        cur.type === "TSNonNullExpression" ||
        cur.type === "TSTypeAssertion" ||
        cur.type === "ParenthesizedExpression")
    ) {
      cur = cur.expression;
    }
    return cur;
  }

  /** Extracts the source collection identifier from a pure array pipeline such as
   *  `items`, `props.items`, `items.filter(...).slice(0, 4)`, `[...items].reverse()`,
   *  or `items.toSorted(...)`. */
  private extractRepeatSourceName(expr: any): string | null {
    let cur = this.unwrapTsExpr(expr);
    let hops = 0;
    while (cur && hops++ < 16) {
      cur = this.unwrapTsExpr(cur);
      if (!cur) return null;
      if (
        (cur.type === "CallExpression" || cur.type === "OptionalCallExpression") &&
        (cur.callee?.type === "MemberExpression" || cur.callee?.type === "OptionalMemberExpression") &&
        !cur.callee.computed &&
        cur.callee.property?.type === "Identifier" &&
        ARRAY_PIPELINE_METHODS.has(cur.callee.property.name)
      ) {
        cur = cur.callee.object;
        continue;
      }
      if (
        cur.type === "ArrayExpression" &&
        Array.isArray(cur.elements) &&
        cur.elements.length === 1 &&
        cur.elements[0]?.type === "SpreadElement"
      ) {
        cur = cur.elements[0].argument;
        continue;
      }
      break;
    }
    if (!cur) return null;
    if (cur.type === "Identifier") return cur.name;
    if (
      (cur.type === "MemberExpression" || cur.type === "OptionalMemberExpression") &&
      !cur.computed &&
      cur.property?.type === "Identifier"
    ) {
      return cur.property.name;
    }
    return null;
  }

  /** Clones top-level passed VNode(s) in a JSX slot prop or `children` and stamps
   *  `data-h2f-slot="<slotName>"` without overwriting an already-stamped inner slot
   *  or mutating shared VNodes / plain data arrays. */
  private stampSlotProvenance(val: unknown, slotName: string, file: string, owner: string): unknown {
    if (isVNode(val)) {
      if (val[VNODE] === "element") {
        if (val.tag.toLowerCase() === "html" || val.metaAttrs["data-h2f-slot"]) return val;
        this.budget.chargeNodes(1, file);
        const metaAttrs: Record<string, string> = Object.assign(Object.create(null), val.metaAttrs);
        metaAttrs["data-h2f-slot"] = slotName;
        metaAttrs["data-h2f-slot-owner"] = owner;
        return { ...val, metaAttrs };
      }
      if (val[VNODE] === "fragment") {
        this.budget.chargeNodes(1, file);
        let changed = false;
        const nextChildren = val.children.map((c) => {
          const nc = this.stampSlotProvenance(c, slotName, file, owner) as VNode;
          if (nc !== c) changed = true;
          return nc;
        });
        return changed ? { [VNODE]: "fragment", children: nextChildren } : val;
      }
      return val;
    }
    if (Array.isArray(val)) {
      let next: unknown[] | null = null;
      for (let i = 0; i < val.length; i++) {
        const item = val[i];
        if (isVNode(item) || Array.isArray(item)) {
          this.budget.step(file);
          const stamped = this.stampSlotProvenance(item, slotName, file, owner);
          if (stamped !== item) {
            if (!next) {
              this.budget.chargeArray(val.length, file);
              next = val.slice();
            }
            next[i] = stamped;
          }
        }
      }
      return next ?? val;
    }
    return val;
  }

  /** A component's `key` is its rendered root's, over any key the component gave it. */
  private stampKey(node: VNode, key: ItemKey, file: string): VNode {
    if (node[VNODE] === "text") return node;
    this.budget.chargeNodes(1, file);
    if (node[VNODE] === "fragment") return { ...node, children: node.children.map((c) => this.stampKey(c, key, file)) };
    const metaAttrs: Record<string, string> = Object.assign(Object.create(null), node.metaAttrs);
    metaAttrs["data-h2f-key"] = JSON.stringify(key);
    return { ...node, key, metaAttrs };
  }

  /** Clones root VNode(s) returned from an array `.map()` callback and stamps
   *  `data-h2f-item="<list>:<idx>"` without mutating shared VNodes. */
  private stampItemProvenance(val: unknown, itemTag: string, file: string): unknown {
    if (!isVNode(val)) return val;
    if (val[VNODE] === "element") {
      if (val.tag.toLowerCase() === "html" || val.metaAttrs["data-h2f-item"]) return val;
      this.budget.chargeNodes(1, file);
      const metaAttrs: Record<string, string> = Object.assign(Object.create(null), val.metaAttrs);
      metaAttrs["data-h2f-item"] = itemTag;
      return { ...val, metaAttrs };
    }
    if (val[VNODE] === "fragment") {
      this.budget.chargeNodes(1, file);
      let changed = false;
      const nextChildren = val.children.map((c) => {
        const nc = this.stampItemProvenance(c, itemTag, file) as VNode;
        if (nc !== c) changed = true;
        return nc;
      });
      return changed ? { [VNODE]: "fragment", children: nextChildren } : val;
    }
    return val;
  }

  /** Keep legacy outer attributes while stacking each wrapped root's
   *  independent metadata in render order. Never mutate shared VNodes. */
  private stampComponentProvenance(node: VNode, frame: ComponentFrame, file: string): VNode {
    this.budget.chargeNodes(1, file);
    if (node[VNODE] === "element" && node.tag.toLowerCase() !== "html") {
      this.budget.chargeArray(1 + (node.frames?.length ?? 0), file);
      return { ...node, frames: [frame, ...(node.frames ?? [])] };
    }
    if (node[VNODE] === "fragment") {
      return {
        [VNODE]: "fragment",
        children: node.children.map((c) => this.stampComponentProvenance(c, frame, file)),
      };
    }
    return node;
  }

  private evalJsxChildren(rawChildren: any[], env: Scope, file: string): { nodes: unknown[]; hasBodyChildren: boolean } {
    const out: unknown[] = [];
    let hasBodyChildren = false;
    for (const child of rawChildren) {
      if (child.type === "JSXText") {
        const cleaned = cleanJsxText(child.value);
        if (cleaned !== "") {
          hasBodyChildren = true;
          out.push(cleaned);
        }
      } else if (child.type === "JSXExpressionContainer") {
        if (child.expression.type === "JSXEmptyExpression") continue;
        hasBodyChildren = true;
        out.push(this.evalExpr(child.expression, env, file));
      } else if (child.type === "JSXSpreadChild") {
        hasBodyChildren = true;
        out.push(this.evalExpr(child.expression, env, file));
      } else if (child.type === "JSXElement" || child.type === "JSXFragment") {
        hasBodyChildren = true;
        out.push(this.evalExpr(child, env, file));
      }
    }
    return { nodes: out, hasBodyChildren };
  }

  normalizeChildren(val: unknown, file: string): VNode[] {
    const out: VNode[] = [];
    const stack: unknown[] = [val];
    while (stack.length > 0) {
      const cur = stack.pop();
      // Charge every visited edge/leaf BEFORE descent — including discarded
      // null/undefined/boolean leaves — so nested reference DAGs fail fast.
      this.budget.chargeNodes(1, file);
      if (cur === null || cur === undefined || typeof cur === "boolean") continue;
      if (typeof cur === "string" || typeof cur === "number") {
        const s = String(cur);
        this.budget.chargeString(s.length, file);
        out.push({ [VNODE]: "text", value: s });
        continue;
      }
      if (Array.isArray(cur)) {
        for (let i = cur.length - 1; i >= 0; i--) {
          stack.push(cur[i]);
        }
        continue;
      }
      if (isVNode(cur)) {
        out.push(cur);
      } else {
        this.warn("dropped unsupported non-renderable JSX child value");
      }
    }
    return out;
  }
}

function finalizeElementAttrs(
  node: VElement,
  inSvg: boolean,
  warn?: (msg: string) => void,
): [string, string | true][] {
  const selfInSvg = inSvg || node.tag.toLowerCase() === "svg";
  const resolved = new Map<string, string | true>();

  for (const [k, v] of node.rawAttrs) {
    if (v === null || v === undefined) continue;
    if (k === "style") {
      if (typeof v === "string") {
        const trimmed = v.trim();
        if (trimmed) resolved.set("style", trimmed);
      } else if (typeof v === "object" && !isVNode(v) && !isPureFn(v) && !isCallbackSlot(v) && !isBuiltinFn(v)) {
        const css = styleObjectToCss(v as Record<string, unknown>, (prop, reason) => {
          warn?.(`dropped inline style "${prop}" on <${node.tag}>: ${reason}`);
        });
        if (css) resolved.set("style", css);
      } else if (v !== false) {
        warn?.(`ignored unsupported inline style prop on <${node.tag}>`);
      }
      continue;
    }
    const htmlAttr = jsxAttrToHtml(k, selfInSvg);
    if (!htmlAttr || RESERVED_H2F_ATTRS.has(htmlAttr)) {
      if (k !== "key" && k !== "ref" && k !== "children" && k !== "dangerouslySetInnerHTML") {
        warn?.(`dropped unsupported or reserved JSX attribute "${k}" on <${node.tag}>`);
      }
      continue;
    }
    if (typeof v === "boolean") {
      if (!selfInSvg && HTML_BOOLEAN_ATTRS.has(htmlAttr)) {
        if (v) resolved.set(htmlAttr, true);
        else resolved.delete(htmlAttr);
      } else if (htmlAttr.startsWith("aria-") || htmlAttr.startsWith("data-") || ENUMERATED_BOOLEAN_ATTRS.has(htmlAttr)) {
        resolved.set(htmlAttr, v ? "true" : "false");
      } else if (v) {
        resolved.set(htmlAttr, true);
      } else {
        resolved.delete(htmlAttr);
      }
    } else if (typeof v === "string" || typeof v === "number") {
      resolved.set(htmlAttr, String(v));
    } else {
      warn?.(`dropped non-primitive JSX attribute "${k}" on <${node.tag}>`);
    }
  }

  const isInnerSvg = inSvg && node.tag.toLowerCase() !== "svg";
  // Serialize once, keeping the legacy outer attributes for old consumers.
  if (node.frames?.length) {
    const outer = node.frames[0]!;
    if (!resolved.has("layer-name")) resolved.set("layer-name", outer.name);
    if (!isInnerSvg) {
      resolved.set("data-h2f-component", node.frames.map((f) => f.name).join(">"));
      if (Object.keys(outer.props).length) resolved.set("data-h2f-props", JSON.stringify(outer.props));
      if (outer.callbacks.length) resolved.set("data-h2f-callbacks", outer.callbacks.join(","));
      if (outer.source) resolved.set("data-h2f-source", outer.source);
      if (node.frames.length > 1 || outer.owner) resolved.set("data-h2f-frames", JSON.stringify(node.frames));
    }
  }
  for (const [mk, mv] of Object.entries(node.metaAttrs)) {
    if (!VALID_HTML_ATTR_RX.test(mk)) continue;
    if (isInnerSvg && mk.startsWith("data-h2f-")) continue;
    if (!resolved.has(mk)) resolved.set(mk, mv);
  }

  return [...resolved.entries()];
}

function collectClasses(node: VNode, out: Set<string>, budget: Budget, file: string): void {
  budget.chargeNodes(1, file);
  if (node[VNODE] === "element") {
    let clsVal: unknown = undefined;
    for (const [k, v] of node.rawAttrs) {
      if (k === "className" || k === "class") clsVal = v;
    }
    if (typeof clsVal === "string") {
      for (const token of clsVal.split(/\s+/)) {
        if (token) out.add(token);
      }
    }
    for (const c of node.children) collectClasses(c, out, budget, file);
  } else if (node[VNODE] === "fragment") {
    for (const c of node.children) collectClasses(c, out, budget, file);
  }
}

function collectRawTextChildren(nodes: VNode[], budget: Budget, file: string): string {
  let out = "";
  for (const n of nodes) {
    budget.chargeNodes(1, file);
    if (n[VNODE] === "text") {
      budget.chargeString(n.value.length, file);
      out += n.value;
    } else if (n[VNODE] === "fragment") {
      out += collectRawTextChildren(n.children, budget, file);
    }
  }
  return out;
}

function extractControlValue(rawAttrs: [string, unknown][]): unknown {
  let hasValue = false;
  let valueVal: unknown = undefined;
  let hasDefault = false;
  let defaultVal: unknown = undefined;
  for (const [k, v] of rawAttrs) {
    if (k === "value" && v !== null && v !== undefined) {
      hasValue = true;
      valueVal = v;
    } else if (k === "defaultValue" && v !== null && v !== undefined) {
      hasDefault = true;
      defaultVal = v;
    }
  }
  return hasValue ? valueVal : hasDefault ? defaultVal : undefined;
}

function serializeVNode(
  node: VNode,
  inSvg: boolean,
  budget: Budget,
  file: string,
  selectedValues?: Set<string>,
  warn?: (msg: string) => void,
): string {
  const charge = !(isVElement(node) && node.isSynthetic);
  if (charge) budget.chargeNodes(1, file);
  if (node[VNODE] === "text") {
    const escaped = escapeHtmlText(node.value);
    budget.chargeString(escaped.length, file);
    return escaped;
  }
  if (node[VNODE] === "fragment") {
    let out = "";
    for (const c of node.children) out += serializeVNode(c, inSvg, budget, file, selectedValues, warn);
    return out;
  }
  const tagLower = node.tag.toLowerCase();
  if (!VALID_TAG_RX.test(node.tag) || FORBIDDEN_INTRINSIC_TAGS.has(tagLower)) {
    throw new JsxValidationError("FORBIDDEN_EXPRESSION", `active or invalid HTML element <${node.tag}> is not allowed in Pure UI-JSX`, file);
  }
  const selfInSvg = inSvg || tagLower === "svg";
  const childrenInSvg = tagLower === "foreignobject" ? false : selfInSvg;

  // React JSX form-control semantics:
  // - `<textarea value/defaultValue>` sets inner text content (never a `value` HTML attribute).
  // - `<select value/defaultValue>` sets `selected` on matching descendant `<option>` elements
  //   (never a `value` HTML attribute on `<select>`).
  let textareaText: string | undefined = undefined;
  let childSelectedValues: Set<string> | undefined =
    !selfInSvg && (tagLower === "optgroup" || tagLower === "option") ? selectedValues : undefined;
  if (!selfInSvg && tagLower === "textarea") {
    const cv = extractControlValue(node.rawAttrs);
    if (typeof cv === "string" || typeof cv === "number") textareaText = String(cv);
  } else if (!selfInSvg && tagLower === "select") {
    const cv = extractControlValue(node.rawAttrs);
    if (typeof cv === "string" || typeof cv === "number") {
      childSelectedValues = new Set([String(cv)]);
    } else if (Array.isArray(cv)) {
      const set = new Set<string>();
      for (const item of cv) {
        budget.step(file);
        if (typeof item === "string" || typeof item === "number") set.add(String(item));
      }
      childSelectedValues = set;
    }
  }

  let attrs = finalizeElementAttrs(node, selfInSvg, warn);
  if (!selfInSvg && (tagLower === "textarea" || tagLower === "select")) {
    attrs = attrs.filter(([k]) => k !== "value");
  }
  if (!selfInSvg && tagLower === "option" && selectedValues !== undefined) {
    const explicitVal = attrs.find(([k]) => k === "value")?.[1];
    const optVal =
      typeof explicitVal === "string"
        ? explicitVal
        : collectRawTextChildren(node.children, budget, file).replace(/\s+/g, " ").trim();
    const isSelected = selectedValues.has(optVal);
    attrs = attrs.filter(([k]) => k !== "selected");
    if (isSelected) attrs.push(["selected", true]);
  }

  let out = `<${node.tag}`;
  for (const [k, v] of attrs) {
    if (!VALID_HTML_ATTR_RX.test(k)) continue;
    if (v === true) out += ` ${k}`;
    else out += ` ${k}="${escapeHtmlAttr(v)}"`;
  }
  if (!selfInSvg && VOID_HTML_TAGS.has(tagLower)) {
    const piece = `${out}>`;
    if (charge) budget.chargeString(piece.length, file);
    return piece;
  }
  if (selfInSvg && node.children.length === 0 && node.rawText === undefined) {
    const piece = `${out} />`;
    if (charge) budget.chargeString(piece.length, file);
    return piece;
  }
  out += ">";
  if (charge) budget.chargeString(out.length, file);

  // Raw CSS text for HTML `<style>` elements: preserve CSS combinators (`>`, `&`)
  // while neutralizing any case-insensitive `</style` HTML5 RAWTEXT terminator.
  if (!selfInSvg && tagLower === "style") {
    const rawCss = node.rawText !== undefined ? node.rawText : collectRawTextChildren(node.children, budget, file);
    const safeCss = serializeRawStyleText(rawCss);
    const tail = `${safeCss}</${node.tag}>`;
    if (charge) budget.chargeString(tail.length, file);
    return out + tail;
  }

  if (!selfInSvg && tagLower === "textarea" && node.children.length === 0 && textareaText !== undefined) {
    // HTML5 §13.2.6.4.7 strips a single leading newline immediately after `<textarea>`,
    // so duplicate an initial LF/CR so Chrome and parse5 preserve the exact leading newline.
    const rawTextarea = textareaText.startsWith("\n") || textareaText.startsWith("\r") ? `\n${textareaText}` : textareaText;
    const escaped = escapeHtmlText(rawTextarea);
    if (charge) budget.chargeString(escaped.length, file);
    out += escaped;
  } else {
    for (const c of node.children) {
      out += serializeVNode(c, childrenInSvg, budget, file, childSelectedValues, warn);
    }
  }
  const closeTag = `</${node.tag}>`;
  if (charge) budget.chargeString(closeTag.length, file);
  out += closeTag;
  return out;
}

function selectEntry(mod: ModuleExports, componentName?: string): unknown {
  if (componentName) {
    if (mod.named.has(componentName)) return mod.named.get(componentName);
    if (mod.hasDefault && isPureFn(mod.defaultExport) && mod.defaultExport.name === componentName) {
      return mod.defaultExport;
    }
    throw new Error(`${mod.validated.filePath}: component "${componentName}" not found`);
  }
  if (mod.hasDefault) return mod.defaultExport;

  // Prefer exported PascalCase / component functions from evaluated module exports
  // (covers inline `export const Card = ...`, `export { Card }`, and re-exports).
  let lastComp: unknown = undefined;
  let hasComp = false;
  for (const [exportName, val] of mod.named) {
    if (isPureFn(val) && (val.isComponent || /^[A-Z]/.test(exportName))) {
      lastComp = val;
      hasComp = true;
    }
  }
  if (hasComp) return lastComp;

  const exportedComps = mod.validated.components.filter((c) => c.exported);
  if (exportedComps.length > 0 && mod.named.has(exportedComps.at(-1)!.name)) {
    return mod.named.get(exportedComps.at(-1)!.name);
  }
  throw new Error(`${mod.validated.filePath}: no default export, exported component, or bare JSX root found`);
}

function renderEntryToVNodes(ev: Evaluator, mod: ModuleExports, opts: JsxLowerOpts): VNode[] {
  const file = mod.validated.filePath;
  const entry = selectEntry(mod, opts.componentName);
  if (isPureFn(entry)) {
    // Entry components define the screen itself (named from the file/page id),
    // so we intentionally leave the screen root unstamped rather than prefixing
    // nested component names with the screen name.
    ev.screenName = entry.name;
    const rendered = ev.callPureFn(entry, [Object.create(null)], file);
    return ev.normalizeChildren(rendered, file);
  }
  const again = ev.usesState && entry === mod.defaultExport ? mod.renderDefault?.() : undefined;
  return ev.normalizeChildren(again ?? entry, file);
}

function makeSyntheticEl(tag: string, rawAttrs: [string, unknown][], rawText?: string, children: VNode[] = []): VElement {
  return {
    [VNODE]: "element",
    tag,
    rawAttrs,
    metaAttrs: Object.create(null),
    rawText,
    isSynthetic: true,
    children,
  };
}

function buildHtmlDocument(
  nodes: VNode[],
  entryFilePath: string,
  siteRoot: string,
  rootReal: string,
  cssFiles: string[],
  tailwindCss: string,
  states: { css: string; controls: VElement[] },
  budget: Budget,
  warn?: (msg: string) => void,
): string {
  // Derive the entry URL directory using the exact same lexical site-relative
  // base that `Site.pageUrl` uses, so in-root file symlinks AND directory
  // symlinks (e.g. `alias -> real/sub` importing `../master.css`) resolve every
  // stylesheet against `Site`'s virtual origin identically.
  const rawSiteRoot = resolve(siteRoot);
  let entrySiteRel = relative(rawSiteRoot, entryFilePath);
  if (entrySiteRel.startsWith("..")) {
    entrySiteRel = relative(rootReal, entryFilePath);
  }
  const entryUrlDir = dirname(entrySiteRel);

  const headNodes: VElement[] = [makeSyntheticEl("meta", [["charset", "utf-8"]])];
  if (tailwindCss) {
    headNodes.push(makeSyntheticEl("style", [["data-h2f-tailwind", "1"]], `\n${tailwindCss}\n`));
  } else {
    headNodes.push(makeSyntheticEl("style", [["data-h2f-jsx-reset", "1"]], "html, body { margin: 0; padding: 0; }"));
  }
  for (const cssFile of cssFiles) {
    // URL-encode each path segment (handles `#`, `%`, spaces, etc. in filenames).
    const cssSiteRel = relative(rootReal, cssFile);
    const relHref = relative(entryUrlDir, cssSiteRel)
      .split(sep)
      .map((seg) => encodeURIComponent(seg))
      .join("/");
    headNodes.push(makeSyntheticEl("link", [["rel", "stylesheet"], ["href", relHref]]));
  }
  if (states.css) headNodes.push(makeSyntheticEl("style", [["data-h2f-states", "1"]], `\n${states.css}\n`));

  // If the JSX already rendered an <html> root, inject stylesheets structurally
  // into its direct <head> VElement (or prepend a new <head>), avoiding any regex
  // mismatch against `<header>` or text content.
  if (nodes.length === 1 && isVElement(nodes[0]) && nodes[0].tag.toLowerCase() === "html") {
    const htmlRoot = nodes[0];
    const headIdx = htmlRoot.children.findIndex((c) => isVElement(c) && c.tag.toLowerCase() === "head");
    let nextChildren: VNode[];
    if (headIdx >= 0) {
      const existingHead = htmlRoot.children[headIdx] as VElement;
      const updatedHead: VElement = { ...existingHead, children: [...headNodes, ...existingHead.children] };
      nextChildren = [...htmlRoot.children.slice(0, headIdx), updatedHead, ...htmlRoot.children.slice(headIdx + 1)];
    } else {
      const newHead = makeSyntheticEl("head", [], undefined, headNodes);
      nextChildren = [newHead, ...htmlRoot.children];
    }
    if (states.controls.length) {
      nextChildren = nextChildren.map((c) =>
        isVElement(c) && c.tag.toLowerCase() === "body" ? { ...c, children: [...c.children, ...states.controls] } : c,
      );
    }
    const updatedHtml: VElement = { ...htmlRoot, children: nextChildren };
    return `<!doctype html>\n${serializeVNode(updatedHtml, false, budget, entryFilePath, undefined, warn)}\n`;
  }

  const headHtml = [
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    ...headNodes.map((n) => serializeVNode(n, false, budget, entryFilePath, undefined, warn)),
  ].join("\n");
  const bodyHtml = [...nodes, ...states.controls].map((n) => serializeVNode(n, false, budget, entryFilePath, undefined, warn)).join("\n");
  return `<!doctype html>\n<html>\n<head>\n${headHtml}\n</head>\n<body>\n${bodyHtml}\n</body>\n</html>\n`;
}

function finalizeLowered(
  ev: Evaluator,
  mod: ModuleExports,
  entryPath: string,
  siteRoot: string,
  opts: JsxLowerOpts,
): JsxLowerResult {
  const render = () => renderEntryToVNodes(ev, mod, opts);
  const states = ev.usesState
    ? lowerStates({
        render: (assignment) => ev.renderState(assignment, render),
        utilityCss: (token, selector) => (opts.tailwind === false ? null : utilityRule(token, selector)),
        sortUtilities,
        fail: (message) => {
          throw new JsxValidationError("FORBIDDEN_HOOK", message, entryPath);
        },
      })
    : { nodes: render(), css: "", utilities: [], controls: [] };
  const nodes = states.nodes;
  const classes = new Set<string>(states.utilities);
  for (const n of nodes) collectClasses(n, classes, ev.budget, entryPath);
  const tailwindCss = opts.tailwind === false ? "" : compileTailwindClasses(classes);
  const html = buildHtmlDocument(nodes, entryPath, siteRoot, ev.rootReal, ev.cssFiles, tailwindCss, states, ev.budget, (m) => ev.warn(m));
  return {
    html,
    cssFiles: ev.cssFiles,
    tailwindUsed: tailwindCss.length > 0,
    components: ev.declarations(),
    warnings: ev.warnings,
  };
}

export function lowerJsxSource(source: string, filePath: string, opts: JsxLowerOpts = {}): JsxLowerResult {
  const abs = resolve(filePath);
  const siteRoot = opts.siteRoot ?? dirname(abs);
  const ev = new Evaluator(siteRoot, opts.limits);
  const mod = ev.loadSource(source, abs);
  return finalizeLowered(ev, mod, abs, siteRoot, opts);
}

export function lowerJsxFile(filePath: string, opts: JsxLowerOpts = {}): JsxLowerResult {
  const abs = resolve(filePath);
  const siteRoot = opts.siteRoot ?? dirname(abs);
  const ev = new Evaluator(siteRoot, opts.limits);
  const mod = ev.loadFile(abs);
  // Use the requested entry path (`abs`) as the HTML document URL base so
  // in-root file and directory symlinks emit stylesheet links matching
  // `Site.pageUrl`'s virtual path.
  return finalizeLowered(ev, mod, abs, siteRoot, opts);
}

export type JsxRootDiscoveryResult = {
  roots: string[];
  helpers: string[];
};

/** Computes root screen files vs imported helper modules for a directory of
 *  Pure UI-JSX files using Babel's real runtime import/re-export graph,
 *  traversing `.ts`/`.js` barrels and diagnosing dependency cycles while
 *  enforcing the same import depth, byte, and step budgets as lowering. */
export function discoverJsxRoots(jsxFiles: string[], siteRoot: string, limits?: JsxLimits): JsxRootDiscoveryResult {
  const rootReal = canonicalRootDir(siteRoot);
  const budget = new Budget(limits);
  const canonicalFiles: string[] = [];
  const jsxSet = new Set<string>();
  for (const f of jsxFiles) {
    const real = safeCanonicalFileInside(f, rootReal);
    if (!real) {
      throw new JsxValidationError("FORBIDDEN_IMPORT", `file "${f}" resolves outside site root`, f);
    }
    if (!jsxSet.has(real)) {
      jsxSet.add(real);
      canonicalFiles.push(real);
    }
  }

  const adj = new Map<string, string[]>();
  const importedHelpers = new Set<string>();

  const loadEdges = (file: string): string[] => {
    const cached = adj.get(file);
    if (cached) return cached;
    const size = statSync(file).size;
    budget.chargeImport(size, file);
    const source = readFileSync(file, "utf8");
    const specs = extractRuntimeRelativeImports(source, file);
    const targets: string[] = [];
    for (const spec of specs) {
      budget.step(file);
      let target: string | null = null;
      const baseDir = dirname(file);
      for (const ext of MODULE_EXTS) {
        const candidate = resolve(baseDir, spec + ext);
        if (!existsSync(candidate)) continue;
        try {
          if (!statSync(candidate).isFile()) continue;
        } catch {
          continue;
        }
        const real = safeCanonicalFileInside(candidate, rootReal);
        if (!real) {
          throw new JsxValidationError("FORBIDDEN_IMPORT", `import "${spec}" escapes site root`, file);
        }
        target = real;
        break;
      }
      if (target) targets.push(target);
    }
    adj.set(file, targets);
    return targets;
  };

  // Traverse transitive runtime imports (including through .ts/.js barrels),
  // detect cycles, and enforce `maxImportDepth` independent of file order.
  const color = new Map<string, 0 | 1 | 2>(); // 0=unvisited, 1=visiting, 2=done
  const maxSubtreeDepth = new Map<string, number>();
  const stack: string[] = [];

  const dfs = (node: string, markImported: boolean, depth: number): number => {
    budget.step(node);
    if (markImported && jsxSet.has(node)) {
      importedHelpers.add(node);
    }
    const c = color.get(node) ?? 0;
    if (c === 1) {
      const start = stack.indexOf(node);
      const cycle = [...stack.slice(start), node].join(" -> ");
      throw new Error(`circular JSX module import detected: ${cycle}`);
    }
    if (depth >= budget.maxImportDepth) {
      throw new Error(`${node}: Pure UI-JSX import depth exceeded limit (${budget.maxImportDepth})`);
    }
    if (c === 2) {
      const sub = maxSubtreeDepth.get(node) ?? 0;
      if (depth + sub >= budget.maxImportDepth) {
        throw new Error(`${node}: Pure UI-JSX import depth exceeded limit (${budget.maxImportDepth})`);
      }
      return sub;
    }
    color.set(node, 1);
    stack.push(node);
    let deepest = 0;
    for (const next of loadEdges(node)) {
      const childDepth = 1 + dfs(next, true, depth + 1);
      if (childDepth > deepest) deepest = childDepth;
    }
    stack.pop();
    color.set(node, 2);
    maxSubtreeDepth.set(node, deepest);
    return deepest;
  };

  for (const f of canonicalFiles) {
    // Run DFS from each candidate; mark direct & transitive targets as helpers.
    const c = color.get(f) ?? 0;
    if (c === 0) {
      dfs(f, false, 0);
    }
  }

  const roots = canonicalFiles.filter((f) => !importedHelpers.has(f));
  const helpers = canonicalFiles.filter((f) => importedHelpers.has(f));
  return { roots, helpers };
}
