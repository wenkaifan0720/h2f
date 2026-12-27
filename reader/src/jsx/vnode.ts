// The virtual tree one evaluation of a Pure UI-JSX screen renders to.

import type { EventBinding, ItemKey } from "./events.ts";
import type { StateAction, StateRule, StateValue } from "./state.ts";

// A private identity brand, so untrusted input data can never forge a node.
export const VNODE = Symbol("VNode");

export type PropBindings = { owner?: string; bind?: Record<string, string>; cond?: string[] };

export type ComponentFrame = PropBindings & {
  name: string;
  props: Record<string, string | number | boolean>;
  callbacks: string[];
  source?: string;
};

export type VElement = {
  readonly [VNODE]: "element";
  tag: string;
  /** Raw JSX prop pairs preserved until final parent-derived HTML/SVG serialization. */
  rawAttrs: [string, unknown][];
  /** Pre-resolved HTML metadata attributes (layer-name, data-h2f-*, etc.). */
  metaAttrs: Record<string, string>;
  /** Shared roots are ordered from the caller to the innermost component. */
  frames?: ComponentFrame[];
  /** Raw text mode (used for `<style>` injected by buildHtmlDocument). */
  rawText?: string;
  /** True for synthetic document wrapper/head tags injected by h2f (excluded from user output budget). */
  isSynthetic?: boolean;
  /** Where in the source this element is written, the same in every state of the screen. */
  origin?: string;
  key?: ItemKey;
  events?: EventBinding[];
  /** What a tap does to component state. */
  sets?: StateAction[];
  /** What component state changes about this element. */
  rules?: StateRule[];
  /** The whole text of a `span` that only stands for a text some states show. */
  stateText?: string;
  /** This control itself holds a state: it is checked where the state has this value. */
  holds?: { slot: string; value: StateValue };
  children: VNode[];
};

export type VText = {
  readonly [VNODE]: "text";
  value: string;
};

export type VFragment = {
  readonly [VNODE]: "fragment";
  children: VNode[];
};

export type VNode = VElement | VText | VFragment;

export function isVNode(v: unknown): v is VNode {
  return typeof v === "object" && v !== null && typeof (v as any)[VNODE] === "string";
}

export function isVElement(v: unknown): v is VElement {
  return typeof v === "object" && v !== null && (v as any)[VNODE] === "element";
}
