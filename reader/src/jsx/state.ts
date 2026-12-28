// Bounded component state. `useState` with literal values is a finite state
// machine, so nothing is executed at run time: the screen is rendered once for
// every value its setters can give it, the renders are aligned element by
// element, and each difference becomes a rule on a hidden `:checked` control.
// That is the CSS state h2f already lowers to a `State` field or a notifier.
//
// The merged tree is checked against every render it came from (`project`), so
// a combination of states the rules cannot express is an error, never a guess.

import postcss from "postcss";
import { isVElement, VNODE, type VElement, type VNode } from "./vnode.ts";
import { styleObjectToCss } from "./style.ts";

export type StateValue = string | number | boolean | null;

export type StateSlot = {
  /** The component instance and the variable, the same in every render. */
  id: string;
  /** The component instance's place in the tree. */
  path: string;
  name: string;
  owner: string;
  initial: StateValue;
  /** Every value a rendered setter gives it, the initial one first. */
  values: StateValue[];
};

/** A functional toggle reads the pending value. A direct `!open` reads the
 *  render's snapshot even if the handler already updated that cell. */
export type StateAction = { slot: string } & ({ op: "toggle"; snapshot?: true } | { op: "set"; value: StateValue });

export type StateAssignment = ReadonlyMap<string, StateValue>;

type Cond = { slot: string; value: StateValue };

/** In force while any of the conditions holds, or while none does. */
type When = { any: Cond[] } | { none: Cond[] };

const ALWAYS: When = { none: [] };

export type StateRule = { when: When } & (
  | { kind: "hide" }
  | { kind: "style"; prop: string; value: string }
  | { kind: "utility"; token: string }
);

export type StateRender = { nodes: VNode[]; slots: StateSlot[] };

export type StateHost = {
  render(assignment: StateAssignment): StateRender;
  /** The compiled rule of a utility class on another selector, or null for a class no compiler knows. */
  utilityCss(token: string, selector: string): string | null;
  /** Utility classes in the order their rules cascade. */
  sortUtilities(tokens: string[]): string[];
  fail(message: string): never;
};

export type LoweredStates = {
  nodes: VNode[];
  css: string;
  /** The utility classes [css] was compiled from. */
  utilities: string[];
  controls: VElement[];
};

const MAX_RENDERS = 256;
const MAX_VALUES = 16;

// Elements whose content is not laid out as boxes: compared and switched whole.
const OPAQUE_TAGS = new Set(["svg", "math", "select", "textarea", "option", "optgroup", "title", "style", "video", "audio"]);

type World = { assignment: StateAssignment; cond: Cond | null; nodes: VNode[] };
/** A text some states show stands in a `span` of its own, with the rules that hide it. */
type TextItem = { text: string; rules?: StateRule[] };
type Item = VElement | TextItem;

const isText = (item: Item): item is TextItem => !isVElement(item);

/** The source offset of an element, the last step of its place. */
function writtenAt([item]: Iterable<Item>): number {
  return item && !isText(item) ? Number(/@(\d+)[^/]*$/.exec(item.origin ?? "")?.[1] ?? NaN) : NaN;
}

const textNode = ({ text, rules }: TextItem): VNode => {
  const node: VNode = { [VNODE]: "text", value: text };
  if (!rules?.length) return node;
  return { [VNODE]: "element", tag: "span", rawAttrs: [], metaAttrs: Object.create(null), rules, stateText: text, children: [node] };
};

function related(a: StateSlot, b: StateSlot): boolean {
  return a.path === b.path || a.path.startsWith(b.path + "/") || b.path.startsWith(a.path + "/");
}

export function addStateValue(slot: StateSlot, value: StateValue, fail: (message: string) => never): void {
  if (slot.values.includes(value)) return;
  if (slot.values.length >= MAX_VALUES) fail(`state "${slot.name}" of <${slot.owner}> takes more than ${MAX_VALUES} values`);
  slot.values.push(value);
}

const isBool = (slot: StateSlot) => slot.values.every((v) => typeof v === "boolean");

/** A run of elements and texts, the fragments between them dissolved. */
function itemsOf(nodes: VNode[]): Item[] {
  const out: Item[] = [];
  const visit = (node: VNode) => {
    if (node[VNODE] === "fragment") node.children.forEach(visit);
    else if (node[VNODE] === "element") out.push(node.stateText === undefined ? node : { text: node.stateText, rules: node.rules });
    else {
      const last = out.at(-1);
      if (last && isText(last) && !last.rules) last.text += node.value;
      else out.push({ text: node.value });
    }
  };
  nodes.forEach(visit);
  return out;
}

function attrOf(el: VElement, ...names: string[]): unknown {
  let value: unknown;
  for (const [k, v] of el.rawAttrs) if (names.includes(k)) value = v;
  return value;
}

function classTokens(el: VElement): string[] {
  const value = attrOf(el, "className", "class");
  return typeof value === "string" ? [...new Set(value.split(/\s+/).filter(Boolean))] : [];
}

type Decl = { value: string; important: boolean };

function styleDecls(el: VElement): Map<string, Decl> {
  const value = attrOf(el, "style");
  const css = typeof value === "string" ? value : value && typeof value === "object" ? styleObjectToCss(value as Record<string, unknown>) : "";
  const out = new Map<string, Decl>();
  if (!css) return out;
  postcss.parse(`a{${css}}`).walkDecls((d) => {
    out.delete(d.prop);
    out.set(d.prop, { value: d.value, important: !!d.important });
  });
  return out;
}

const SOFT_ATTRS = new Set(["className", "class", "style", "hidden", "checked", "key"]);

const isCheck = (el: VElement) => el.tag === "input" && ["checkbox", "radio"].includes(String(attrOf(el, "type")));

/** The attributes no CSS rule can change. ARIA state follows the control and is not one of them. */
function hardAttrs(el: VElement): string {
  const attrs = el.rawAttrs
    .filter(([k, v]) => !SOFT_ATTRS.has(k) && !k.startsWith("aria-") && !k.startsWith("data-") && v !== null && v !== undefined && v !== false)
    .map(([k, v]) => [k, v] as const)
    .sort((a, b) => (a[0] < b[0] ? -1 : 1));
  return JSON.stringify([el.tag, Object.fromEntries(attrs), el.events ?? []]);
}

class StateMerger {
  readonly slots = new Map<string, StateSlot>();
  private renders = 0;
  private readonly checks: { assignment: StateAssignment; nodes: VNode[] }[] = [];

  constructor(private readonly host: StateHost) {}

  run(): LoweredStates {
    const nodes = this.explore(new Map(), []);
    for (const { assignment, nodes: actual } of this.checks) {
      if (this.project(nodes, assignment) !== this.project(actual, assignment)) {
        const names = [...assignment.keys()].map((id) => `"${this.slots.get(id)!.name}"`).join(" and ");
        this.host.fail(`the states ${names} change one element together in a way Pure UI-JSX state cannot express`);
      }
    }
    return this.emit(nodes);
  }

  private valueOf(slot: string, assignment: StateAssignment): StateValue {
    return assignment.has(slot) ? assignment.get(slot)! : this.slots.get(slot)!.initial;
  }

  /** Renders [assignment] and every state reachable from it: states that first
   *  appear here, and [later] ones that share an ancestor with the one just set. */
  private explore(assignment: StateAssignment, later: StateSlot[], known = new Set<string>()): VNode[] {
    if (++this.renders > MAX_RENDERS) {
      this.host.fail(`the states of this screen combine to more than ${MAX_RENDERS} renders`);
    }
    const { nodes, slots } = this.host.render(assignment);
    for (const slot of slots) this.slots.set(slot.id, slot);
    const present = new Set(slots.map((s) => s.id));
    const open = [...later.filter((s) => present.has(s.id)), ...slots.filter((s) => !known.has(s.id))];
    const nextKnown = new Set([...known, ...present]);
    const worlds: World[] = [{ assignment, cond: null, nodes }];
    const done = new Set<string>();
    // A render can reveal a setter with a value not seen before.
    for (let grew = true; grew; ) {
      grew = false;
      for (const [i, slot] of open.entries()) {
        for (const value of [...slot.values]) {
          const tag = `${slot.id}=${JSON.stringify(value)}`;
          if (value === this.valueOf(slot.id, assignment) || done.has(tag)) continue;
          done.add(tag);
          grew = true;
          const next = new Map(assignment).set(slot.id, value);
          const rest = open.slice(i + 1).filter((s) => related(s, slot));
          worlds.push({ assignment: next, cond: { slot: slot.id, value }, nodes: this.explore(next, rest, nextKnown) });
        }
      }
    }
    this.checks.push({ assignment, nodes });
    return worlds.length === 1 ? nodes : this.mergeLists(worlds);
  }

  private mergeLists(worlds: World[]): VNode[] {
    const lists = worlds.map((w) => itemsOf(w.nodes));
    if (lists.every((l) => l.length === 0)) return [];
    // What one place in the source renders to in every state.
    const places = new Map<string, [World, VElement][]>();
    const placeOf = (el: VElement) => `${el.tag} ${el.origin ?? ""}`;
    for (const [i, list] of lists.entries()) {
      for (const item of list) {
        if (isText(item)) continue;
        if (!places.has(placeOf(item))) places.set(placeOf(item), []);
        places.get(placeOf(item))!.push([worlds[i]!, item]);
      }
    }
    const roles = new Map(
      [...places].map(([place, uses]) => [
        place,
        {
          sets: this.mergeSets(uses),
          holds: this.holderOf(uses),
          // `hidden` in some states only is the element being away in them.
          away: uses.some(([, el]) => attrOf(el, "hidden") !== true),
        },
      ]),
    );
    // What a rule cannot change tells two uses of a place apart.
    const signature = (el: VElement, world: World): string => {
      const { sets, holds } = roles.get(placeOf(el))!;
      return JSON.stringify([
        placeOf(el),
        hardAttrs(el),
        classTokens(el).filter((t) => this.host.utilityCss(t, "a") === null),
        sets ? null : (el.sets ?? null),
        holds ? null : attrOf(el, "checked") === true,
        OPAQUE_TAGS.has(el.tag.toLowerCase()) ? this.project([el], world.assignment) : null,
      ]);
    };
    const keyed = lists.map((list, i) => {
      const seen = new Map<string, number>();
      const out = new Map<string, Item>();
      let previous = "";
      for (const item of list) {
        if (!isText(item) && attrOf(item, "hidden") === true && roles.get(placeOf(item))!.away) continue;
        const key = isText(item) ? `text ${JSON.stringify([previous, item.text])}` : signature(item, worlds[i]!);
        const n = (seen.get(key) ?? 0) + 1;
        seen.set(key, n);
        out.set(n > 1 ? `${key} ${n}` : key, item);
        if (!isText(item)) previous = placeOf(item);
      }
      return out;
    });
    // One order for all: the first world's, with what only others have after
    // the item it follows there. Between two things that no state shows
    // together, the source decides.
    const order: string[] = [];
    const found = new Map<string, Map<World, Item>>();
    for (const [i, items] of keyed.entries()) {
      let at = 0;
      for (const [key, item] of items) {
        const where = order.indexOf(key);
        if (where >= 0) at = Math.max(at, where + 1);
        else {
          while (at < order.length && !items.has(order[at]!) && writtenAt(found.get(order[at]!)!.values()) < writtenAt([item])) at++;
          order.splice(at++, 0, key);
        }
        if (!found.has(key)) found.set(key, new Map());
        found.get(key)!.set(worlds[i]!, item);
      }
    }
    return order.flatMap((key) => {
      const items = found.get(key)!;
      const first = items.values().next().value!;
      if (!isText(first)) return this.mergeElement(items as Map<World, VElement>, worlds, roles.get(placeOf(first))!);
      const rules: StateRule[] = [];
      const when = this.when(worlds.filter((w) => items.has(w)), worlds);
      if (when) rules.push(hideUnless(when));
      addRules(rules, items.values());
      return textNode({ text: first.text, rules });
    });
  }

  private mergeElement(
    own: Map<World, VElement>,
    worlds: World[],
    { sets, holds }: { sets: StateAction[] | null; holds: Cond | null },
  ): VElement {
    const holders = worlds.filter((w) => own.has(w));
    const el = own.get(holders[0]!)!;
    const rules: StateRule[] = [];
    const when = this.when(holders, worlds);
    if (when) rules.push(hideUnless(when));
    const rawAttrs = el.rawAttrs.filter(([k]) => !["className", "class", "style"].includes(k) && !(holds && k === "checked"));
    const classes = this.mergeClasses(own, holders, rules);
    if (classes) rawAttrs.push(["className", classes]);
    const style = this.mergeStyles(own, holders, rules);
    if (style) rawAttrs.push(["style", style]);
    if (holds) rawAttrs.push(["checked", this.slots.get(holds.slot)!.initial === holds.value]);
    addRules(rules, own.values());
    const merged: VElement = { ...el, rawAttrs };
    if (!OPAQUE_TAGS.has(el.tag.toLowerCase())) {
      merged.children = this.mergeLists(holders.map((w) => ({ ...w, nodes: own.get(w)!.children })));
    }
    if (rules.length) merged.rules = rules;
    // A native checked control can supply its own single update. A handler
    // that writes other cells too still needs its entire ordered transaction.
    const actions = sets ?? el.sets;
    const native = holds && actions?.length === 1 && actions[0]!.slot === holds.slot;
    if (actions?.length && !native) merged.sets = actions;
    else delete merged.sets;
    if (holds) merged.holds = holds;
    return merged;
  }

  /** One list of actions for every state, where `setX(!x)` reads as a toggle; null where they differ. */
  private mergeSets(uses: [World, VElement][]): StateAction[] | null {
    const lists = uses.map(([world, el]) =>
      (el.sets ?? []).map((a) => {
        const slot = this.slots.get(a.slot)!;
        return a.op === "set" && isBool(slot) && a.value !== this.valueOf(a.slot, world.assignment) ? { a, flips: true } : { a, flips: a.op === "toggle" };
      }),
    );
    const same = (pick: (x: { a: StateAction; flips: boolean }) => unknown) =>
      lists.every((l) => JSON.stringify(l.map(pick)) === JSON.stringify(lists[0]!.map(pick)));
    if (same((x) => x.a)) return lists[0]!.map((x) => x.a);
    if (!lists.every((l) => l.every((x) => x.flips)) || !same((x) => x.a.slot)) return null;
    // Only infer a flip from a value expression when it reads the rendered
    // value. Do not turn a functional update into a snapshot read.
    if (!same(({ a }) => a.op === "set" || !!a.snapshot)) return null;
    return lists[0]!.map(({ a }) => a.op === "toggle" ? a : { slot: a.slot, op: "toggle", snapshot: true });
  }

  /** The state a `checked={x === value}` control shows, where it is that and no more. */
  private holderOf(uses: [World, VElement][]): Cond | null {
    for (const [, el] of uses) if (el.holds) return el.holds;
    if (!uses.every(([, el]) => isCheck(el))) return null;
    const type = attrOf(uses[0]![1], "type");
    if (new Set(uses.map(([, el]) => attrOf(el, "checked") === true)).size < 2) return null;
    for (const [world] of uses) {
      if (!world.cond) continue;
      const slot = this.slots.get(world.cond.slot)!;
      if (isBool(slot) !== (type === "checkbox")) continue;
      for (const value of isBool(slot) ? [true] : slot.values) {
        const holds = uses.every(([w, el]) => (attrOf(el, "checked") === true) === (this.valueOf(slot.id, w.assignment) === value));
        if (holds) return { slot: slot.id, value };
      }
    }
    return null;
  }

  private mergeClasses(own: Map<World, VElement>, worlds: World[], rules: StateRule[]): string {
    const lists = new Map([...own].map(([w, el]) => [w, classTokens(el)]));
    const kept: string[] = [];
    for (const token of new Set([...lists.values()].flat())) {
      const holders = worlds.filter((w) => lists.get(w)!.includes(token));
      const when = this.when(holders, worlds);
      if (when) rules.push({ when, kind: "utility", token });
      else kept.push(token);
    }
    // A responsive class still overrides the plain one a state switches.
    if (rules.some((r) => r.kind === "utility")) {
      for (const token of kept) {
        if (token.includes(":") && this.host.utilityCss(token, "a") !== null) rules.push({ when: ALWAYS, kind: "utility", token });
      }
    }
    return kept.join(" ");
  }

  private mergeStyles(own: Map<World, VElement>, worlds: World[], rules: StateRule[]): string {
    const styles = new Map([...own].map(([w, el]) => [w, styleDecls(el)]));
    const props = [...new Set([...styles.values()].flatMap((s) => [...s.keys()]))];
    const kept: string[] = [];
    for (const prop of props) {
      const byValue = new Map<string, World[]>();
      for (const w of worlds) {
        const decl = styles.get(w)!.get(prop);
        if (decl) byValue.set(JSON.stringify(decl), [...(byValue.get(JSON.stringify(decl)) ?? []), w]);
      }
      const everywhere = worlds.every((w) => styles.get(w)!.has(prop));
      for (const [raw, holders] of byValue) {
        const decl: Decl = JSON.parse(raw);
        const when = this.when(holders, worlds);
        // The first state's value can stay inline where every other one sets its own over it.
        if (!when || (everywhere && !decl.important && holders.includes(worlds[0]!))) {
          kept.push(`${prop}: ${decl.value}${decl.important ? " !important" : ""}`);
        } else {
          rules.push({ when, kind: "style", prop, value: decl.value });
        }
      }
    }
    return kept.join("; ");
  }

  /** When [holders] of [worlds] are the current state; null where that is always. */
  private when(holders: World[], worlds: World[]): When | null {
    if (holders.length === worlds.length) return null;
    const base = holders.find((w) => w.cond === null);
    return base
      ? { none: worlds.filter((w) => !holders.includes(w)).map((w) => w.cond!) }
      : { any: holders.map((w) => w.cond!) };
  }

  private holdsNow(when: When, assignment: StateAssignment): boolean {
    const on = (c: Cond) => this.valueOf(c.slot, assignment) === c.value;
    return "any" in when ? when.any.some(on) : !when.none.some(on);
  }

  /** What [nodes] show in one state, as text to compare. */
  private project(nodes: VNode[], assignment: StateAssignment): string {
    const show = (list: VNode[]): unknown[] => {
      const out: unknown[] = [];
      const text = (value: string) => {
        if (typeof out.at(-1) === "string") out.push((out.pop() as string) + value);
        else if (value) out.push(value);
      };
      for (const item of itemsOf(list)) {
        const active = (item.rules ?? []).filter((r) => this.holdsNow(r.when, assignment));
        if (active.some((r) => r.kind === "hide")) continue;
        if (isText(item)) {
          text(item.text);
          continue;
        }
        if (attrOf(item, "hidden") === true) continue;
        const style = new Map([...styleDecls(item)].map(([k, d]) => [k, d.value]));
        const classes = new Set(classTokens(item));
        for (const rule of active) {
          if (rule.kind === "style") style.set(rule.prop, rule.value);
          if (rule.kind === "utility") classes.add(rule.token);
        }
        const checked = item.holds ? this.valueOf(item.holds.slot, assignment) === item.holds.value : attrOf(item, "checked") === true;
        const pending = new Map<string, StateValue>();
        for (const action of item.sets ?? []) {
          const { slot } = action;
          const next = action.op === "set" ? action.value
            : !(action.snapshot || !pending.has(slot) ? this.valueOf(slot, assignment) : pending.get(slot));
          pending.set(slot, next);
        }
        const sets = isCheck(item) && pending.size <= 1 ? null : [...pending];
        out.push([hardAttrs(item), [...classes].sort(), [...style].sort(), checked, sets, show(item.children)]);
      }
      return out;
    };
    return JSON.stringify(show(nodes));
  }

  /**
   * A page is read with one state changed at a time, and what two states do is
   * put together from that. So a property of an element may hang on two states
   * only where either one alone decides it the same way.
   */
  private checkSeparate(node: VElement, rules: StateRule[]): void {
    const condsOf = (when: When) => ("any" in when ? when.any : when.none);
    const slotsOf = (rules: StateRule[]) => new Set(rules.flatMap((r) => condsOf(r.when).map((c) => c.slot)));
    const offAtRest = (rule: StateRule) => condsOf(rule.when).every((c) => this.slots.get(c.slot)!.initial !== c.value);
    const byProp = new Map<string, StateRule[]>();
    for (const rule of rules) {
      if (rule.when === ALWAYS) continue;
      const props =
        rule.kind === "hide"
          ? ["display"]
          : rule.kind === "style"
            ? [rule.prop]
            : [...(this.host.utilityCss(rule.token, "a") ?? "").matchAll(/(?:^|[{;])\s*(--[\w-]+|[a-z-]+)\s*:/g)].map((m) => m[1]!);
      for (const prop of props) byProp.set(prop, [...(byProp.get(prop) ?? []), rule]);
    }
    for (const [prop, uses] of byProp) {
      const slots = slotsOf(uses);
      if (slots.size < 2) continue;
      const effects = new Set(uses.map(({ when: _, ...effect }) => JSON.stringify(effect)));
      const either = uses.length === 1 || uses.every((r) => "any" in r.when);
      if (effects.size === 1 && either && uses.every(offAtRest)) continue;
      const names = [...slots].map((id) => `"${this.slots.get(id)!.name}"`).join(" and ");
      const what = uses.some((r) => r.kind === "hide") ? "whether to show" : `the ${prop} of`;
      this.host.fail(`the states ${names} together decide ${what} one <${node.tag}>: let each decide it for an element of its own, one inside the other`);
    }
  }

  private emit(nodes: VNode[]): LoweredStates {
    // What a rule says of fewer states than another one with the same effect is said already.
    const implies = (a: When, b: When) => {
      const has = (list: Cond[], c: Cond) => list.some((o) => o.slot === c.slot && o.value === c.value);
      if ("any" in a) return "any" in b && a.any.every((c) => has(b.any, c));
      return "none" in b && b.none.every((c) => has(a.none, c));
    };
    const effect = ({ when: _, ...rest }: StateRule) => JSON.stringify(rest);
    const needed = (rules: StateRule[]) =>
      rules.filter((r, i) => !rules.some((o, j) => i !== j && effect(o) === effect(r) && implies(r.when, o.when) && (j < i || !implies(o.when, r.when))));
    const live = [...this.slots.values()].filter((s) => s.values.length > 1);
    if (!live.length) return { nodes, css: "", utilities: [], controls: [] };
    const index = new Map(live.map((s, i) => [s.id, i + 1]));
    const held = new Set<string>();
    // A label may point at a control by the id its author gave it.
    const authored = new Map<string, string>();
    const controlId = ({ slot, value }: Cond): string => {
      const s = this.slots.get(slot)!;
      const id = `h2f-state-${index.get(slot)}` + (isBool(s) ? "" : `-${s.values.indexOf(value)}`);
      return authored.get(id) ?? id;
    };
    walk(nodes, (el) => {
      const id = attrOf(el, "id");
      if (el.holds && index.has(el.holds.slot) && typeof id === "string") authored.set(controlId(el.holds), id);
    });
    const checked = (c: Cond): string => {
      const has = `:has(#${controlId(c)}:checked)`;
      return isBool(this.slots.get(c.slot)!) && c.value === false ? `:not(${has})` : has;
    };
    const negated = (c: Cond): string => {
      const on = checked(c);
      return on.startsWith(":not(") ? on.slice(5, -1) : `:not(${on})`;
    };
    // A control that sets a value looks different by whether that value is
    // set: said so, the tabs of one state are all alike.
    const roots = (when: When, sets: StateAction[] = []): string[] => {
      if ("none" in when) return [`:root${when.none.map(negated).join("")}`];
      const slot = this.slots.get(when.any[0]!.slot)!;
      const own = sets.findLast((a) => a.slot === slot.id);
      if (own?.op === "set" && !isBool(slot) && when.any.every((c) => c.slot === slot.id)) {
        const others = slot.values.filter((v) => v !== own.value);
        if (when.any.length === others.length && others.every((v) => when.any.some((c) => c.value === v))) {
          return [`:root${negated({ slot: slot.id, value: own.value })}`];
        }
      }
      return when.any.map((c) => `:root${checked(c)}`);
    };

    const css: string[] = [];
    const used = new Set<string>();
    let count = 0;
    const visit = (node: VNode): VNode => {
      if (node[VNODE] === "text") return node;
      if (node[VNODE] === "fragment") return { ...node, children: node.children.map(visit) };
      const { rules: all, sets, holds, stateText: _, ...rest } = node;
      const rules = needed(all ?? []);
      this.checkSeparate(node, rules);
      const metaAttrs: Record<string, string> = Object.assign(Object.create(null), node.metaAttrs);
      const next: VElement = { ...rest, metaAttrs, children: node.children.map(visit) };
      if (rules.length) {
        const id = String(++count);
        metaAttrs["data-h2f-when"] = id;
        const target = `[data-h2f-when="${id}"]`;
        for (const rule of rules) {
          if (rule.kind === "utility") continue;
          const selector = roots(rule.when, sets).map((r) => `${r} ${target}`).join(", ");
          css.push(`${selector} { ${rule.kind === "hide" ? "display: none" : `${rule.prop}: ${rule.value}`} !important; }`);
        }
        const utilities = rules.filter((r) => r.kind === "utility");
        for (const token of this.host.sortUtilities([...new Set(utilities.map((r) => r.token))])) {
          used.add(token);
          for (const { when } of utilities.filter((r) => r.token === token)) {
            // No state weighs more than another class: the order decides, as it does between utilities.
            const selector = when === ALWAYS ? target : `:where(${roots(when, sets).join(", ")}) ${target}`;
            css.push(this.host.utilityCss(token, selector) ?? "");
          }
        }
      }
      const acts = (sets ?? []).filter((a) => index.has(a.slot)).map((a) => {
        if (a.op === "toggle") return { control: controlId({ slot: a.slot, value: true }), op: "toggle", snapshot: a.snapshot };
        const uncheck = isBool(this.slots.get(a.slot)!) && a.value === false;
        return { control: controlId({ slot: a.slot, value: a.value }), op: uncheck ? "uncheck" : "check" };
      });
      if (acts.length) metaAttrs["data-h2f-set"] = JSON.stringify(acts);
      if (holds && index.has(holds.slot)) {
        held.add(controlId(holds));
        metaAttrs["data-h2f-state"] = describe(holds);
        // The buttons of one state are one group, whatever their names.
        const keepsName = isBool(this.slots.get(holds.slot)!);
        next.rawAttrs = next.rawAttrs.filter(([k]) => k !== "id" && (keepsName || k !== "name"));
        next.rawAttrs.push(["id", controlId(holds)]);
        if (!keepsName) next.rawAttrs.push(["name", `h2f-state-${index.get(holds.slot)}`]);
      }
      return next;
    };
    const describe = ({ slot, value }: Cond) => {
      const { name, owner, initial, values } = this.slots.get(slot)!;
      return JSON.stringify({ state: index.get(slot), name, owner, initial, value });
    };
    const out = nodes.map(visit);
    const controls: VElement[] = [];
    for (const slot of live) {
      const n = index.get(slot.id)!;
      for (const value of isBool(slot) ? [true] : slot.values) {
        const id = controlId({ slot: slot.id, value });
        if (held.has(id)) continue;
        controls.push({
          [VNODE]: "element",
          tag: "input",
          rawAttrs: [["type", isBool(slot) ? "checkbox" : "radio"], ["name", `h2f-state-${n}`], ["id", id], ["checked", slot.initial === value], ["hidden", true]],
          metaAttrs: Object.assign(Object.create(null), { "data-h2f-state": describe({ slot: slot.id, value }) }),
          isSynthetic: true,
          children: [],
        });
      }
    }
    return { nodes: out, css: css.filter(Boolean).join("\n"), utilities: [...used], controls };
  }
}

/** The rules nested states gave [uses], each once. */
function addRules(rules: StateRule[], uses: Iterable<Item>): void {
  const seen = new Set(rules.map((r) => JSON.stringify(r)));
  for (const { rules: own } of uses) {
    for (const rule of own ?? []) {
      const key = JSON.stringify(rule);
      if (!seen.has(key)) rules.push(rule);
      seen.add(key);
    }
  }
}

function walk(nodes: VNode[], visit: (el: VElement) => void): void {
  for (const node of nodes) {
    if (node[VNODE] === "text") continue;
    if (node[VNODE] === "element") visit(node);
    walk(node.children, visit);
  }
}

function hideUnless(when: When): StateRule {
  return { kind: "hide", when: "any" in when ? { none: when.any } : { any: when.none } };
}

export function lowerStates(host: StateHost): LoweredStates {
  return new StateMerger(host).run();
}
