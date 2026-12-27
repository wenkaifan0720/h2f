// Pure UI-JSX AST parser and static zero-logic validator.
// Enforces a strict declarative subset before any evaluation occurs:
// - Allows typed prop schemas, pure component functions, const data,
//   .map()/.filter() loops, pure conditionals, JSX/SVG elements, and callback slots.
// - Allows `const [x, setX] = useState(<literal>)` at the top of a component, whose
//   setters take plain values: a finite state machine the lowerer can enumerate.
// - Rejects every other React hook, effects, network/DOM APIs, mutations, loops,
//   classes, async/await, and arbitrary third-party packages.

import { parse, type ParseResult } from "@babel/parser";
import { FORBIDDEN_INTRINSIC_TAGS } from "./style.ts";

export type JsxValidationCode =
  | "SYNTAX_ERROR"
  | "FORBIDDEN_HOOK"
  | "FORBIDDEN_IMPORT"
  | "FORBIDDEN_GLOBAL"
  | "FORBIDDEN_MUTATION"
  | "FORBIDDEN_STATEMENT"
  | "FORBIDDEN_EXPRESSION"
  | "FORBIDDEN_ASYNC"
  | "FORBIDDEN_PROTOTYPE_ACCESS"
  | "FORBIDDEN_CALL";

export class JsxValidationError extends Error {
  readonly file: string;
  readonly line: number;
  readonly column: number;
  readonly code: JsxValidationCode;

  constructor(code: JsxValidationCode, message: string, file: string, line = 1, column = 1) {
    super(`${file}:${line}:${column}: [${code}] ${message}`);
    this.name = "JsxValidationError";
    this.code = code;
    this.file = file;
    this.line = line;
    this.column = column;
  }
}

/** What a declared prop holds, as far as its TypeScript annotation says. */
export type PropType = "string" | "number" | "boolean" | "array" | "object" | "node" | "callback";

export type CallbackParam = { name: string; type?: PropType };

export type ComponentDeclInfo = {
  name: string;
  exported: boolean;
  isDefault: boolean;
  callbackProps: string[];
  propNames: string[];
  defaults?: Record<string, string | number | boolean | null>;
  propTypes?: Record<string, PropType>;
  /** The values of a string-literal union prop (`tone: "info" | "warn"`). */
  variants?: Record<string, string[]>;
  callbackParams?: Record<string, CallbackParam[]>;
  source?: string;
};

export type ValidatedImport =
  | { kind: "css"; source: string }
  | { kind: "reexport"; source: string }
  | {
      kind: "module";
      source: string;
      defaultName?: string;
      namespaceName?: string;
      named: { imported: string; local: string }[];
    };

export type ValidateJsxOpts = {
  maxTypeVisits?: number;
  maxTypeDepth?: number;
};

export type ValidatedModule = {
  filePath: string;
  ast: ParseResult<any>;
  isBareJsx: boolean;
  /** Source-ordered runtime CSS and relative module imports. */
  imports: ValidatedImport[];
  cssImports: string[];
  moduleImports: {
    source: string;
    defaultName?: string;
    namespaceName?: string;
    named: { imported: string; local: string }[];
  }[];
  reactBindings: {
    fragmentAliases: string[];
    reactAliases: string[];
    useStateAliases: string[];
  };
  components: ComponentDeclInfo[];
  /** Whether a component of the module declares bounded state. */
  usesState: boolean;
  /** Number of type-graph nodes visited during memoized TypeScript prop classification. */
  typeVisits: number;
};

const FORBIDDEN_GLOBALS = new Set([
  "window",
  "document",
  "globalThis",
  "self",
  "fetch",
  "XMLHttpRequest",
  "WebSocket",
  "EventSource",
  "localStorage",
  "sessionStorage",
  "indexedDB",
  "navigator",
  "location",
  "history",
  "process",
  "Bun",
  "Deno",
  "require",
  "module",
  "exports",
  "eval",
  "Function",
  "setTimeout",
  "setInterval",
  "clearTimeout",
  "clearInterval",
  "requestAnimationFrame",
  "queueMicrotask",
  "console",
  "alert",
  "confirm",
  "prompt",
  "Reflect",
  "Proxy",
  "SharedArrayBuffer",
  "Atomics",
  "Worker",
]);

const FORBIDDEN_MEMBERS = new Set(["__proto__", "prototype", "constructor"]);

export const ALLOWED_PURE_METHODS = new Set([
  "map",
  "filter",
  "flatMap",
  "reduce",
  "reduceRight",
  "sort",
  "toSorted",
  "reverse",
  "toReversed",
  "fill",
  "flat",
  "slice",
  "join",
  "includes",
  "concat",
  "find",
  "findIndex",
  "findLast",
  "findLastIndex",
  "some",
  "every",
  "indexOf",
  "lastIndexOf",
  "at",
  "keys",
  "values",
  "entries",
  "trim",
  "trimStart",
  "trimEnd",
  "toUpperCase",
  "toLowerCase",
  "startsWith",
  "endsWith",
  "substring",
  "charAt",
  "charCodeAt",
  "split",
  "replace",
  "replaceAll",
  "padStart",
  "padEnd",
  "repeat",
  "toFixed",
  "toLocaleString",
  "toString",
  "format",
]);

export const ALLOWED_GLOBAL_FUNCTIONS = new Set([
  "Boolean",
  "String",
  "Number",
  "Array",
  "parseInt",
  "parseFloat",
  "isNaN",
  "isFinite",
]);

export const ALLOWED_GLOBAL_VALUES = new Set(["undefined", "Infinity", "NaN"]);

export const ALLOWED_NAMESPACE_METHODS: Record<string, Set<string>> = {
  Math: new Set([
    "min",
    "max",
    "round",
    "floor",
    "ceil",
    "abs",
    "trunc",
    "sin",
    "cos",
    "tan",
    "asin",
    "acos",
    "atan",
    "atan2",
    "sqrt",
    "cbrt",
    "pow",
    "log",
    "log10",
    "log2",
    "exp",
    "sign",
    "hypot",
  ]),
  Object: new Set(["keys", "values", "entries", "fromEntries"]),
  Array: new Set(["isArray", "from"]),
  Number: new Set(["isFinite", "isNaN", "isInteger", "parseInt", "parseFloat"]),
  Intl: new Set(["NumberFormat"]),
};

export const ALLOWED_NAMESPACE_CONSTANTS: Record<string, Record<string, number>> = {
  Math: {
    PI: Math.PI,
    E: Math.E,
    LN2: Math.LN2,
    LN10: Math.LN10,
    LOG2E: Math.LOG2E,
    LOG10E: Math.LOG10E,
    SQRT2: Math.SQRT2,
    SQRT1_2: Math.SQRT1_2,
  },
  Number: {
    MAX_SAFE_INTEGER: Number.MAX_SAFE_INTEGER,
    MIN_SAFE_INTEGER: Number.MIN_SAFE_INTEGER,
    EPSILON: Number.EPSILON,
    POSITIVE_INFINITY: Number.POSITIVE_INFINITY,
    NEGATIVE_INFINITY: Number.NEGATIVE_INFINITY,
    NaN: Number.NaN,
  },
};

const ALLOWED_UNARY_OPS = new Set(["!", "+", "-", "~", "typeof", "void"]);
const ALLOWED_BINARY_OPS = new Set([
  "+",
  "-",
  "*",
  "/",
  "%",
  "**",
  "===",
  "!==",
  "==",
  "!=",
  "<",
  "<=",
  ">",
  ">=",
  "in",
  "|",
  "&",
  "^",
  "<<",
  ">>",
  ">>>",
]);

const HOOK_RX = /^use[A-Z]/;
const EVENT_PROP_RX = /^on[A-Z]/;

function locOf(node: any): { line: number; column: number } {
  const start = node?.loc?.start;
  return { line: start?.line ?? 1, column: (start?.column ?? 0) + 1 };
}

function fail(file: string, node: any, code: JsxValidationCode, message: string): never {
  const { line, column } = locOf(node);
  throw new JsxValidationError(code, message, file, line, column);
}

function isRelativeImport(src: string): boolean {
  return src.startsWith("./") || src.startsWith("../");
}

function isCssImport(src: string): boolean {
  return /\.css$/i.test(src);
}

const SCALAR_NON_CALLBACK_TYPES = new Set([
  "TSStringKeyword",
  "TSNumberKeyword",
  "TSBooleanKeyword",
  "TSBigIntKeyword",
  "TSSymbolKeyword",
  "TSLiteralType",
  "TSArrayType",
  "TSTupleType",
  "TSTypeLiteral",
  "TSObjectKeyword",
]);

const KNOWN_NON_CALLBACK_TYPE_REFS = new Set([
  "ReactNode",
  "ReactElement",
  "Element",
  "CSSProperties",
  "Record",
  "Array",
  "ReadonlyArray",
  "Readonly",
  "Partial",
  "Required",
  "Pick",
  "Omit",
  "Date",
  "RegExp",
  "Map",
  "Set",
]);

function typeRefRightmostName(typeName: any): string {
  if (!typeName) return "";
  if (typeName.type === "Identifier") return typeName.name;
  if (typeName.type === "TSQualifiedName") return typeRefRightmostName(typeName.right);
  return "";
}

const DEFAULT_MAX_TYPE_VISITS = 4096;
const DEFAULT_MAX_TYPE_DEPTH = 64;

type TypeKind = "function" | "any" | "scalar" | "unknown";

type TypePropClassification = {
  callbacks: Set<string>;
  nonCallbacks: Set<string>;
  names: Set<string>;
  types: Map<string, any>;
};

const emptyClassification = (names = new Set<string>()): TypePropClassification => ({
  callbacks: new Set(),
  nonCallbacks: new Set(),
  names,
  types: new Map(),
});

const NODE_TYPE_REFS = new Set(["ReactNode", "ReactElement", "Element"]);
const ARRAY_TYPE_REFS = new Set(["Array", "ReadonlyArray"]);

/** O(V + E) memoized TypeScript type-alias and prop-summary resolver.
 *  Uses a single mutable in-progress Set for cycle detection (zero Set copies)
 *  and memoizes completed alias kinds and prop summaries per module while
 *  enforcing hard recursion-depth and total-visit budgets. */
class TypeResolver {
  readonly typeAliases = new Map<string, any>();
  readonly interfaces = new Map<string, any[]>();
  private readonly kindMemo = new Map<string, TypeKind>();
  private readonly kindVisiting = new Set<string>();
  private readonly propsMemo = new Map<string, TypePropClassification>();
  private readonly propsVisiting = new Set<string>();
  readonly maxVisits: number;
  readonly maxDepth: number;
  visits = 0;

  constructor(
    ast: any,
    private readonly filePath: string,
    opts?: ValidateJsxOpts,
  ) {
    this.maxVisits = opts?.maxTypeVisits ?? DEFAULT_MAX_TYPE_VISITS;
    this.maxDepth = opts?.maxTypeDepth ?? DEFAULT_MAX_TYPE_DEPTH;
    for (const stmt of ast.program.body ?? []) {
      const decl = stmt.type === "ExportNamedDeclaration" ? stmt.declaration : stmt;
      if (!decl || !decl.id?.name) continue;
      if (decl.type === "TSTypeAliasDeclaration") {
        this.typeAliases.set(decl.id.name, decl.typeAnnotation);
      } else if (decl.type === "TSInterfaceDeclaration") {
        const existing = this.interfaces.get(decl.id.name);
        const body = decl.body?.body ?? [];
        if (existing) existing.push(...body);
        else this.interfaces.set(decl.id.name, [...body]);
      }
    }
  }

  private tick(node?: any): void {
    if (++this.visits > this.maxVisits) {
      const { line, column } = locOf(node);
      throw new Error(`${this.filePath}:${line}:${column}: Pure UI-JSX type validation exceeded work limit (${this.maxVisits})`);
    }
  }

  private checkDepth(depth: number, node?: any): void {
    if (depth > this.maxDepth) {
      const { line, column } = locOf(node);
      throw new Error(`${this.filePath}:${line}:${column}: Pure UI-JSX type nesting exceeded depth limit (${this.maxDepth})`);
    }
  }

  /** Classifies a TypeScript type node into a key-independent kind so each
   *  named alias is resolved at most once across any union/DAG graph. */
  classifyTypeKind(tsNode: any, depth = 0): { kind: TypeKind; cyclic: boolean } {
    this.tick(tsNode);
    this.checkDepth(depth, tsNode);
    if (!tsNode) return { kind: "unknown", cyclic: false };

    switch (tsNode.type) {
      case "TSFunctionType":
        return { kind: "function", cyclic: false };
      case "TSAnyKeyword":
      case "TSUnknownKeyword":
        return { kind: "any", cyclic: false };
      case "TSParenthesizedType":
        return this.classifyTypeKind(tsNode.typeAnnotation, depth + 1);
      case "TSTypeReference": {
        const rightName = typeRefRightmostName(tsNode.typeName);
        if (rightName === "VoidCallback" || rightName === "Function" || /EventHandler$/.test(rightName)) {
          return { kind: "function", cyclic: false };
        }
        if (KNOWN_NON_CALLBACK_TYPE_REFS.has(rightName)) {
          return { kind: "scalar", cyclic: false };
        }
        if (tsNode.typeName?.type === "Identifier" && this.typeAliases.has(rightName)) {
          const cached = this.kindMemo.get(rightName);
          if (cached !== undefined) return { kind: cached, cyclic: false };
          if (this.kindVisiting.has(rightName)) return { kind: "unknown", cyclic: true };
          this.kindVisiting.add(rightName);
          let res: { kind: TypeKind; cyclic: boolean };
          try {
            res = this.classifyTypeKind(this.typeAliases.get(rightName), depth + 1);
          } finally {
            this.kindVisiting.delete(rightName);
          }
          if (!res.cyclic || res.kind === "function") {
            this.kindMemo.set(rightName, res.kind);
          }
          return res;
        }
        if (tsNode.typeName?.type === "Identifier" && this.interfaces.has(rightName)) {
          return { kind: "scalar", cyclic: false };
        }
        // Unrecognized/imported type references remain unknown so `onX` fallback applies.
        return { kind: "unknown", cyclic: false };
      }
      case "TSUnionType": {
        const types: any[] = tsNode.types ?? [];
        let sawNonNullish = false;
        let sawAny = false;
        let sawUnknown = false;
        let sawCyclic = false;
        for (const arm of types) {
          if (arm.type === "TSUndefinedKeyword" || arm.type === "TSNullKeyword" || arm.type === "TSVoidKeyword") {
            continue;
          }
          sawNonNullish = true;
          const r = this.classifyTypeKind(arm, depth + 1);
          if (r.kind === "function") return { kind: "function", cyclic: false };
          if (r.kind === "any") sawAny = true;
          else if (r.kind === "unknown") sawUnknown = true;
          if (r.cyclic) sawCyclic = true;
        }
        if (!sawNonNullish) return { kind: "unknown", cyclic: sawCyclic };
        if (sawAny) return { kind: "any", cyclic: sawCyclic };
        if (sawUnknown) return { kind: "unknown", cyclic: sawCyclic };
        return { kind: "scalar", cyclic: sawCyclic };
      }
      default:
        if (SCALAR_NON_CALLBACK_TYPES.has(tsNode.type)) {
          return { kind: "scalar", cyclic: false };
        }
        return { kind: "unknown", cyclic: false };
    }
  }

  classifyProp(key: string, tsNode: any, depth = 0): "callback" | "non-callback" | "unknown" {
    if (!tsNode) return "unknown";
    const { kind } = this.classifyTypeKind(tsNode, depth);
    if (kind === "function") return "callback";
    if (kind === "any") return EVENT_PROP_RX.test(key) ? "callback" : "non-callback";
    if (kind === "scalar") return "non-callback";
    return "unknown";
  }

  private collectMembers(members: any[], out: TypePropClassification, depth: number): void {
    for (const m of members) {
      if (m.type !== "TSPropertySignature") continue;
      const key = m.key?.type === "Identifier" ? m.key.name : m.key?.type === "StringLiteral" ? m.key.value : null;
      if (!key) continue;
      out.names.add(key);
      if (m.typeAnnotation?.typeAnnotation) out.types.set(key, m.typeAnnotation.typeAnnotation);
      const cls = this.classifyProp(key, m.typeAnnotation?.typeAnnotation, depth + 1);
      if (cls === "callback" || (cls === "unknown" && EVENT_PROP_RX.test(key))) {
        out.callbacks.add(key);
        out.nonCallbacks.delete(key);
      } else if (cls === "non-callback") {
        out.nonCallbacks.add(key);
        out.callbacks.delete(key);
      }
    }
  }

  private mergeSummary(src: TypePropClassification, dst: TypePropClassification): void {
    for (const k of src.names) dst.names.add(k);
    for (const [k, t] of src.types) dst.types.set(k, t);
    for (const k of src.callbacks) {
      dst.callbacks.add(k);
      dst.nonCallbacks.delete(k);
    }
    for (const k of src.nonCallbacks) {
      dst.nonCallbacks.add(k);
      dst.callbacks.delete(k);
    }
  }

  private resolveNamedProps(name: string, depth: number): { summary: TypePropClassification; cyclic: boolean } {
    this.tick();
    this.checkDepth(depth);
    const cached = this.propsMemo.get(name);
    if (cached) return { summary: cached, cyclic: false };
    if (this.propsVisiting.has(name)) {
      return { summary: emptyClassification(), cyclic: true };
    }
    this.propsVisiting.add(name);
    const out = emptyClassification();
    let cyclic = false;
    try {
      const ifaceMembers = this.interfaces.get(name);
      if (ifaceMembers) {
        this.collectMembers(ifaceMembers, out, depth + 1);
      }
      if (this.typeAliases.has(name)) {
        cyclic = this.inspectPropsNode(this.typeAliases.get(name), out, depth + 1);
      }
    } finally {
      this.propsVisiting.delete(name);
    }
    if (!cyclic) {
      this.propsMemo.set(name, out);
    }
    return { summary: out, cyclic };
  }

  /** The declared type behind aliases, parentheses and optional (`| undefined`) arms. */
  private resolveType(tsNode: any): any {
    const seen = new Set<string>();
    let t = tsNode;
    for (;;) {
      if (t?.type === "TSParenthesizedType") t = t.typeAnnotation;
      else if (t?.type === "TSTypeReference" && this.typeAliases.has(t.typeName?.name) && !seen.has(t.typeName.name)) {
        seen.add(t.typeName.name);
        t = this.typeAliases.get(t.typeName.name);
      } else if (t?.type === "TSUnionType") {
        const arms = t.types.filter((a: any) => !["TSUndefinedKeyword", "TSNullKeyword", "TSVoidKeyword"].includes(a.type));
        if (arms.length !== 1) return { ...t, types: arms };
        t = arms[0];
      } else return t;
    }
  }

  private readonly propTypeMemo = new Map<string, PropType | undefined>();

  /** The runtime kind of a declared prop, or undefined where the annotation does not settle it. */
  propType(tsNode: any): PropType | undefined {
    switch (tsNode?.type) {
      case "TSStringKeyword": return "string";
      case "TSNumberKeyword": return "number";
      case "TSBooleanKeyword": return "boolean";
      case "TSArrayType":
      case "TSTupleType": return "array";
      case "TSFunctionType": return "callback";
      case "TSTypeLiteral": return "object";
      case "TSParenthesizedType": return this.propType(tsNode.typeAnnotation);
      case "TSLiteralType": {
        const kind = tsNode.literal?.type;
        return kind === "StringLiteral" ? "string" : kind === "NumericLiteral" ? "number" : kind === "BooleanLiteral" ? "boolean" : undefined;
      }
      case "TSUnionType": {
        const arms = tsNode.types.filter((a: any) => !["TSUndefinedKeyword", "TSNullKeyword", "TSVoidKeyword"].includes(a.type));
        const kinds = new Set<PropType | undefined>(arms.map((arm: any) => this.propType(arm)));
        return kinds.size === 1 ? [...kinds][0] : undefined;
      }
      case "TSTypeReference": {
        const name = typeRefRightmostName(tsNode.typeName);
        const local = tsNode.typeName?.type === "Identifier";
        if (NODE_TYPE_REFS.has(name)) return "node";
        if (ARRAY_TYPE_REFS.has(name)) return "array";
        if (local && this.interfaces.has(name)) return "object";
        if (local && this.typeAliases.has(name)) {
          if (!this.propTypeMemo.has(name)) {
            // A cyclic alias settles nothing about itself.
            this.propTypeMemo.set(name, undefined);
            this.propTypeMemo.set(name, this.propType(this.typeAliases.get(name)));
          }
          return this.propTypeMemo.get(name);
        }
        return name === "VoidCallback" || name === "Function" || name.endsWith("EventHandler") ? "callback" : undefined;
      }
      default: return undefined;
    }
  }

  /** The members of a string-literal union, or null for any other type. */
  variantsOf(tsNode: any): string[] | null {
    const t = this.resolveType(tsNode);
    if (t?.type !== "TSUnionType") return null;
    const values = t.types.map((arm: any) => (arm.type === "TSLiteralType" && arm.literal?.type === "StringLiteral" ? arm.literal.value : null));
    return values.length > 1 && values.every((v: unknown) => typeof v === "string") ? values : null;
  }

  callbackParams(tsNode: any): CallbackParam[] | null {
    const t = this.resolveType(tsNode);
    if (t?.type !== "TSFunctionType") return null;
    return (t.params ?? t.parameters ?? []).map((p: any, i: number) => {
      const type = this.propType(p.typeAnnotation?.typeAnnotation);
      return { name: p.type === "Identifier" ? p.name : `arg${i}`, ...(type && { type }) };
    });
  }

  inspectPropsNode(t: any, out: TypePropClassification, depth = 0): boolean {
    this.tick(t);
    this.checkDepth(depth, t);
    if (!t) return false;
    if (t.type === "TSParenthesizedType") {
      return this.inspectPropsNode(t.typeAnnotation, out, depth + 1);
    }
    if (t.type === "TSTypeLiteral") {
      this.collectMembers(t.members ?? [], out, depth + 1);
      return false;
    }
    if (t.type === "TSIntersectionType") {
      let cyclic = false;
      for (const part of t.types ?? []) {
        if (this.inspectPropsNode(part, out, depth + 1)) cyclic = true;
      }
      return cyclic;
    }
    if (t.type === "TSTypeReference" && t.typeName?.type === "Identifier") {
      const name: string = t.typeName.name;
      if (this.interfaces.has(name) || this.typeAliases.has(name)) {
        const res = this.resolveNamedProps(name, depth + 1);
        this.mergeSummary(res.summary, out);
        return res.cyclic;
      }
    }
    return false;
  }
}

function hasNonFunctionDefault(patValue: any): boolean {
  if (patValue?.type !== "AssignmentPattern") return false;
  let right = patValue.right;
  while (
    right &&
    (right.type === "TSAsExpression" ||
      right.type === "TSSatisfiesExpression" ||
      right.type === "TSNonNullExpression" ||
      right.type === "TSTypeAssertion" ||
      right.type === "ParenthesizedExpression")
  ) {
    right = right.expression;
  }
  if (!right) return false;
  if (right.type === "ArrowFunctionExpression" || right.type === "FunctionExpression") return false;
  if (right.type === "NullLiteral") return false;
  if (right.type === "Identifier" && (right.name === "undefined" || EVENT_PROP_RX.test(right.name))) return false;
  return true;
}

function extractParamMetadata(param: any, typeResolver: TypeResolver): Omit<ComponentDeclInfo, "name" | "exported" | "isDefault" | "source"> {
  const propNames = new Set<string>();
  const summary = emptyClassification(propNames);
  const defaults: NonNullable<ComponentDeclInfo["defaults"]> = Object.create(null);

  if (!param) return { propNames: [], callbackProps: [] };
  const target = param.type === "AssignmentPattern" ? param.left : param;
  if (target.typeAnnotation?.typeAnnotation) {
    typeResolver.inspectPropsNode(target.typeAnnotation.typeAnnotation, summary);
  }
  if (target.type === "ObjectPattern") {
    for (const p of target.properties ?? []) {
      if (p.type === "ObjectProperty" && p.key?.type === "Identifier") {
        const k: string = p.key.name;
        propNames.add(k);
        // Only serialize static scalar defaults. Never execute a default
        // expression just to describe the component's interface.
        if (p.value.type === "AssignmentPattern") {
          const rhs = p.value.right;
          if (["StringLiteral", "NumericLiteral", "BooleanLiteral"].includes(rhs.type)) defaults[k] = rhs.value;
          if (rhs.type === "NullLiteral") defaults[k] = null;
        }
        if (hasNonFunctionDefault(p.value)) {
          summary.nonCallbacks.add(k);
          summary.callbacks.delete(k);
        } else if (!summary.nonCallbacks.has(k) && EVENT_PROP_RX.test(k)) {
          summary.callbacks.add(k);
        }
      }
    }
  }
  const propTypes: NonNullable<ComponentDeclInfo["propTypes"]> = Object.create(null);
  const variants: NonNullable<ComponentDeclInfo["variants"]> = Object.create(null);
  const callbackParams: NonNullable<ComponentDeclInfo["callbackParams"]> = Object.create(null);
  for (const [key, node] of summary.types) {
    const type = typeResolver.propType(node);
    if (type) propTypes[key] = type;
    const values = typeResolver.variantsOf(node);
    if (values) variants[key] = values;
    const params = summary.callbacks.has(key) ? typeResolver.callbackParams(node) : null;
    if (params?.length) callbackParams[key] = params;
  }
  return {
    propNames: [...propNames],
    callbackProps: [...summary.callbacks],
    ...(Object.keys(defaults).length && { defaults }),
    ...(Object.keys(propTypes).length && { propTypes }),
    ...(Object.keys(variants).length && { variants }),
    ...(Object.keys(callbackParams).length && { callbackParams }),
  };
}

/** The value of a `useState` initializer: a bool, an integer, a string or null written out. */
export function stateLiteral(raw: any): { value: string | number | boolean | null } | null {
  let node = raw;
  while (node && ["TSAsExpression", "TSSatisfiesExpression", "TSNonNullExpression", "TSTypeAssertion", "ParenthesizedExpression"].includes(node.type)) {
    node = node.expression;
  }
  switch (node?.type) {
    case "StringLiteral":
    case "BooleanLiteral": return { value: node.value };
    case "NullLiteral": return { value: null };
    case "NumericLiteral": return Number.isInteger(node.value) ? { value: node.value } : null;
    case "UnaryExpression": {
      const inner = node.operator === "-" ? stateLiteral(node.argument) : null;
      return typeof inner?.value === "number" ? { value: -inner.value } : null;
    }
    default: return null;
  }
}

function validatePattern(file: string, pat: any, validateExprFn: (node: any) => void): void {
  if (!pat) return;
  switch (pat.type) {
    case "Identifier":
      if (FORBIDDEN_GLOBALS.has(pat.name)) {
        fail(file, pat, "FORBIDDEN_GLOBAL", `cannot shadow forbidden global "${pat.name}"`);
      }
      return;
    case "AssignmentPattern":
      validatePattern(file, pat.left, validateExprFn);
      validateExprFn(pat.right);
      return;
    case "ObjectPattern":
      for (const prop of pat.properties ?? []) {
        if (prop.type === "RestElement") {
          validatePattern(file, prop.argument, validateExprFn);
        } else if (prop.type === "ObjectProperty") {
          if (prop.computed) validateExprFn(prop.key);
          validatePattern(file, prop.value, validateExprFn);
        }
      }
      return;
    case "ArrayPattern":
      for (const elem of pat.elements ?? []) {
        if (!elem) continue;
        if (elem.type === "RestElement") validatePattern(file, elem.argument, validateExprFn);
        else validatePattern(file, elem, validateExprFn);
      }
      return;
    case "RestElement":
      validatePattern(file, pat.argument, validateExprFn);
      return;
    default:
      fail(file, pat, "FORBIDDEN_EXPRESSION", `unsupported binding pattern "${pat.type}" in Pure UI-JSX`);
  }
}

export function parseAndValidateJsx(source: string, filePath: string, opts?: ValidateJsxOpts): ValidatedModule {
  let ast: ParseResult<any>;
  try {
    ast = parse(source, {
      sourceType: "module",
      plugins: ["jsx", "typescript"],
      errorRecovery: false,
    });
  } catch (err: any) {
    const line = err?.loc?.line ?? 1;
    const column = (err?.loc?.column ?? 0) + 1;
    throw new JsxValidationError("SYNTAX_ERROR", err?.message ?? String(err), filePath, line, column);
  }

  const imports: ValidatedImport[] = [];
  const cssImports: string[] = [];
  const moduleImports: ValidatedModule["moduleImports"] = [];
  const reactBindings: ValidatedModule["reactBindings"] = { fragmentAliases: [], reactAliases: [], useStateAliases: [] };
  const components: ComponentDeclInfo[] = [];
  const typeResolver = new TypeResolver(ast, filePath, opts);
  let usesState = false;

  const validatePureBody = (body: any, inCallbackSlot = false, isComponent = false): void => {
    if (!body) return;
    if (body.type !== "BlockStatement") {
      validateExpr(body, inCallbackSlot);
      return;
    }
    for (const stmt of body.body ?? []) {
      // State belongs to the component itself: never to a branch, a loop or a helper.
      if (isComponent && stmt.type === "VariableDeclaration" && stmt.kind === "const") {
        for (const d of stmt.declarations ?? []) {
          if (isUseStateCall(d.init)) validateStateDecl(d);
          else validateBlockStmt({ ...stmt, declarations: [d] }, inCallbackSlot);
        }
        continue;
      }
      validateBlockStmt(stmt, inCallbackSlot);
    }
  };

  const isUseStateCall = (init: any): boolean => {
    const callee = init?.type === "CallExpression" ? init.callee : null;
    if (callee?.type === "Identifier") return reactBindings.useStateAliases.includes(callee.name);
    return (
      callee?.type === "MemberExpression" &&
      !callee.computed &&
      callee.object?.type === "Identifier" &&
      reactBindings.reactAliases.includes(callee.object.name) &&
      callee.property?.name === "useState"
    );
  };

  const validateStateDecl = (d: any): void => {
    const names: any[] = d.id?.type === "ArrayPattern" ? d.id.elements : [];
    if (names.length < 1 || names.length > 2 || names.some((n) => n?.type !== "Identifier")) {
      fail(filePath, d, "FORBIDDEN_HOOK", `useState must be destructured as "const [value, setValue] = useState(...)" in Pure UI-JSX`);
    }
    for (const n of names) validatePattern(filePath, n, () => {});
    usesState = true;
    if (d.init.arguments?.length !== 1 || !stateLiteral(d.init.arguments[0])) {
      fail(filePath, d.init, "FORBIDDEN_HOOK", `useState needs one literal initial value (boolean, integer, string or null) in Pure UI-JSX`);
    }
  };

  const validateBlockStmt = (stmt: any, inCallbackSlot: boolean, inSwitch = false): void => {
    switch (stmt.type) {
      case "EmptyStatement":
        return;
      case "BlockStatement":
        for (const s of stmt.body ?? []) validateBlockStmt(s, inCallbackSlot, inSwitch);
        return;
      case "VariableDeclaration":
        if (stmt.kind !== "const") {
          fail(filePath, stmt, "FORBIDDEN_MUTATION", `Pure UI-JSX allows only "const" bindings (found "${stmt.kind}")`);
        }
        for (const d of stmt.declarations ?? []) {
          if (!d.init) fail(filePath, d, "FORBIDDEN_MUTATION", `"const" binding requires an initializer`);
          validatePattern(filePath, d.id, (e) => validateExpr(e, inCallbackSlot));
          validateExpr(d.init, inCallbackSlot);
        }
        return;
      case "ReturnStatement":
        if (stmt.argument) validateExpr(stmt.argument, inCallbackSlot);
        return;
      case "BreakStatement":
        if (inSwitch && !stmt.label) return;
        fail(filePath, stmt, "FORBIDDEN_STATEMENT", `statement "${stmt.type}" is not allowed outside switch in Pure UI-JSX`);
      case "IfStatement":
        validateExpr(stmt.test, inCallbackSlot);
        if (stmt.consequent.type === "BlockStatement") {
          for (const s of stmt.consequent.body ?? []) validateBlockStmt(s, inCallbackSlot, inSwitch);
        } else validateBlockStmt(stmt.consequent, inCallbackSlot, inSwitch);
        if (stmt.alternate) {
          if (stmt.alternate.type === "BlockStatement") {
            for (const s of stmt.alternate.body ?? []) validateBlockStmt(s, inCallbackSlot, inSwitch);
          } else validateBlockStmt(stmt.alternate, inCallbackSlot, inSwitch);
        }
        return;
      case "SwitchStatement":
        validateExpr(stmt.discriminant, inCallbackSlot);
        for (const c of stmt.cases ?? []) {
          if (c.test) validateExpr(c.test, inCallbackSlot);
          for (const s of c.consequent ?? []) validateBlockStmt(s, inCallbackSlot, true);
        }
        return;
      case "ExpressionStatement":
        // Inside an event callback stub like `onClick={() => onSelect?.(id)}`, allow a single callback invocation.
        if (inCallbackSlot) {
          validateExpr(stmt.expression, true);
          return;
        }
        fail(filePath, stmt, "FORBIDDEN_STATEMENT", `side-effect expression statement is not allowed in Pure UI-JSX`);
      default:
        fail(filePath, stmt, "FORBIDDEN_STATEMENT", `statement "${stmt.type}" is not allowed in Pure UI-JSX (zero-logic subset)`);
    }
  };

  const validateFunctionNode = (fn: any, inCallbackSlot = false, isComponent = false): void => {
    if (fn.async) fail(filePath, fn, "FORBIDDEN_ASYNC", `async functions are not allowed in Pure UI-JSX`);
    if (fn.generator) fail(filePath, fn, "FORBIDDEN_ASYNC", `generator functions are not allowed in Pure UI-JSX`);
    for (const p of fn.params ?? []) validatePattern(filePath, p, (e) => validateExpr(e, inCallbackSlot));
    validatePureBody(fn.body, inCallbackSlot, isComponent);
  };

  /** A top-level `const` initializer; a PascalCase arrow function is a component. */
  const validateTopLevelInit = (d: any): void => {
    const isComponent = d.id?.type === "Identifier" && /^[A-Z]/.test(d.id.name) && d.init?.type === "ArrowFunctionExpression";
    if (isComponent) validateFunctionNode(d.init, false, true);
    else validateExpr(d.init, false);
  };

  const validateExpr = (expr: any, inCallbackSlot = false): void => {
    if (!expr) return;
    switch (expr.type) {
      case "StringLiteral":
      case "NumericLiteral":
      case "BooleanLiteral":
      case "NullLiteral":
      case "JSXText":
      case "JSXEmptyExpression":
        return;
      case "Identifier":
        if (FORBIDDEN_GLOBALS.has(expr.name)) {
          fail(filePath, expr, "FORBIDDEN_GLOBAL", `access to "${expr.name}" is forbidden in Pure UI-JSX`);
        }
        if (HOOK_RX.test(expr.name)) {
          fail(filePath, expr, "FORBIDDEN_HOOK", `React hook "${expr.name}" is not allowed in Pure UI-JSX`);
        }
        return;
      case "TemplateLiteral":
        for (const e of expr.expressions ?? []) validateExpr(e, inCallbackSlot);
        return;
      case "ArrayExpression":
        for (const el of expr.elements ?? []) {
          if (!el) continue;
          if (el.type === "SpreadElement") validateExpr(el.argument, inCallbackSlot);
          else validateExpr(el, inCallbackSlot);
        }
        return;
      case "ObjectExpression":
        for (const prop of expr.properties ?? []) {
          if (prop.type === "SpreadElement") {
            validateExpr(prop.argument, inCallbackSlot);
          } else if (prop.type === "ObjectProperty") {
            if (prop.computed) validateExpr(prop.key, inCallbackSlot);
            else if (prop.key?.type === "Identifier" && FORBIDDEN_MEMBERS.has(prop.key.name)) {
              fail(filePath, prop.key, "FORBIDDEN_PROTOTYPE_ACCESS", `property "${prop.key.name}" is forbidden in Pure UI-JSX`);
            }
            validateExpr(prop.value, inCallbackSlot);
          } else {
            fail(filePath, prop, "FORBIDDEN_EXPRESSION", `object method/accessor "${prop.type}" is not allowed in Pure UI-JSX`);
          }
        }
        return;
      case "MemberExpression":
      case "OptionalMemberExpression":
        validateExpr(expr.object, inCallbackSlot);
        if (expr.computed) {
          validateExpr(expr.property, inCallbackSlot);
        } else if (expr.property?.type === "Identifier" && FORBIDDEN_MEMBERS.has(expr.property.name)) {
          fail(filePath, expr.property, "FORBIDDEN_PROTOTYPE_ACCESS", `accessing ".${expr.property.name}" is forbidden in Pure UI-JSX`);
        }
        return;
      case "UnaryExpression":
        if (expr.operator === "delete") {
          fail(filePath, expr, "FORBIDDEN_MUTATION", `"delete" operator is not allowed in Pure UI-JSX`);
        }
        if (!ALLOWED_UNARY_OPS.has(expr.operator)) {
          fail(filePath, expr, "FORBIDDEN_EXPRESSION", `unary operator "${expr.operator}" is not allowed in Pure UI-JSX`);
        }
        validateExpr(expr.argument, inCallbackSlot);
        return;
      case "BinaryExpression":
        if (!ALLOWED_BINARY_OPS.has(expr.operator)) {
          fail(filePath, expr, "FORBIDDEN_EXPRESSION", `binary operator "${expr.operator}" is not allowed in Pure UI-JSX`);
        }
        validateExpr(expr.left, inCallbackSlot);
        validateExpr(expr.right, inCallbackSlot);
        return;
      case "LogicalExpression":
        validateExpr(expr.left, inCallbackSlot);
        validateExpr(expr.right, inCallbackSlot);
        return;
      case "ConditionalExpression":
        validateExpr(expr.test, inCallbackSlot);
        validateExpr(expr.consequent, inCallbackSlot);
        validateExpr(expr.alternate, inCallbackSlot);
        return;
      case "ArrowFunctionExpression":
        validateFunctionNode(expr, inCallbackSlot);
        return;
      case "CallExpression":
      case "OptionalCallExpression": {
        const callee = expr.callee;
        if (callee.type === "Import") {
          fail(filePath, expr, "FORBIDDEN_IMPORT", `dynamic import() is not allowed in Pure UI-JSX`);
        }
        if (callee.type === "Identifier") {
          if (HOOK_RX.test(callee.name)) {
            fail(filePath, callee, "FORBIDDEN_HOOK", `React hook "${callee.name}()" is not allowed in Pure UI-JSX`);
          }
          if (FORBIDDEN_GLOBALS.has(callee.name)) {
            fail(filePath, callee, "FORBIDDEN_GLOBAL", `calling "${callee.name}()" is forbidden in Pure UI-JSX`);
          }
        } else if (callee.type === "MemberExpression" || callee.type === "OptionalMemberExpression") {
          if (callee.object?.type === "Identifier" && FORBIDDEN_GLOBALS.has(callee.object.name)) {
            fail(filePath, callee, "FORBIDDEN_GLOBAL", `calling "${callee.object.name}.*()" is forbidden in Pure UI-JSX`);
          }
          const staticMethod =
            !callee.computed && callee.property?.type === "Identifier"
              ? callee.property.name
              : callee.computed && callee.property?.type === "StringLiteral"
                ? callee.property.value
                : null;
          if (staticMethod !== null) {
            const method = staticMethod;
            if (FORBIDDEN_MEMBERS.has(method)) {
              fail(filePath, callee.property, "FORBIDDEN_PROTOTYPE_ACCESS", `calling ".${method}()" is forbidden in Pure UI-JSX`);
            }
            if (HOOK_RX.test(method)) {
              fail(filePath, callee.property, "FORBIDDEN_HOOK", `React hook "${method}()" is not allowed in Pure UI-JSX`);
            }
            const ns = callee.object?.type === "Identifier" ? ALLOWED_NAMESPACE_METHODS[callee.object.name] : undefined;
            if (ns) {
              if (!ns.has(method)) {
                fail(filePath, callee.property, "FORBIDDEN_CALL", `method "${callee.object.name}.${method}()" is not in the Pure UI-JSX allowlist`);
              }
            } else if (!ALLOWED_PURE_METHODS.has(method) && !inCallbackSlot) {
              // Allow calling a member on a namespace import (e.g. Components.Card) only if PascalCase or pure method
              if (!/^[A-Z]/.test(method)) {
                fail(filePath, callee.property, "FORBIDDEN_CALL", `method ".${method}()" is not in the Pure UI-JSX allowlist`);
              }
            }
          } else if (callee.computed && !inCallbackSlot) {
            fail(filePath, callee.property, "FORBIDDEN_CALL", `dynamic computed method calls are not allowed in Pure UI-JSX`);
          }
          validateExpr(callee.object, inCallbackSlot);
          if (callee.computed) validateExpr(callee.property, inCallbackSlot);
        } else {
          validateExpr(callee, inCallbackSlot);
        }
        for (const arg of expr.arguments ?? []) {
          if (arg.type === "SpreadElement") validateExpr(arg.argument, inCallbackSlot);
          else validateExpr(arg, inCallbackSlot);
        }
        return;
      }
      case "JSXElement": {
        const openingName = expr.openingElement?.name;
        const isIntrinsic =
          (openingName?.type === "JSXIdentifier" && !/^[A-Z]/.test(openingName.name)) ||
          openingName?.type === "JSXNamespacedName";
        if (openingName?.type === "JSXIdentifier" && !/^[A-Z]/.test(openingName.name)) {
          if (FORBIDDEN_INTRINSIC_TAGS.has(openingName.name.toLowerCase())) {
            fail(filePath, openingName, "FORBIDDEN_EXPRESSION", `active HTML element <${openingName.name}> is not allowed in Pure UI-JSX`);
          }
        }
        for (const attr of expr.openingElement?.attributes ?? []) {
          if (attr.type === "JSXSpreadAttribute") {
            validateExpr(attr.argument, false);
          } else if (attr.type === "JSXAttribute") {
            const attrName =
              attr.name?.type === "JSXIdentifier"
                ? attr.name.name
                : attr.name?.type === "JSXNamespacedName"
                  ? `${attr.name.namespace.name}:${attr.name.name.name}`
                  : "";
            if (attrName === "dangerouslySetInnerHTML") {
              fail(filePath, attr, "FORBIDDEN_EXPRESSION", `"dangerouslySetInnerHTML" is not allowed in Pure UI-JSX`);
            }
            const isEventProp = EVENT_PROP_RX.test(attrName);
            if (isIntrinsic && !isEventProp && /^on[a-z]/i.test(attrName)) {
              fail(filePath, attr, "FORBIDDEN_EXPRESSION", `raw HTML event attribute "${attrName}" is not allowed in Pure UI-JSX`);
            }
            if (!attr.value || attr.value.type === "StringLiteral") {
              if (isIntrinsic && isEventProp && attr.value?.type === "StringLiteral") {
                fail(filePath, attr, "FORBIDDEN_EXPRESSION", `event prop "${attrName}" cannot be a raw string in Pure UI-JSX`);
              }
            } else if (attr.value.type === "JSXExpressionContainer") {
              validateExpr(attr.value.expression, isEventProp);
            } else if (attr.value.type === "JSXElement" || attr.value.type === "JSXFragment") {
              validateExpr(attr.value, false);
            } else {
              fail(filePath, attr.value, "FORBIDDEN_EXPRESSION", `unsupported JSX attribute value "${attr.value.type}" in Pure UI-JSX`);
            }
          } else {
            fail(filePath, attr, "FORBIDDEN_EXPRESSION", `unsupported JSX attribute node "${attr.type}" in Pure UI-JSX`);
          }
        }
        for (const child of expr.children ?? []) {
          if (child.type === "JSXText") continue;
          else if (child.type === "JSXExpressionContainer") validateExpr(child.expression, false);
          else if (child.type === "JSXSpreadChild") validateExpr(child.expression, false);
          else if (child.type === "JSXElement" || child.type === "JSXFragment") validateExpr(child, false);
          else fail(filePath, child, "FORBIDDEN_EXPRESSION", `unsupported JSX child node "${child.type}" in Pure UI-JSX`);
        }
        return;
      }
      case "JSXFragment":
        for (const child of expr.children ?? []) {
          if (child.type === "JSXText") continue;
          else if (child.type === "JSXExpressionContainer") validateExpr(child.expression, false);
          else if (child.type === "JSXSpreadChild") validateExpr(child.expression, false);
          else if (child.type === "JSXElement" || child.type === "JSXFragment") validateExpr(child, false);
          else fail(filePath, child, "FORBIDDEN_EXPRESSION", `unsupported JSX child node "${child.type}" in Pure UI-JSX`);
        }
        return;
      case "NewExpression": {
        const callee = expr.callee;
        const isIntlNumberFormat =
          callee?.type === "MemberExpression" &&
          !callee.computed &&
          callee.object?.type === "Identifier" &&
          callee.object.name === "Intl" &&
          callee.property?.type === "Identifier" &&
          callee.property.name === "NumberFormat";
        const isArrayCtor = callee?.type === "Identifier" && callee.name === "Array";
        if (!isIntlNumberFormat && !isArrayCtor) {
          fail(filePath, expr, "FORBIDDEN_EXPRESSION", `expression "NewExpression" is only allowed for Intl.NumberFormat and Array in Pure UI-JSX`);
        }
        for (const arg of expr.arguments ?? []) {
          if (arg.type === "SpreadElement") validateExpr(arg.argument, inCallbackSlot);
          else validateExpr(arg, inCallbackSlot);
        }
        return;
      }
      case "TSAsExpression":
      case "TSSatisfiesExpression":
      case "TSNonNullExpression":
      case "TSTypeAssertion":
      case "ParenthesizedExpression":
        validateExpr(expr.expression, inCallbackSlot);
        return;
      case "AssignmentExpression":
      case "UpdateExpression":
        fail(filePath, expr, "FORBIDDEN_MUTATION", `mutation ("${expr.operator}") is not allowed in Pure UI-JSX`);
      case "AwaitExpression":
      case "YieldExpression":
        fail(filePath, expr, "FORBIDDEN_ASYNC", `"${expr.type}" is not allowed in Pure UI-JSX`);
      default:
        fail(filePath, expr, "FORBIDDEN_EXPRESSION", `expression "${expr.type}" is not allowed in Pure UI-JSX`);
    }
  };

  const registerComponent = (name: string, fnNode: any, exported: boolean, isDefault: boolean) => {
    const meta = extractParamMetadata(fnNode.params?.[0], typeResolver);
    components.push({
      name,
      exported,
      isDefault,
      ...meta,
    });
  };

  const body = ast.program.body ?? [];
  const nonEmpty = body.filter((s: any) => s.type !== "EmptyStatement");
  if (
    nonEmpty.length === 1 &&
    nonEmpty[0].type === "ExpressionStatement" &&
    (nonEmpty[0].expression.type === "JSXElement" || nonEmpty[0].expression.type === "JSXFragment")
  ) {
    validateExpr(nonEmpty[0].expression, false);
    return {
      filePath,
      ast,
      isBareJsx: true,
      imports,
      cssImports,
      moduleImports,
      reactBindings,
      components,
      usesState,
      typeVisits: typeResolver.visits,
    };
  }

  for (const stmt of body) {
    switch (stmt.type) {
      case "EmptyStatement":
      case "TSTypeAliasDeclaration":
      case "TSInterfaceDeclaration":
        break;
      case "ImportDeclaration": {
        if (stmt.importKind === "type") break;
        const src: string = stmt.source?.value ?? "";
        const rawSpecs: any[] = stmt.specifiers ?? [];
        // Skip imports where every specifier is type-only (`import { type Foo } from "./bar"`).
        if (rawSpecs.length > 0 && rawSpecs.every((s) => s.importKind === "type")) {
          break;
        }
        if (src === "react" || src === "react/jsx-runtime") {
          for (const spec of rawSpecs) {
            if (spec.importKind === "type") continue;
            if (spec.type === "ImportDefaultSpecifier" || spec.type === "ImportNamespaceSpecifier") {
              if (spec.local?.name) reactBindings.reactAliases.push(spec.local.name);
              continue;
            }
            if (spec.type === "ImportSpecifier") {
              const imported = spec.imported?.name ?? spec.imported?.value ?? "";
              if (imported === "Fragment") {
                if (spec.local?.name) reactBindings.fragmentAliases.push(spec.local.name);
                continue;
              }
              if (imported === "useState") {
                if (spec.local?.name) reactBindings.useStateAliases.push(spec.local.name);
                continue;
              }
              if (HOOK_RX.test(imported)) {
                fail(filePath, spec, "FORBIDDEN_HOOK", `React hook "${imported}" cannot be imported in Pure UI-JSX`);
              }
              fail(filePath, spec, "FORBIDDEN_IMPORT", `React runtime export "${imported}" is not allowed in Pure UI-JSX`);
            }
          }
          break;
        }
        if (!isRelativeImport(src)) {
          fail(filePath, stmt.source, "FORBIDDEN_IMPORT", `external package import "${src}" is not allowed in Pure UI-JSX (only local relative modules and CSS files are permitted)`);
        }
        if (isCssImport(src)) {
          cssImports.push(src);
          imports.push({ kind: "css", source: src });
          break;
        }
        const entry: ValidatedModule["moduleImports"][number] = { source: src, named: [] };
        for (const spec of rawSpecs) {
          if (spec.importKind === "type") continue;
          if (spec.type === "ImportDefaultSpecifier") entry.defaultName = spec.local.name;
          else if (spec.type === "ImportNamespaceSpecifier") entry.namespaceName = spec.local.name;
          else if (spec.type === "ImportSpecifier") {
            entry.named.push({ imported: spec.imported?.name ?? spec.imported?.value ?? "", local: spec.local.name });
          }
        }
        moduleImports.push(entry);
        imports.push({ kind: "module", ...entry });
        break;
      }
      case "VariableDeclaration":
        if (stmt.kind !== "const") {
          fail(filePath, stmt, "FORBIDDEN_MUTATION", `Pure UI-JSX allows only "const" declarations (found "${stmt.kind}")`);
        }
        for (const d of stmt.declarations ?? []) {
          if (!d.init) fail(filePath, d, "FORBIDDEN_MUTATION", `"const" declaration requires an initializer`);
          validatePattern(filePath, d.id, (e) => validateExpr(e, false));
          validateTopLevelInit(d);
          if (d.id?.type === "Identifier" && /^[A-Z]/.test(d.id.name) && d.init?.type === "ArrowFunctionExpression") {
            registerComponent(d.id.name, d.init, false, false);
          }
        }
        break;
      case "FunctionDeclaration":
        validateFunctionNode(stmt, false, /^[A-Z]/.test(stmt.id?.name ?? ""));
        if (stmt.id?.name && /^[A-Z]/.test(stmt.id.name)) {
          registerComponent(stmt.id.name, stmt, false, false);
        }
        break;
      case "ExportNamedDeclaration": {
        if (stmt.exportKind === "type") break;
        const specs: any[] = stmt.specifiers ?? [];
        if (stmt.source) {
          if (specs.length > 0 && specs.every((s) => s.exportKind === "type")) break;
          const src: string = stmt.source.value ?? "";
          if (!isRelativeImport(src)) {
            fail(filePath, stmt.source, "FORBIDDEN_IMPORT", `re-exporting from external package "${src}" is not allowed in Pure UI-JSX`);
          }
          if (!isCssImport(src)) {
            imports.push({ kind: "reexport", source: src });
          }
          break;
        }
        const decl = stmt.declaration;
        if (!decl) {
          for (const spec of specs) {
            if (spec.exportKind === "type" || spec.type !== "ExportSpecifier") continue;
            const localName: string = spec.local?.name ?? "";
            const exportedName: string = spec.exported?.name ?? spec.exported?.value ?? "";
            if (FORBIDDEN_GLOBALS.has(localName)) {
              fail(filePath, spec, "FORBIDDEN_GLOBAL", `cannot export forbidden global "${localName}"`);
            }
            if (HOOK_RX.test(localName)) {
              fail(filePath, spec, "FORBIDDEN_HOOK", `React hook "${localName}" cannot be exported in Pure UI-JSX`);
            }
            for (const c of components) {
              if (c.name === localName) {
                c.exported = true;
                if (exportedName === "default") c.isDefault = true;
              }
            }
          }
          break;
        }
        if (decl.type === "TSTypeAliasDeclaration" || decl.type === "TSInterfaceDeclaration") break;
        if (decl.type === "FunctionDeclaration") {
          validateFunctionNode(decl, false, /^[A-Z]/.test(decl.id?.name ?? ""));
          if (decl.id?.name && /^[A-Z]/.test(decl.id.name)) {
            registerComponent(decl.id.name, decl, true, false);
          }
        } else if (decl.type === "VariableDeclaration") {
          if (decl.kind !== "const") {
            fail(filePath, decl, "FORBIDDEN_MUTATION", `Pure UI-JSX allows only "const" declarations`);
          }
          for (const d of decl.declarations ?? []) {
            if (!d.init) fail(filePath, d, "FORBIDDEN_MUTATION", `"const" declaration requires an initializer`);
            validatePattern(filePath, d.id, (e) => validateExpr(e, false));
            validateTopLevelInit(d);
            if (d.id?.type === "Identifier" && /^[A-Z]/.test(d.id.name) && d.init?.type === "ArrowFunctionExpression") {
              registerComponent(d.id.name, d.init, true, false);
            }
          }
        } else {
          fail(filePath, decl, "FORBIDDEN_STATEMENT", `exported declaration "${decl.type}" is not allowed in Pure UI-JSX`);
        }
        break;
      }
      case "ExportAllDeclaration": {
        if (stmt.exportKind === "type") break;
        const src: string = stmt.source?.value ?? "";
        if (!isRelativeImport(src)) {
          fail(filePath, stmt.source, "FORBIDDEN_IMPORT", `re-exporting from external package "${src}" is not allowed in Pure UI-JSX`);
        }
        if (!isCssImport(src)) {
          imports.push({ kind: "reexport", source: src });
        }
        break;
      }
      case "ExportDefaultDeclaration": {
        const decl = stmt.declaration;
        if (decl.type === "FunctionDeclaration") {
          validateFunctionNode(decl, false, true);
          registerComponent(decl.id?.name || "DefaultScreen", decl, true, true);
        } else if (decl.type === "ArrowFunctionExpression") {
          validateFunctionNode(decl, false, true);
          registerComponent("DefaultScreen", decl, true, true);
        } else if (decl.type === "Identifier" || decl.type === "JSXElement" || decl.type === "JSXFragment") {
          validateExpr(decl, false);
        } else {
          fail(filePath, decl, "FORBIDDEN_STATEMENT", `default export "${decl.type}" is not allowed in Pure UI-JSX`);
        }
        break;
      }
      default:
        fail(filePath, stmt, "FORBIDDEN_STATEMENT", `top-level statement "${stmt.type}" is not allowed in Pure UI-JSX`);
    }
  }

  return {
    filePath,
    ast,
    isBareJsx: false,
    imports,
    cssImports,
    moduleImports,
    reactBindings,
    components,
    usesState,
    typeVisits: typeResolver.visits,
  };
}

/** Extracts runtime relative module specifiers (imports and re-exports) from any
 *  JS/TS/JSX/TSX module using Babel's real parser so comments, strings, and
 *  type-only imports/exports are never misclassified as runtime dependencies. */
export function extractRuntimeRelativeImports(source: string, filePath: string): string[] {
  let ast: ParseResult<any>;
  try {
    ast = parse(source, {
      sourceType: "module",
      plugins: ["jsx", "typescript"],
      errorRecovery: false,
    });
  } catch (err: any) {
    const line = err?.loc?.line ?? 1;
    const column = (err?.loc?.column ?? 0) + 1;
    throw new JsxValidationError("SYNTAX_ERROR", err?.message ?? String(err), filePath, line, column);
  }
  const deps: string[] = [];
  for (const stmt of ast.program.body ?? []) {
    if (stmt.type === "ImportDeclaration") {
      if (stmt.importKind === "type") continue;
      const specs: any[] = stmt.specifiers ?? [];
      if (specs.length > 0 && specs.every((s) => s.importKind === "type")) continue;
      const src: string = stmt.source?.value ?? "";
      if (isRelativeImport(src) && !isCssImport(src)) deps.push(src);
    } else if (stmt.type === "ExportNamedDeclaration" && stmt.source) {
      if (stmt.exportKind === "type") continue;
      const specs: any[] = stmt.specifiers ?? [];
      if (specs.length > 0 && specs.every((s) => s.exportKind === "type")) continue;
      const src: string = stmt.source.value ?? "";
      if (isRelativeImport(src) && !isCssImport(src)) deps.push(src);
    } else if (stmt.type === "ExportAllDeclaration" && stmt.source) {
      if (stmt.exportKind === "type") continue;
      const src: string = stmt.source.value ?? "";
      if (isRelativeImport(src) && !isCssImport(src)) deps.push(src);
    }
  }
  return deps;
}
