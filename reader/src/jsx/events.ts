// Typed event bindings of Pure UI-JSX handlers. A handler is resolved through
// every component prop it is forwarded by, so a consumer sees what the control
// calls, with which payload, and which declared prop each component exposes.

export type EventTrigger = "click" | "change" | "submit";

export type EventArgType = "string" | "number" | "boolean" | "null" | "object" | "event";

export type EventArg = {
  /** The authored source of the value (`item.id`, `event.target.value`); absent for an inline literal. */
  path?: string;
  type: EventArgType;
  value?: string | number | boolean | null;
  /** The argument of the previous hop this one passes on unchanged. */
  from?: number;
};

/** One component boundary a handler crosses: the declared prop and what it is called with there. */
export type CallbackHop = { owner: string; prop: string; args: EventArg[] };

export type EventBinding = {
  event: EventTrigger;
  /** The outermost callback, which the screen exposes. */
  callback: string;
  args: EventArg[];
  /** Component props between the control and the screen, innermost first. */
  hops: CallbackHop[];
};

/** `key={item.id}` of one `.map()` item. */
export type ItemKey = { path?: string; value: string | number };

const TRIGGERS: Record<string, EventTrigger> = {
  onClick: "click",
  onPress: "click",
  onTap: "click",
  onChange: "change",
  onInput: "change",
  onSubmit: "submit",
};

const CHANGE_TAGS = new Set(["input", "select", "textarea"]);

/** What fires [prop] on the intrinsic element [tag], or null where nothing in a static page does. */
export function eventTrigger(tag: string, prop: string): EventTrigger | null {
  const trigger = TRIGGERS[prop];
  if (!trigger) return null;
  if (trigger === "change") return CHANGE_TAGS.has(tag) ? trigger : null;
  if (trigger === "submit") return tag === "form" ? trigger : null;
  return trigger;
}

/** A click or a submit carries no value: its event object is not a payload. Keeps `from` in step. */
export function dropEventArgs(binding: EventBinding): EventBinding {
  if (binding.event === "change") return binding;
  let kept: (number | undefined)[] = [];
  const strip = (args: EventArg[]): EventArg[] => {
    const next: EventArg[] = [];
    const index = args.map((a) => (a.type === "event" ? undefined : next.push(a) - 1));
    const out = next.map(({ from, ...rest }) => {
      const at = from === undefined ? undefined : kept[from];
      return at === undefined ? rest : { ...rest, from: at };
    });
    kept = index;
    return out;
  };
  const hops = binding.hops.map((h) => ({ ...h, args: strip(h.args) }));
  return { ...binding, hops, args: strip(binding.args) };
}

/** Whether the legacy `data-h2f-callback` name says all there is to say. */
export function isPlainClick(binding: EventBinding): boolean {
  return (
    binding.event === "click" &&
    binding.args.length === 0 &&
    binding.hops.every((h) => h.prop === binding.callback && h.args.length === 0)
  );
}

/** Reads `data-h2f-events` back, dropping anything not shaped as a binding. */
export function parseEventBindings(raw: string): EventBinding[] | null {
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return null;
  }
  if (!Array.isArray(parsed)) return null;
  const isArgs = (v: unknown): v is EventArg[] =>
    Array.isArray(v) && v.every((a) => a && typeof a === "object" && typeof (a as EventArg).type === "string");
  return parsed.filter(
    (b): b is EventBinding =>
      !!b &&
      typeof b === "object" &&
      typeof b.callback === "string" &&
      ["click", "change", "submit"].includes(b.event) &&
      isArgs(b.args) &&
      Array.isArray(b.hops) &&
      b.hops.every((h: CallbackHop) => h && typeof h.owner === "string" && typeof h.prop === "string" && isArgs(h.args)),
  );
}
