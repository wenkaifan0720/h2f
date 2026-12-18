// Sandboxed Pure UI-JSX AST evaluator and HTML/CSS lowerer.
// Evaluates validated Pure UI-JSX modules with ZERO eval/new Function/arbitrary JS
// execution, resolves confined relative imports, compiles used Tailwind v4 utility
// classes, and stamps explicit component/prop/callback provenance attributes for h2f.

import { existsSync, readFileSync, realpathSync, statSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import {
  ALLOWED_GLOBAL_FUNCTIONS,
  ALLOWED_NAMESPACE_METHODS,
  ALLOWED_PURE_METHODS,
  JsxValidationError,
  parseAndValidateJsx,
  type ComponentDeclInfo,
  type ValidatedModule,
} from "./validate.ts";
import { escapeHtmlAttr, escapeHtmlText, jsxAttrToHtml, styleObjectToCss, VOID_HTML_TAGS } from "./style.ts";
import { compileTailwindClasses } from "./tailwind.ts";

const MAX_STEPS = 100_000;
const MAX_DEPTH = 64;
const EVENT_PROP_RX = /^on[A-Z]/;
const FORBIDDEN_KEYS = new Set(["__proto__", "prototype", "constructor"]);
const MODULE_EXTS = ["", ".tsx", ".jsx", ".ts", ".js", "/index.tsx", "/index.jsx", "/index.ts", "/index.js"];

export type JsxLowerOpts = {
  siteRoot?: string;
  componentName?: string;
  tailwind?: boolean;
};

export type JsxLowerResult = {
  html: string;
  cssFiles: string[];
  tailwindUsed: boolean;
  components: ComponentDeclInfo[];
  warnings: string[];
};

type PureFn = {
  readonly __pureFn: true;
  name: string;
  node: any;
  env: Scope;
  callbackProps: readonly string[];
  isComponent: boolean;
};

type CallbackSlot = {
  readonly __callbackSlot: true;
  propName: string;
};

type VElement = {
  readonly __vnode: "element";
  tag: string;
  inSvg: boolean;
  attrs: Record<string, string | boolean>;
  children: VNode[];
};

type VText = {
  readonly __vnode: "text";
  value: string;
};

type VFragment = {
  readonly __vnode: "fragment";
  children: VNode[];
};

type VNode = VElement | VText | VFragment;

type Scope = Map<string, unknown>;

const RETURN_SIGNAL = Symbol("return");
type ReturnSignal = { [RETURN_SIGNAL]: true; value: unknown };

function isPureFn(v: unknown): v is PureFn {
  return typeof v === "object" && v !== null && (v as any).__pureFn === true;
}

function isCallbackSlot(v: unknown): v is CallbackSlot {
  return typeof v === "object" && v !== null && (v as any).__callbackSlot === true;
}

function isVNode(v: unknown): v is VNode {
  return typeof v === "object" && v !== null && typeof (v as any).__vnode === "string";
}

function isReturnSignal(v: unknown): v is ReturnSignal {
  return typeof v === "object" && v !== null && (v as any)[RETURN_SIGNAL] === true;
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

function safeCanonicalInside(target: string, rootReal: string): string | null {
  try {
    const real = realpathSync(target);
    const cleanRoot = rootReal.endsWith(sep) && rootReal.length > 1 ? rootReal.slice(0, -1) : rootReal;
    if (real === cleanRoot || real.startsWith(cleanRoot + sep)) return real;
    return null;
  } catch {
    return null;
  }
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
    const real = safeCanonicalInside(candidate, rootReal);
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
  const real = safeCanonicalInside(candidate, rootReal);
  if (!real) {
    throw new JsxValidationError("FORBIDDEN_IMPORT", `CSS import "${specifier}" escapes site root`, fromFile);
  }
  return real;
}

type ModuleExports = {
  validated: ValidatedModule;
  named: Map<string, unknown>;
  defaultExport?: unknown;
  hasDefault: boolean;
};

class Evaluator {
  private steps = 0;
  private depth = 0;
  private readonly loaded = new Map<string, ModuleExports>();
  private readonly loading = new Set<string>();
  readonly cssFiles: string[] = [];
  private readonly cssSeen = new Set<string>();
  readonly warnings: string[] = [];
  private readonly rootReal: string;

  constructor(siteRoot: string) {
    this.rootReal = existsSync(siteRoot) ? realpathSync(siteRoot) : resolve(siteRoot);
  }

  private tick(file: string, node?: any): void {
    if (++this.steps > MAX_STEPS) {
      const line = node?.loc?.start?.line ?? 1;
      throw new Error(`${file}:${line}: Pure UI-JSX evaluation exceeded step limit (${MAX_STEPS})`);
    }
  }

  loadFile(filePath: string): ModuleExports {
    const real = safeCanonicalInside(filePath, this.rootReal) ?? resolve(filePath);
    const cached = this.loaded.get(real);
    if (cached) return cached;
    if (this.loading.has(real)) {
      throw new Error(`${real}: circular module import detected`);
    }
    const source = readFileSync(real, "utf8");
    return this.loadSource(source, real);
  }

  loadSource(source: string, filePath: string): ModuleExports {
    const validated = parseAndValidateJsx(source, filePath);
    this.loading.add(filePath);
    try {
      const env: Scope = new Map();
      const named = new Map<string, unknown>();
      let defaultExport: unknown = undefined;
      let hasDefault = false;

      // Built-in Fragment sentinel (for React.Fragment / Fragment)
      const fragmentSentinel: PureFn = {
        __pureFn: true,
        name: "Fragment",
        node: null,
        env: new Map(),
        callbackProps: [],
        isComponent: false,
      };
      env.set("Fragment", fragmentSentinel);
      env.set("React", { Fragment: fragmentSentinel });

      // Record CSS imports in declaration order.
      for (const cssSpec of validated.cssImports) {
        const cssPath = resolveConfinedCss(filePath, cssSpec, this.rootReal);
        if (this.cssSeen.add(cssPath)) this.cssFiles.push(cssPath);
      }

      // Load local relative module imports.
      for (const imp of validated.moduleImports) {
        const target = resolveConfinedModule(filePath, imp.source, this.rootReal);
        const mod = this.loadFile(target);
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
        defaultExport = this.evalExpr(stmt.expression, env, filePath);
        hasDefault = true;
        const result: ModuleExports = { validated, named, defaultExport, hasDefault };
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
            __pureFn: true,
            name,
            node: decl,
            env,
            callbackProps: meta?.callbackProps ?? [],
            isComponent: /^[A-Z]/.test(name),
          };
          env.set(name, fn);
        }
      }

      // Pass 2: evaluate top-level declarations and exports in order.
      for (const stmt of validated.ast.program.body) {
        switch (stmt.type) {
          case "VariableDeclaration":
            this.evalVarDecl(stmt, env, filePath, compMetaByName);
            break;
          case "ExportNamedDeclaration": {
            if (stmt.exportKind === "type") break;
            if (stmt.source) {
              const target = resolveConfinedModule(filePath, stmt.source.value, this.rootReal);
              const mod = this.loadFile(target);
              for (const spec of stmt.specifiers ?? []) {
                if (spec.type === "ExportSpecifier") {
                  const local = spec.local?.name ?? "";
                  const exported = spec.exported?.name ?? spec.exported?.value ?? "";
                  if (local === "default" && mod.hasDefault) named.set(exported, mod.defaultExport);
                  else if (mod.named.has(local)) named.set(exported, mod.named.get(local));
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
              if (spec.type === "ExportSpecifier") {
                const local = spec.local?.name ?? "";
                const exported = spec.exported?.name ?? spec.exported?.value ?? "";
                named.set(exported, env.get(local));
              }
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
                  __pureFn: true,
                  name,
                  node: decl,
                  env,
                  callbackProps: meta?.callbackProps ?? [],
                  isComponent: true,
                } satisfies PureFn;
              }
            } else if (decl.type === "ArrowFunctionExpression") {
              const meta = compMetaByName.get("DefaultScreen");
              defaultExport = {
                __pureFn: true,
                name: "DefaultScreen",
                node: decl,
                env,
                callbackProps: meta?.callbackProps ?? [],
                isComponent: true,
              } satisfies PureFn;
            } else {
              defaultExport = this.evalExpr(decl, env, filePath);
            }
            break;
          }
        }
      }

      const result: ModuleExports = { validated, named, defaultExport, hasDefault };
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
      this.bindPattern(d.id, val, env, file, names);
    }
    return names;
  }

  private bindPattern(pat: any, val: unknown, env: Scope, file: string, boundOut?: string[]): void {
    if (!pat) return;
    switch (pat.type) {
      case "Identifier":
        env.set(pat.name, val);
        boundOut?.push(pat.name);
        return;
      case "AssignmentPattern": {
        const resolved = val === undefined ? this.evalExpr(pat.right, env, file) : val;
        this.bindPattern(pat.left, resolved, env, file, boundOut);
        return;
      }
      case "ObjectPattern": {
        const obj = (val && typeof val === "object" ? val : {}) as Record<string, unknown>;
        const used = new Set<string>();
        for (const prop of pat.properties ?? []) {
          if (prop.type === "RestElement") {
            const rest: Record<string, unknown> = Object.create(null);
            for (const [k, v] of Object.entries(obj)) {
              if (!used.has(k) && !FORBIDDEN_KEYS.has(k)) rest[k] = v;
            }
            this.bindPattern(prop.argument, rest, env, file, boundOut);
          } else if (prop.type === "ObjectProperty") {
            const key = prop.computed
              ? String(this.evalExpr(prop.key, env, file))
              : prop.key.type === "Identifier"
                ? prop.key.name
                : String(prop.key.value);
            if (FORBIDDEN_KEYS.has(key)) continue;
            used.add(key);
            const propVal = Object.prototype.hasOwnProperty.call(obj, key) ? obj[key] : undefined;
            this.bindPattern(prop.value, propVal, env, file, boundOut);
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
            this.bindPattern(elem.argument, arr.slice(i), env, file, boundOut);
          } else {
            this.bindPattern(elem, arr[i], env, file, boundOut);
          }
        }
        return;
      }
    }
  }

  private evalBlock(stmts: any[], env: Scope, file: string): unknown {
    for (const stmt of stmts) {
      this.tick(file, stmt);
      switch (stmt.type) {
        case "EmptyStatement":
          continue;
        case "VariableDeclaration":
          this.evalVarDecl(stmt, env, file);
          break;
        case "ReturnStatement":
          return {
            [RETURN_SIGNAL]: true,
            value: stmt.argument ? this.evalExpr(stmt.argument, env, file) : undefined,
          } satisfies ReturnSignal;
        case "IfStatement": {
          const cond = this.evalExpr(stmt.test, env, file);
          const branch = cond ? stmt.consequent : stmt.alternate;
          if (!branch) break;
          const res =
            branch.type === "BlockStatement"
              ? this.evalBlock(branch.body, new Map(env), file)
              : this.evalBlock([branch], new Map(env), file);
          if (isReturnSignal(res)) return res;
          break;
        }
      }
    }
    return undefined;
  }

  private callPureFn(fn: PureFn, args: unknown[], file: string, activeCallbacks?: Set<string>): unknown {
    if (!fn.node) {
      // Built-in Fragment
      const props = (args[0] ?? {}) as Record<string, unknown>;
      return { __vnode: "fragment", children: this.normalizeChildren(props.children) } satisfies VFragment;
    }
    if (++this.depth > MAX_DEPTH) {
      throw new Error(`${file}: component recursion depth exceeded (${MAX_DEPTH}) in "${fn.name || "anonymous"}"`);
    }
    try {
      const localEnv: Scope = new Map(fn.env);
      const params: any[] = fn.node.params ?? [];
      for (let i = 0; i < params.length; i++) {
        this.bindPattern(params[i], args[i], localEnv, file);
      }
      // Inside a component, ensure declared callback props resolve to CallbackSlot sentinels
      // so `onClick={onTap}` can record exact callback metadata even when no runtime handler is passed.
      if (fn.isComponent) {
        const propsArg = (args[0] && typeof args[0] === "object" ? args[0] : {}) as Record<string, unknown>;
        for (const cbName of fn.callbackProps) {
          const existing = localEnv.get(cbName);
          if (existing === undefined || isPureFn(existing) || isCallbackSlot(existing)) {
            localEnv.set(cbName, { __callbackSlot: true, propName: cbName } satisfies CallbackSlot);
          }
        }
        // Also wrap any passed `onX` prop in props object if component uses `props.onTap`.
        if (params[0]?.type === "Identifier" || (params[0]?.type === "AssignmentPattern" && params[0].left?.type === "Identifier")) {
          const pIdent = params[0].type === "Identifier" ? params[0].name : params[0].left.name;
          const bound = localEnv.get(pIdent);
          const obj: Record<string, unknown> = Object.create(null);
          if (bound && typeof bound === "object") Object.assign(obj, bound);
          for (const cbName of fn.callbackProps) {
            obj[cbName] = { __callbackSlot: true, propName: cbName } satisfies CallbackSlot;
          }
          for (const k of Object.keys(propsArg)) {
            if (EVENT_PROP_RX.test(k) && !FORBIDDEN_KEYS.has(k)) {
              obj[k] = { __callbackSlot: true, propName: k } satisfies CallbackSlot;
            }
          }
          localEnv.set(pIdent, obj);
        }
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

  /** Extracts the semantic callback prop name referenced by a JSX event handler
   *  expression like `onClick={onTap}`, `onClick={props.onSelect}`, or
   *  `onClick={() => onSelect?.(item.id)}`. */
  private extractCallbackName(expr: any, env: Scope): string | null {
    if (!expr) return null;
    switch (expr.type) {
      case "TSAsExpression":
      case "TSSatisfiesExpression":
      case "TSNonNullExpression":
      case "TSTypeAssertion":
      case "ParenthesizedExpression":
        return this.extractCallbackName(expr.expression, env);
      case "Identifier": {
        const v = env.get(expr.name);
        if (isCallbackSlot(v)) return v.propName;
        return EVENT_PROP_RX.test(expr.name) ? expr.name : null;
      }
      case "MemberExpression":
      case "OptionalMemberExpression": {
        const prop = !expr.computed && expr.property?.type === "Identifier" ? expr.property.name : null;
        if (prop && EVENT_PROP_RX.test(prop)) return prop;
        return null;
      }
      case "ArrowFunctionExpression": {
        const body = expr.body;
        if (body.type === "BlockStatement") {
          for (const st of body.body ?? []) {
            if (st.type === "ExpressionStatement") {
              const found = this.extractCallbackName(st.expression, env);
              if (found) return found;
            } else if (st.type === "ReturnStatement" && st.argument) {
              const found = this.extractCallbackName(st.argument, env);
              if (found) return found;
            }
          }
          return null;
        }
        return this.extractCallbackName(body, env);
      }
      case "CallExpression":
      case "OptionalCallExpression":
        return this.extractCallbackName(expr.callee, env);
      default:
        return null;
    }
  }

  private evalExpr(expr: any, env: Scope, file: string, inSvg = false): unknown {
    this.tick(file, expr);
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
        if (env.has(expr.name)) return env.get(expr.name);
        if (ALLOWED_GLOBAL_FUNCTIONS.has(expr.name) || expr.name in ALLOWED_NAMESPACE_METHODS) {
          return { __builtin: expr.name };
        }
        return undefined;
      case "TemplateLiteral": {
        let out = "";
        const quasis: any[] = expr.quasis ?? [];
        const exprs: any[] = expr.expressions ?? [];
        for (let i = 0; i < quasis.length; i++) {
          out += quasis[i].value?.cooked ?? quasis[i].value?.raw ?? "";
          if (i < exprs.length) {
            const v = this.evalExpr(exprs[i], env, file, inSvg);
            out += v === null || v === undefined ? "" : String(v);
          }
        }
        return out;
      }
      case "ArrayExpression": {
        const out: unknown[] = [];
        for (const el of expr.elements ?? []) {
          if (!el) {
            out.push(undefined);
          } else if (el.type === "SpreadElement") {
            const iter = this.evalExpr(el.argument, env, file, inSvg);
            if (Array.isArray(iter)) out.push(...iter);
          } else {
            out.push(this.evalExpr(el, env, file, inSvg));
          }
        }
        return out;
      }
      case "ObjectExpression": {
        const obj: Record<string, unknown> = Object.create(null);
        for (const prop of expr.properties ?? []) {
          if (prop.type === "SpreadElement") {
            const src = this.evalExpr(prop.argument, env, file, inSvg);
            if (src && typeof src === "object") {
              for (const [k, v] of Object.entries(src)) {
                if (!FORBIDDEN_KEYS.has(k)) obj[k] = v;
              }
            }
          } else if (prop.type === "ObjectProperty") {
            const key = prop.computed
              ? String(this.evalExpr(prop.key, env, file, inSvg))
              : prop.key.type === "Identifier"
                ? prop.key.name
                : String(prop.key.value);
            if (!FORBIDDEN_KEYS.has(key)) {
              obj[key] = this.evalExpr(prop.value, env, file, inSvg);
            }
          }
        }
        return obj;
      }
      case "MemberExpression":
      case "OptionalMemberExpression": {
        const obj = this.evalExpr(expr.object, env, file, inSvg);
        if (obj === null || obj === undefined) {
          if (expr.optional || expr.type === "OptionalMemberExpression") return undefined;
          return undefined;
        }
        const key = expr.computed
          ? String(this.evalExpr(expr.property, env, file, inSvg))
          : expr.property.name;
        if (FORBIDDEN_KEYS.has(key)) return undefined;
        if (Array.isArray(obj) || typeof obj === "string") {
          if (key === "length") return obj.length;
          const idx = Number(key);
          if (Number.isInteger(idx) && idx >= 0) return obj[idx];
          return undefined;
        }
        if (typeof obj === "object" && Object.prototype.hasOwnProperty.call(obj, key)) {
          return (obj as Record<string, unknown>)[key];
        }
        return undefined;
      }
      case "UnaryExpression": {
        const v = this.evalExpr(expr.argument, env, file, inSvg);
        switch (expr.operator) {
          case "!": return !v;
          case "+": return +(v as any);
          case "-": return -(v as any);
          case "typeof": return typeof v;
          case "void": return undefined;
          default: return undefined;
        }
      }
      case "BinaryExpression": {
        const l = this.evalExpr(expr.left, env, file, inSvg) as any;
        const r = this.evalExpr(expr.right, env, file, inSvg) as any;
        switch (expr.operator) {
          case "+": return l + r;
          case "-": return l - r;
          case "*": return l * r;
          case "/": return l / r;
          case "%": return l % r;
          case "**": return l ** r;
          case "===": return l === r;
          case "!==": return l !== r;
          case "==": return l == r;
          case "!=": return l != r;
          case "<": return l < r;
          case "<=": return l <= r;
          case ">": return l > r;
          case ">=": return l >= r;
          case "in": return l != null && r != null && typeof r === "object" && Object.prototype.hasOwnProperty.call(r, String(l));
          default: return undefined;
        }
      }
      case "LogicalExpression": {
        const l = this.evalExpr(expr.left, env, file, inSvg);
        if (expr.operator === "&&") return l ? this.evalExpr(expr.right, env, file, inSvg) : l;
        if (expr.operator === "||") return l ? l : this.evalExpr(expr.right, env, file, inSvg);
        if (expr.operator === "??") return l !== null && l !== undefined ? l : this.evalExpr(expr.right, env, file, inSvg);
        return undefined;
      }
      case "ConditionalExpression": {
        const cond = this.evalExpr(expr.test, env, file, inSvg);
        return cond
          ? this.evalExpr(expr.consequent, env, file, inSvg)
          : this.evalExpr(expr.alternate, env, file, inSvg);
      }
      case "ArrowFunctionExpression":
        return {
          __pureFn: true,
          name: "",
          node: expr,
          env: new Map(env),
          callbackProps: [],
          isComponent: false,
        } satisfies PureFn;
      case "CallExpression":
      case "OptionalCallExpression":
        return this.evalCall(expr, env, file, inSvg);
      case "JSXElement":
        return this.evalJsxElement(expr, env, file, inSvg);
      case "JSXFragment": {
        const children = this.evalJsxChildren(expr.children ?? [], env, file, inSvg);
        return { __vnode: "fragment", children } satisfies VFragment;
      }
      case "TSAsExpression":
      case "TSSatisfiesExpression":
      case "TSNonNullExpression":
      case "TSTypeAssertion":
      case "ParenthesizedExpression":
        return this.evalExpr(expr.expression, env, file, inSvg);
      default:
        return undefined;
    }
  }

  private evalCall(expr: any, env: Scope, file: string, inSvg: boolean): unknown {
    const callee = expr.callee;
    const evalArgs = () => {
      const out: unknown[] = [];
      for (const a of expr.arguments ?? []) {
        if (a.type === "SpreadElement") {
          const v = this.evalExpr(a.argument, env, file, inSvg);
          if (Array.isArray(v)) out.push(...v);
        } else {
          out.push(this.evalExpr(a, env, file, inSvg));
        }
      }
      return out;
    };

    if (callee.type === "MemberExpression" || callee.type === "OptionalMemberExpression") {
      const method = !callee.computed && callee.property?.type === "Identifier" ? callee.property.name : null;
      if (!method) return undefined;
      // Built-in namespace calls: Math.*, Object.*, Array.isArray
      if (callee.object?.type === "Identifier" && callee.object.name in ALLOWED_NAMESPACE_METHODS) {
        const nsName = callee.object.name;
        const allowed = ALLOWED_NAMESPACE_METHODS[nsName]!;
        if (!allowed.has(method)) return undefined;
        const args = evalArgs();
        if (nsName === "Math") return (Math as any)[method](...args);
        if (nsName === "Object") {
          const target = args[0];
          if (!target || typeof target !== "object") return [];
          return (Object as any)[method](target);
        }
        if (nsName === "Array" && method === "isArray") return Array.isArray(args[0]);
        return undefined;
      }

      const target = this.evalExpr(callee.object, env, file, inSvg);
      if (target === null || target === undefined) return undefined;
      // Calling a namespaced component function (e.g. Components.Card(props))
      if (typeof target === "object" && !Array.isArray(target) && Object.prototype.hasOwnProperty.call(target, method)) {
        const member = (target as Record<string, unknown>)[method];
        if (isPureFn(member)) return this.callPureFn(member, evalArgs(), file);
      }

      if (!ALLOWED_PURE_METHODS.has(method)) return undefined;
      const args = evalArgs();

      if (Array.isArray(target)) {
        const invokeCb = (cb: unknown, item: unknown, idx: number) =>
          isPureFn(cb) ? this.callPureFn(cb, [item, idx, target], file) : undefined;
        switch (method) {
          case "map": return target.map((item, idx) => invokeCb(args[0], item, idx));
          case "filter": return target.filter((item, idx) => Boolean(invokeCb(args[0], item, idx)));
          case "flatMap": return target.flatMap((item, idx) => invokeCb(args[0], item, idx));
          case "find": return target.find((item, idx) => Boolean(invokeCb(args[0], item, idx)));
          case "some": return target.some((item, idx) => Boolean(invokeCb(args[0], item, idx)));
          case "every": return target.every((item, idx) => Boolean(invokeCb(args[0], item, idx)));
          case "slice": return target.slice(args[0] as any, args[1] as any);
          case "join": return target.join(args[0] as any);
          case "includes": return target.includes(args[0]);
          case "indexOf": return target.indexOf(args[0]);
          case "at": return target.at(args[0] as any);
          case "concat": return target.concat(...args);
          default: return undefined;
        }
      }
      if (typeof target === "string") {
        switch (method) {
          case "trim": return target.trim();
          case "toUpperCase": return target.toUpperCase();
          case "toLowerCase": return target.toLowerCase();
          case "startsWith": return target.startsWith(String(args[0] ?? ""));
          case "endsWith": return target.endsWith(String(args[0] ?? ""));
          case "includes": return target.includes(String(args[0] ?? ""));
          case "indexOf": return target.indexOf(String(args[0] ?? ""));
          case "slice": return target.slice(args[0] as any, args[1] as any);
          case "split": return target.split(String(args[0] ?? ""));
          case "replace": return target.replace(String(args[0] ?? ""), String(args[1] ?? ""));
          case "replaceAll": return target.replaceAll(String(args[0] ?? ""), String(args[1] ?? ""));
          case "padStart": return target.padStart(Number(args[0] ?? 0), args[1] === undefined ? undefined : String(args[1]));
          case "padEnd": return target.padEnd(Number(args[0] ?? 0), args[1] === undefined ? undefined : String(args[1]));
          case "repeat": return target.repeat(Math.max(0, Math.min(256, Number(args[0] ?? 0))));
          case "toString": return target;
          default: return undefined;
        }
      }
      if (typeof target === "number") {
        if (method === "toFixed") return target.toFixed(args[0] === undefined ? undefined : Number(args[0]));
        if (method === "toString") return target.toString(args[0] === undefined ? undefined : Number(args[0]));
      }
      return undefined;
    }

    if (callee.type === "Identifier" && ALLOWED_GLOBAL_FUNCTIONS.has(callee.name)) {
      const args = evalArgs();
      switch (callee.name) {
        case "Boolean": return Boolean(args[0]);
        case "String": return String(args[0] ?? "");
        case "Number": return Number(args[0]);
        case "parseInt": return parseInt(String(args[0] ?? ""), args[1] as any);
        case "parseFloat": return parseFloat(String(args[0] ?? ""));
      }
    }

    const fn = this.evalExpr(callee, env, file, inSvg);
    if (isPureFn(fn)) return this.callPureFn(fn, evalArgs(), file);
    return undefined;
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

  private evalJsxElement(el: any, env: Scope, file: string, inSvg: boolean): VNode | null {
    const tag = this.resolveJsxTagName(el.openingElement.name, env);
    const nextInSvg = inSvg || (tag.kind === "intrinsic" && tag.tag === "svg");

    // Collect props / attributes.
    const rawProps: Record<string, unknown> = Object.create(null);
    let callbackOnEl: string | null = null;

    for (const attr of el.openingElement.attributes ?? []) {
      if (attr.type === "JSXSpreadAttribute") {
        const spread = this.evalExpr(attr.argument, env, file, nextInSvg);
        if (spread && typeof spread === "object") {
          for (const [k, v] of Object.entries(spread)) {
            if (!FORBIDDEN_KEYS.has(k)) rawProps[k] = v;
          }
        }
      } else if (attr.type === "JSXAttribute") {
        const name =
          attr.name.type === "JSXIdentifier"
            ? attr.name.name
            : `${attr.name.namespace.name}:${attr.name.name.name}`;
        if (EVENT_PROP_RX.test(name)) {
          if (tag.kind === "intrinsic") {
            const cbName =
              attr.value?.type === "JSXExpressionContainer"
                ? this.extractCallbackName(attr.value.expression, env)
                : null;
            if (cbName) {
              callbackOnEl = cbName;
              this.currentComponentCallbacks?.add(cbName);
            } else {
              callbackOnEl = name === "onClick" || name === "onPress" ? "onTap" : name;
            }
          } else {
            const cbName =
              attr.value?.type === "JSXExpressionContainer"
                ? this.extractCallbackName(attr.value.expression, env)
                : null;
            rawProps[name] = { __callbackSlot: true, propName: cbName ?? name } satisfies CallbackSlot;
          }
          continue;
        }
        if (!attr.value) {
          rawProps[name] = true;
        } else if (attr.value.type === "StringLiteral") {
          rawProps[name] = attr.value.value;
        } else if (attr.value.type === "JSXExpressionContainer") {
          rawProps[name] = this.evalExpr(attr.value.expression, env, file, nextInSvg);
        } else if (attr.value.type === "JSXElement" || attr.value.type === "JSXFragment") {
          rawProps[name] = this.evalExpr(attr.value, env, file, nextInSvg);
        }
      }
    }

    // Detect if this element directly contains a `.map(...)` repeat expression.
    let repeatName: string | null = null;
    for (const child of el.children ?? []) {
      if (
        child.type === "JSXExpressionContainer" &&
        (child.expression.type === "CallExpression" || child.expression.type === "OptionalCallExpression") &&
        (child.expression.callee.type === "MemberExpression" || child.expression.callee.type === "OptionalMemberExpression") &&
        child.expression.callee.property?.name === "map"
      ) {
        const src = child.expression.callee.object;
        if (src?.type === "Identifier") repeatName = src.name;
        else if (src?.type === "MemberExpression" && src.property?.type === "Identifier") repeatName = src.property.name;
      }
    }

    const children = this.evalJsxChildren(el.children ?? [], env, file, nextInSvg);

    if (tag.kind === "component") {
      if (children.length > 0 && rawProps.children === undefined) {
        rawProps.children = children.length === 1 ? children[0] : children;
      }
      const wiredCallbacks = new Set<string>();
      const rendered = this.callPureFn(tag.fn, [rawProps], file, wiredCallbacks);
      const nodes = this.normalizeChildren(rendered);
      if (nodes.length === 0) return null;

      // Stamp explicit component provenance onto the root rendered element(s).
      if (tag.name !== "Fragment") {
        const scalarProps: Record<string, string | number | boolean> = {};
        let propCount = 0;
        for (const [k, v] of Object.entries(rawProps)) {
          if (k === "children" || k === "key" || k === "ref" || EVENT_PROP_RX.test(k)) continue;
          if (typeof v === "string" || typeof v === "number" || typeof v === "boolean") {
            if (propCount++ < 12) scalarProps[k] = v;
          }
        }
        const cbList = [...new Set([...wiredCallbacks, ...tag.fn.callbackProps])].sort();
        const stampRoot = (node: VNode): void => {
          if (node.__vnode === "element") {
            if (!node.attrs["layer-name"]) node.attrs["layer-name"] = tag.name;
            if (!node.attrs["data-h2f-component"]) node.attrs["data-h2f-component"] = tag.name;
            if (Object.keys(scalarProps).length > 0 && !node.attrs["data-h2f-props"]) {
              const serialized = JSON.stringify(scalarProps);
              if (serialized.length <= 512) node.attrs["data-h2f-props"] = serialized;
            }
            if (cbList.length > 0 && !node.attrs["data-h2f-callbacks"]) {
              node.attrs["data-h2f-callbacks"] = cbList.join(",");
            }
          } else if (node.__vnode === "fragment") {
            for (const c of node.children) stampRoot(c);
          }
        };
        for (const n of nodes) stampRoot(n);
      }

      if (nodes.length === 1) return nodes[0]!;
      return { __vnode: "fragment", children: nodes };
    }

    // Intrinsic HTML / SVG element.
    const attrs: Record<string, string | boolean> = Object.create(null);
    for (const [k, v] of Object.entries(rawProps)) {
      if (v === null || v === undefined || v === false) continue;
      if (k === "style") {
        if (typeof v === "string") {
          if (v.trim()) attrs.style = v.trim();
        } else if (typeof v === "object") {
          const css = styleObjectToCss(v as Record<string, unknown>);
          if (css) attrs.style = css;
        }
        continue;
      }
      const htmlAttr = jsxAttrToHtml(k, nextInSvg);
      if (!htmlAttr) continue;
      if (v === true) attrs[htmlAttr] = true;
      else if (typeof v === "string" || typeof v === "number") attrs[htmlAttr] = String(v);
    }
    if (callbackOnEl) attrs["data-h2f-callback"] = callbackOnEl;
    if (repeatName) attrs["data-h2f-repeat"] = repeatName;

    return { __vnode: "element", tag: tag.tag, inSvg: nextInSvg, attrs, children };
  }

  private evalJsxChildren(rawChildren: any[], env: Scope, file: string, inSvg: boolean): VNode[] {
    const out: VNode[] = [];
    for (const child of rawChildren) {
      if (child.type === "JSXText") {
        const cleaned = cleanJsxText(child.value);
        if (cleaned !== "") out.push({ __vnode: "text", value: cleaned });
      } else if (child.type === "JSXExpressionContainer") {
        if (child.expression.type === "JSXEmptyExpression") continue;
        const val = this.evalExpr(child.expression, env, file, inSvg);
        out.push(...this.normalizeChildren(val));
      } else if (child.type === "JSXElement" || child.type === "JSXFragment") {
        const val = this.evalExpr(child, env, file, inSvg);
        out.push(...this.normalizeChildren(val));
      }
    }
    return out;
  }

  private normalizeChildren(val: unknown): VNode[] {
    if (val === null || val === undefined || typeof val === "boolean") return [];
    if (typeof val === "string" || typeof val === "number") {
      return [{ __vnode: "text", value: String(val) }];
    }
    if (Array.isArray(val)) {
      const out: VNode[] = [];
      for (const item of val) out.push(...this.normalizeChildren(item));
      return out;
    }
    if (isVNode(val)) return [val];
    return [];
  }
}

function collectClasses(node: VNode, out: Set<string>): void {
  if (node.__vnode === "element") {
    const cls = node.attrs.class;
    if (typeof cls === "string") {
      for (const token of cls.split(/\s+/)) {
        if (token) out.add(token);
      }
    }
    for (const c of node.children) collectClasses(c, out);
  } else if (node.__vnode === "fragment") {
    for (const c of node.children) collectClasses(c, out);
  }
}

function serializeVNode(node: VNode): string {
  if (node.__vnode === "text") return escapeHtmlText(node.value);
  if (node.__vnode === "fragment") return node.children.map(serializeVNode).join("");
  let out = `<${node.tag}`;
  for (const [k, v] of Object.entries(node.attrs)) {
    if (v === true) out += ` ${k}`;
    else out += ` ${k}="${escapeHtmlAttr(v)}"`;
  }
  if (!node.inSvg && VOID_HTML_TAGS.has(node.tag.toLowerCase())) {
    return `${out}>`;
  }
  if (node.inSvg && node.children.length === 0) {
    return `${out} />`;
  }
  out += ">";
  for (const c of node.children) out += serializeVNode(c);
  out += `</${node.tag}>`;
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
  const exportedComps = mod.validated.components.filter((c) => c.exported);
  if (exportedComps.length > 0) {
    return mod.named.get(exportedComps.at(-1)!.name);
  }
  throw new Error(`${mod.validated.filePath}: no default export, exported component, or bare JSX root found`);
}

function renderEntryToVNodes(ev: Evaluator, mod: ModuleExports, opts: JsxLowerOpts): VNode[] {
  const entry = selectEntry(mod, opts.componentName);
  if (isPureFn(entry)) {
    // Render entry component with default props.
    const rendered = (ev as any).callPureFn(entry, [Object.create(null)], mod.validated.filePath);
    return (ev as any).normalizeChildren(rendered);
  }
  return (ev as any).normalizeChildren(entry);
}

function buildHtmlDocument(
  nodes: VNode[],
  entryFilePath: string,
  cssFiles: string[],
  tailwindCss: string,
): string {
  const rawEntryDir = dirname(entryFilePath);
  const entryDir = existsSync(rawEntryDir) ? realpathSync(rawEntryDir) : rawEntryDir;
  const headParts: string[] = ['<meta charset="utf-8">'];
  if (tailwindCss) {
    headParts.push(`<style data-h2f-tailwind="1">\n${tailwindCss}\n</style>`);
  } else {
    headParts.push(`<style data-h2f-jsx-reset="1">html, body { margin: 0; padding: 0; }</style>`);
  }
  for (const cssFile of cssFiles) {
    const rel = relative(entryDir, cssFile).split(sep).join("/");
    headParts.push(`<link rel="stylesheet" href="${escapeHtmlAttr(rel)}">`);
  }

  // If the JSX already rendered an <html> root, inject stylesheets inside its <head>.
  if (nodes.length === 1 && nodes[0]!.__vnode === "element" && nodes[0]!.tag.toLowerCase() === "html") {
    const htmlStr = serializeVNode(nodes[0]!);
    const headTags = headParts.join("\n");
    if (/<head[^>]*>/i.test(htmlStr)) {
      return `<!doctype html>\n${htmlStr.replace(/<head([^>]*)>/i, `<head$1>\n${headTags}\n`)}`;
    }
    return `<!doctype html>\n${htmlStr.replace(/<html([^>]*)>/i, `<html$1>\n<head>\n${headTags}\n</head>\n`)}`;
  }

  const bodyHtml = nodes.map(serializeVNode).join("\n");
  return `<!doctype html>\n<html>\n<head>\n${headParts.join("\n")}\n</head>\n<body>\n${bodyHtml}\n</body>\n</html>\n`;
}

export function lowerJsxSource(source: string, filePath: string, opts: JsxLowerOpts = {}): JsxLowerResult {
  const siteRoot = opts.siteRoot ?? dirname(resolve(filePath));
  const ev = new Evaluator(siteRoot);
  const mod = ev.loadSource(source, resolve(filePath));
  const nodes = renderEntryToVNodes(ev, mod, opts);
  const classes = new Set<string>();
  for (const n of nodes) collectClasses(n, classes);
  const tailwindCss = opts.tailwind === false ? "" : compileTailwindClasses(classes);
  const html = buildHtmlDocument(nodes, resolve(filePath), ev.cssFiles, tailwindCss);
  return {
    html,
    cssFiles: ev.cssFiles,
    tailwindUsed: tailwindCss.length > 0,
    components: mod.validated.components,
    warnings: ev.warnings,
  };
}

export function lowerJsxFile(filePath: string, opts: JsxLowerOpts = {}): JsxLowerResult {
  const abs = resolve(filePath);
  return lowerJsxSource(readFileSync(abs, "utf8"), abs, opts);
}
