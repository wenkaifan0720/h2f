// Pure UI-JSX AST parser and static zero-logic validator.
// Enforces a strict declarative subset before any evaluation occurs:
// - Allows typed prop schemas, pure component functions, const data,
//   .map()/.filter() loops, pure conditionals, JSX/SVG elements, and callback slots.
// - Rejects React hooks, state, effects, network/DOM APIs, mutations, loops,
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

export type ComponentDeclInfo = {
  name: string;
  exported: boolean;
  isDefault: boolean;
  callbackProps: string[];
  propNames: string[];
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
  };
  components: ComponentDeclInfo[];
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
  "slice",
  "join",
  "includes",
  "concat",
  "find",
  "some",
  "every",
  "indexOf",
  "at",
  "trim",
  "toUpperCase",
  "toLowerCase",
  "startsWith",
  "endsWith",
  "split",
  "replace",
  "replaceAll",
  "padStart",
  "padEnd",
  "repeat",
  "toFixed",
  "toString",
]);

export const ALLOWED_GLOBAL_FUNCTIONS = new Set(["Boolean", "String", "Number", "parseInt", "parseFloat"]);

export const ALLOWED_NAMESPACE_METHODS: Record<string, Set<string>> = {
  Math: new Set(["min", "max", "round", "floor", "ceil", "abs", "trunc"]),
  Object: new Set(["keys", "values", "entries"]),
  Array: new Set(["isArray"]),
};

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

function isFunctionTypeAnnotation(
  tsNode: any,
  typeAliases: Map<string, any>,
  visited = new Set<string>(),
): boolean {
  if (!tsNode) return false;
  switch (tsNode.type) {
    case "TSFunctionType":
      return true;
    case "TSTypeReference": {
      const rightName = typeRefRightmostName(tsNode.typeName);
      if (rightName === "VoidCallback" || rightName === "Function" || /EventHandler$/.test(rightName)) {
        return true;
      }
      if (tsNode.typeName?.type === "Identifier" && typeAliases.has(rightName) && !visited.has(rightName)) {
        const nextVisited = new Set(visited);
        nextVisited.add(rightName);
        return isFunctionTypeAnnotation(typeAliases.get(rightName), typeAliases, nextVisited);
      }
      return false;
    }
    case "TSUnionType":
      return (tsNode.types ?? []).some((t: any) => isFunctionTypeAnnotation(t, typeAliases, visited));
    case "TSParenthesizedType":
      return isFunctionTypeAnnotation(tsNode.typeAnnotation, typeAliases, visited);
    default:
      return false;
  }
}

type TypePropClassification = {
  callbacks: Set<string>;
  nonCallbacks: Set<string>;
};

function isCallbackOrAnyType(
  key: string,
  tsNode: any,
  typeAliases: Map<string, any>,
  visited = new Set<string>(),
): "callback" | "non-callback" | "unknown" {
  if (!tsNode) return "unknown";
  if (isFunctionTypeAnnotation(tsNode, typeAliases, visited)) return "callback";
  if (tsNode.type === "TSAnyKeyword" || tsNode.type === "TSUnknownKeyword") {
    return EVENT_PROP_RX.test(key) ? "callback" : "non-callback";
  }
  if (tsNode.type === "TSParenthesizedType") {
    return isCallbackOrAnyType(key, tsNode.typeAnnotation, typeAliases, visited);
  }
  if (SCALAR_NON_CALLBACK_TYPES.has(tsNode.type)) {
    return "non-callback";
  }
  if (tsNode.type === "TSTypeReference") {
    const rightName = typeRefRightmostName(tsNode.typeName);
    if (KNOWN_NON_CALLBACK_TYPE_REFS.has(rightName)) return "non-callback";
    if (tsNode.typeName?.type === "Identifier" && typeAliases.has(rightName)) {
      if (visited.has(rightName)) return "unknown";
      const nextVisited = new Set(visited);
      nextVisited.add(rightName);
      return isCallbackOrAnyType(key, typeAliases.get(rightName), typeAliases, nextVisited);
    }
    // Preserve unrecognized/imported type references as unknown so the `onX`
    // naming fallback continues to work for external handler aliases.
    return "unknown";
  }
  if (tsNode.type === "TSUnionType") {
    const types: any[] = tsNode.types ?? [];
    let sawNonNullish = false;
    let sawUnknown = false;
    for (const arm of types) {
      if (arm.type === "TSUndefinedKeyword" || arm.type === "TSNullKeyword" || arm.type === "TSVoidKeyword") {
        continue;
      }
      sawNonNullish = true;
      const cls = isCallbackOrAnyType(key, arm, typeAliases, visited);
      if (cls === "callback") return "callback";
      if (cls === "unknown") sawUnknown = true;
    }
    if (!sawNonNullish || sawUnknown) return "unknown";
    return "non-callback";
  }
  return "unknown";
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

function collectTypeCallbackProps(ast: any): {
  byTypeName: Map<string, TypePropClassification>;
  typeAliases: Map<string, any>;
} {
  const typeAliases = new Map<string, any>();
  for (const stmt of ast.program.body) {
    const decl = stmt.type === "ExportNamedDeclaration" ? stmt.declaration : stmt;
    if (decl?.type === "TSTypeAliasDeclaration" && decl.id?.name) {
      typeAliases.set(decl.id.name, decl.typeAnnotation);
    }
  }

  const byTypeName = new Map<string, TypePropClassification>();
  const getOrCreate = (name: string): TypePropClassification => {
    let entry = byTypeName.get(name);
    if (!entry) {
      entry = { callbacks: new Set(), nonCallbacks: new Set() };
      byTypeName.set(name, entry);
    }
    return entry;
  };
  const collectMembers = (members: any[], out: TypePropClassification) => {
    for (const m of members) {
      if (m.type !== "TSPropertySignature") continue;
      const key = m.key?.type === "Identifier" ? m.key.name : m.key?.type === "StringLiteral" ? m.key.value : null;
      if (!key) continue;
      const cls = isCallbackOrAnyType(key, m.typeAnnotation?.typeAnnotation, typeAliases);
      if (cls === "callback" || (cls === "unknown" && EVENT_PROP_RX.test(key))) {
        out.callbacks.add(key);
        out.nonCallbacks.delete(key);
      } else if (cls === "non-callback") {
        out.nonCallbacks.add(key);
        out.callbacks.delete(key);
      }
    }
  };
  const inspectType = (t: any, out: TypePropClassification, visited = new Set<string>()) => {
    if (!t) return;
    if (t.type === "TSTypeLiteral") collectMembers(t.members ?? [], out);
    else if (t.type === "TSIntersectionType") for (const part of t.types ?? []) inspectType(part, out, visited);
    else if (t.type === "TSTypeReference" && t.typeName?.type === "Identifier") {
      const name = t.typeName.name;
      const known = byTypeName.get(name);
      if (known) {
        for (const k of known.callbacks) out.callbacks.add(k);
        for (const k of known.nonCallbacks) out.nonCallbacks.add(k);
      } else if (typeAliases.has(name) && !visited.has(name)) {
        const nextVisited = new Set(visited);
        nextVisited.add(name);
        inspectType(typeAliases.get(name), out, nextVisited);
      }
    }
  };
  for (const stmt of ast.program.body) {
    const decl = stmt.type === "ExportNamedDeclaration" ? stmt.declaration : stmt;
    if (!decl) continue;
    if (decl.type === "TSInterfaceDeclaration" && decl.id?.name) {
      collectMembers(decl.body?.body ?? [], getOrCreate(decl.id.name));
    } else if (decl.type === "TSTypeAliasDeclaration" && decl.id?.name) {
      inspectType(decl.typeAnnotation, getOrCreate(decl.id.name));
    }
  }
  return { byTypeName, typeAliases };
}

function extractParamMetadata(
  param: any,
  typeInfo: { byTypeName: Map<string, TypePropClassification>; typeAliases: Map<string, any> },
): { propNames: string[]; callbackProps: string[] } {
  const { byTypeName: typeCallbacks, typeAliases } = typeInfo;
  const propNames = new Set<string>();
  const callbackProps = new Set<string>();
  const nonCallbacks = new Set<string>();
  const inspectAnnotation = (ann: any) => {
    const t = ann?.typeAnnotation;
    if (!t) return;
    if (t.type === "TSTypeReference" && t.typeName?.type === "Identifier") {
      const info = typeCallbacks.get(t.typeName.name);
      if (info) {
        for (const cb of info.callbacks) callbackProps.add(cb);
        for (const nc of info.nonCallbacks) nonCallbacks.add(nc);
      }
    } else if (t.type === "TSTypeLiteral") {
      for (const m of t.members ?? []) {
        if (m.type !== "TSPropertySignature") continue;
        const k = m.key?.type === "Identifier" ? m.key.name : null;
        if (!k) continue;
        propNames.add(k);
        const cls = isCallbackOrAnyType(k, m.typeAnnotation?.typeAnnotation, typeAliases);
        if (cls === "callback" || (cls === "unknown" && EVENT_PROP_RX.test(k))) {
          callbackProps.add(k);
          nonCallbacks.delete(k);
        } else if (cls === "non-callback") {
          nonCallbacks.add(k);
          callbackProps.delete(k);
        }
      }
    } else if (t.type === "TSIntersectionType") {
      for (const part of t.types ?? []) inspectAnnotation({ typeAnnotation: part });
    }
  };

  if (!param) return { propNames: [], callbackProps: [] };
  const target = param.type === "AssignmentPattern" ? param.left : param;
  inspectAnnotation(target.typeAnnotation);
  if (target.type === "ObjectPattern") {
    for (const p of target.properties ?? []) {
      if (p.type === "ObjectProperty" && p.key?.type === "Identifier") {
        const k: string = p.key.name;
        propNames.add(k);
        if (hasNonFunctionDefault(p.value)) {
          nonCallbacks.add(k);
          callbackProps.delete(k);
        } else if (!nonCallbacks.has(k) && EVENT_PROP_RX.test(k)) {
          callbackProps.add(k);
        }
      }
    }
  }
  return { propNames: [...propNames], callbackProps: [...callbackProps] };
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

export function parseAndValidateJsx(source: string, filePath: string): ValidatedModule {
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
  const reactBindings: ValidatedModule["reactBindings"] = { fragmentAliases: [], reactAliases: [] };
  const components: ComponentDeclInfo[] = [];
  const typeCallbacks = collectTypeCallbackProps(ast);

  const validatePureBody = (body: any, inCallbackSlot = false): void => {
    if (!body) return;
    if (body.type !== "BlockStatement") {
      validateExpr(body, inCallbackSlot);
      return;
    }
    for (const stmt of body.body ?? []) {
      validateBlockStmt(stmt, inCallbackSlot);
    }
  };

  const validateBlockStmt = (stmt: any, inCallbackSlot: boolean): void => {
    switch (stmt.type) {
      case "EmptyStatement":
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
      case "IfStatement":
        validateExpr(stmt.test, inCallbackSlot);
        if (stmt.consequent.type === "BlockStatement") validatePureBody(stmt.consequent, inCallbackSlot);
        else validateBlockStmt(stmt.consequent, inCallbackSlot);
        if (stmt.alternate) {
          if (stmt.alternate.type === "BlockStatement") validatePureBody(stmt.alternate, inCallbackSlot);
          else validateBlockStmt(stmt.alternate, inCallbackSlot);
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

  const validateFunctionNode = (fn: any, inCallbackSlot = false): void => {
    if (fn.async) fail(filePath, fn, "FORBIDDEN_ASYNC", `async functions are not allowed in Pure UI-JSX`);
    if (fn.generator) fail(filePath, fn, "FORBIDDEN_ASYNC", `generator functions are not allowed in Pure UI-JSX`);
    for (const p of fn.params ?? []) validatePattern(filePath, p, (e) => validateExpr(e, inCallbackSlot));
    validatePureBody(fn.body, inCallbackSlot);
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
        validateExpr(expr.argument, inCallbackSlot);
        return;
      case "BinaryExpression":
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
          if (!callee.computed && callee.property?.type === "Identifier") {
            const method = callee.property.name;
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
    const meta = extractParamMetadata(fnNode.params?.[0], typeCallbacks);
    components.push({
      name,
      exported,
      isDefault,
      callbackProps: meta.callbackProps,
      propNames: meta.propNames,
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
    return { filePath, ast, isBareJsx: true, imports, cssImports, moduleImports, reactBindings, components };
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
          validateExpr(d.init, false);
          if (d.id?.type === "Identifier" && /^[A-Z]/.test(d.id.name) && d.init?.type === "ArrowFunctionExpression") {
            registerComponent(d.id.name, d.init, false, false);
          }
        }
        break;
      case "FunctionDeclaration":
        validateFunctionNode(stmt, false);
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
          validateFunctionNode(decl, false);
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
            validateExpr(d.init, false);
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
          validateFunctionNode(decl, false);
          registerComponent(decl.id?.name || "DefaultScreen", decl, true, true);
        } else if (decl.type === "ArrowFunctionExpression") {
          validateFunctionNode(decl, false);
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

  return { filePath, ast, isBareJsx: false, imports, cssImports, moduleImports, reactBindings, components };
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
