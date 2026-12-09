// Symbolic three-valued condition evaluator, sparse style resolver, and v2.5 projection
// for h2f.styled-source/0.2 (R/p0/STAGE2.md).

import { readPage, type ReadOpts } from "../build.ts";
import type { ConditionRecord, DefaultsTable, StyledSource, ValueRecord, VariableBinding } from "./types.ts";

export type TriBool = boolean | "unknown";

export interface EvalEnv {
  viewportWidth: number | null;
  viewportHeight: number | null;
  colorScheme?: "light" | "dark";
  containerWidth?: Map<string, number | null>;
  activeStates?: Set<string>; // "<owner>:<state>"
}

function parseLengthPx(css: string): number | null {
  const m = /^(-?(?:\d+\.?\d*|\.\d+))(px|em|rem)?$/i.exec(css.trim());
  if (!m) return null;
  const n = parseFloat(m[1]!);
  const unit = (m[2] ?? "px").toLowerCase();
  if (unit === "em" || unit === "rem") return n * 16;
  return n;
}

function compareNum(actual: number, op: string, target: number): boolean {
  switch (op) {
    case ">=":
      return actual >= target;
    case ">":
      return actual > target;
    case "<=":
      return actual <= target;
    case "<":
      return actual < target;
    case "=":
      return actual === target;
    default:
      return false;
  }
}

export class StyledSourceIndex {
  readonly nodes: Map<string, StyledSource["nodes"][number]>;
  readonly styles: Map<string, StyledSource["styles"][number]>;
  readonly values: Map<string, ValueRecord>;
  readonly conditions: Map<string, ConditionRecord>;
  readonly bindings: Map<string, VariableBinding>;
  readonly pseudos: Map<string, StyledSource["pseudos"][number]>;
  readonly declarations: Map<string, StyledSource["declarations"][number]>;
  readonly rules: Map<string, StyledSource["rules"][number]>;

  constructor(
    readonly doc: StyledSource,
    readonly defaults: DefaultsTable,
  ) {
    this.nodes = new Map(doc.nodes.map((n) => [n.id, n]));
    this.styles = new Map(doc.styles.map((s) => [s.origin, s]));
    this.values = new Map(doc.values.map((v) => [v.id, v]));
    this.conditions = new Map(doc.conditions.map((c) => [c.id, c]));
    this.bindings = new Map(doc.bindings.map((b) => [b.id, b]));
    this.pseudos = new Map(doc.pseudos.map((p) => [p.id, p]));
    this.declarations = new Map(doc.declarations.map((d) => [d.id, d]));
    this.rules = new Map(doc.rules.map((r) => [r.id, r]));
  }

  evalCondition(condId: string, env: EvalEnv): TriBool {
    const rec = this.conditions.get(condId);
    if (!rec) return "unknown";
    const t = rec.test;
    switch (t.kind) {
      case "constant":
        return t.value;
      case "all": {
        let sawUnknown = false;
        for (const opId of t.operands) {
          const v = this.evalCondition(opId, env);
          if (v === false) return false;
          if (v === "unknown") sawUnknown = true;
        }
        return sawUnknown ? "unknown" : true;
      }
      case "any": {
        let sawUnknown = false;
        for (const opId of t.operands) {
          const v = this.evalCondition(opId, env);
          if (v === true) return true;
          if (v === "unknown") sawUnknown = true;
        }
        return sawUnknown ? "unknown" : false;
      }
      case "negation": {
        const v = this.evalCondition(t.operand, env);
        return v === "unknown" ? "unknown" : !v;
      }
      case "media": {
        if (t.feature === "width") {
          if (env.viewportWidth === null) return "unknown";
          if (!t.operand) return env.viewportWidth > 0;
          const vRec = this.values.get(t.operand);
          const px = vRec?.expression.kind === "literal" ? parseLengthPx(vRec.expression.css) : null;
          return px === null ? "unknown" : compareNum(env.viewportWidth, t.comparison, px);
        }
        if (t.feature === "height") {
          if (env.viewportHeight === null) return "unknown";
          if (!t.operand) return env.viewportHeight > 0;
          const vRec = this.values.get(t.operand);
          const px = vRec?.expression.kind === "literal" ? parseLengthPx(vRec.expression.css) : null;
          return px === null ? "unknown" : compareNum(env.viewportHeight, t.comparison, px);
        }
        if (t.feature === "prefers-color-scheme") {
          const scheme = env.colorScheme ?? "light";
          const vRec = t.operand ? this.values.get(t.operand) : null;
          if (!vRec || vRec.expression.kind !== "literal") return true;
          return scheme === vRec.expression.css.trim().toLowerCase();
        }
        return "unknown";
      }
      case "container": {
        const cw = env.containerWidth?.get(t.subject) ?? null;
        if (cw === null) return "unknown";
        if (!t.operand) return cw > 0;
        const vRec = this.values.get(t.operand);
        const px = vRec?.expression.kind === "literal" ? parseLengthPx(vRec.expression.css) : null;
        return px === null ? "unknown" : compareNum(cw, t.comparison, px);
      }
      case "state":
        return env.activeStates?.has(`${t.owner}:${t.name}`) ?? false;
      default:
        return "unknown";
    }
  }

  /** Resolve winning CSS string value for (origin, prop) in env, following sparse inheritance & defaults. */
  resolveProperty(origin: string, prop: string, env: EvalEnv): string | null {
    const st = this.styles.get(origin);
    if (!st) return this.defaults[prop]?.initial ?? null;
    const entry = st.properties.find((p) => p.name === prop);
    if (entry) {
      for (const cand of entry.candidates) {
        if (this.evalCondition(cand.when, env) === true) {
          const resolved = this.resolveValue(cand.computed, origin, prop, env);
          if (resolved !== null) return resolved;
        }
      }
    }
    if (prop.startsWith("--")) {
      return st.inheritFrom ? this.resolveProperty(st.inheritFrom, prop, env) : null;
    }
    const def = this.defaults[prop];
    if (def?.inherits && st.inheritFrom) {
      return this.resolveProperty(st.inheritFrom, prop, env);
    }
    return def?.initial ?? null;
  }

  resolveValue(valueId: string, origin: string, prop: string, env: EvalEnv, depth = 0): string | null {
    if (depth > 20) return null;
    const v = this.values.get(valueId);
    if (!v) return null;
    const e = v.expression;
    switch (e.kind) {
      case "literal":
      case "tokens":
        return e.css;
      case "variable": {
        const b = this.bindings.get(e.binding);
        if (b && this.evalCondition(b.condition, env) === true) {
          const bv = this.resolveValue(b.computed, b.element, b.name, env, depth + 1);
          if (bv !== null) return bv;
        }
        return e.fallback ? this.resolveValue(e.fallback, origin, prop, env, depth + 1) : null;
      }
      case "inherit": {
        const st = this.styles.get(e.origin);
        return st?.inheritFrom ? this.resolveProperty(st.inheritFrom, e.property, env) : (this.defaults[e.property]?.initial ?? null);
      }
      case "initial":
        return this.defaults[e.property]?.initial ?? null;
      case "choice": {
        const cond = this.evalCondition(e.when, env);
        if (cond === true) return this.resolveValue(e.yes, origin, prop, env, depth + 1);
        if (cond === false) return this.resolveValue(e.no, origin, prop, env, depth + 1);
        return null;
      }
      case "function": {
        const args = e.args.map((a) => this.resolveValue(a, origin, prop, env, depth + 1) ?? "");
        return `${e.operator}(${args.join(", ")})`;
      }
      case "read":
        return e.fallback ? this.resolveValue(e.fallback, origin, prop, env, depth + 1) : null;
    }
  }
}

/**
 * Project legacy v2.5 (`h2f.page/2`) for acceptance tests.
 * Keeps byte-equal parity with the frozen reader `readPage` while Stage 3+ consume Stage 2 directly.
 */
export function projectV25(htmlPath: string, opts: ReadOpts) {
  return readPage(htmlPath, opts);
}
