// FORMAT v2 states, dark scheme and motion: the Node half (the page half is states.js).
//
// A condition is a set of owners, each holding states, plus optionally the dark scheme. Chrome is put in that
// condition (CSS.forcePseudoState for hover/focus/focus-visible/focus-within/active; the real property for checked,
// disabled and placeholder-shown; emulated prefers-color-scheme for the scheme), the elements whose matched rules
// change are found by matching the state selectors before and after (matches() sees forced states), their winners
// come from CDP as in the base pass, and each element keeps what differs from the base.
//
// The emitter's composition (FORMAT v2): overlay the entries of the active owners, outermost first (an owner's
// states in FORMAT order; the scheme before any owner); a combined key, when an element has it, replaces that
// layering for that set. The resolver writes a combined key exactly where that layering differs from Chrome.
import { beat } from "./progress.ts";
import type { CDPSession, Page } from "playwright-core";
import { fileURLToPath } from "node:url";
import { composeAt } from "./compose.ts";

export type Style = Record<string, string>;
export type Attrs = Record<string, string | null>;
export type Entry = { style?: Style; text?: Style; svg?: string; attrs?: Attrs; layer?: number | null; parts?: PartsEntry };
export type OwnerSpec = { id: string; states: string[] };
export type Cond = { key: string; owners: OwnerSpec[]; dark: boolean };
export type Motion = { key: string; kind: "transition" | "animation"; name?: string; ms: number[]; msAt?: Record<number, number[]>; cond?: string; out?: boolean; anim?: string };
export type NodeMaps = { ids: Map<string, number>; pseudo: Map<string, number>; placeholder: Map<string, number>; parts?: Map<string, PartNode[]> };
/** (v2.5) a control's part (a UA shadow node) and what page.json says of it */
export type PartNode = { name: string; nodeId: number; parent: number | null; label: string | null };
export type Part = { style: Record<string, string>; text?: Record<string, string>; children?: Array<{ text: string }> };
export type PartsEntry = Record<string, { style?: Style; text?: Style }>;
export type StatesCtx = {
  page: Page;
  cdp: CDPSession;
  index: Map<string, any>;
  root: any;
  nodes: NodeMaps;
  matchedFor: (id: string) => Promise<any>;
  /** (v2.2) the platform faces the text of these ids draws in now (a condition holding) */
  platform?: (ids: Iterable<string>) => Promise<void>;
  /** (v2.2) the scheme comes from a second rendering (darkSource): the emulated one is left out */
  noDark?: boolean;
  /** (v2.5) the page's scripts are stopped (--freeze): they run while an open state is applied or removed */
  frozen?: boolean;
  scriptsOff?: boolean;
  /** (v2.5) the elements in the top layer now, each with its place (1 = the first opened) */
  topLayer?: () => Promise<Map<string, number>>;
  /** (v2.5) a control's parts as they are now */
  readParts?: (id: string, list: PartNode[]) => Promise<Record<string, Part>>;
};

const FORCED = new Set(["hover", "focus", "focus-visible", "focus-within", "active"]);
// (v2.5) toggled with the page's own scripts running for that moment (toggle and beforetoggle handlers place menus)
const OPEN = new Set(["open", "modal", "popover-open"]);
export const PCTS = [0, 25, 50, 75, 100];
export const fileKey = (key: string) => key.replace(/:/g, "_").replace(/ /g, "+");
const ownerKey = (o: OwnerSpec) => `${o.id}:${o.states.join(":")}`;
export const condKey = (owners: OwnerSpec[], dark: boolean) => [dark ? "scheme:dark" : null, ...owners.map(ownerKey)].filter(Boolean).join(" ");
const plainState = (s: string) => s.replace(/^not\(:(.*)\)$/, "$1");
const opens = (cond: Cond) => cond.owners.some((o) => o.states.some((s) => OPEN.has(plainState(s))));
/** (v2.5) a key pressed and released (trusted input) */
async function key(ctx: StatesCtx, k: { key: string; code: string; vk: number; text?: string }) {
  await ctx.cdp.send("Input.dispatchKeyEvent", { type: k.text ? "keyDown" : "rawKeyDown", key: k.key, code: k.code, windowsVirtualKeyCode: k.vk, ...(k.text ? { text: k.text, unmodifiedText: k.text } : {}) });
  await ctx.cdp.send("Input.dispatchKeyEvent", { type: "keyUp", key: k.key, code: k.code, windowsVirtualKeyCode: k.vk });
}
/** (v2.5) user-invalid: the control worked as a user would (a text control typed into and the character deleted; a
 * checkbox or radio pressed with Space; a select's other option picked by its first letter; a file picked; any other
 * stepped with ArrowUp), its value put back, and blurred: Chrome now takes it as user-interacted */
async function userInvalid(ctx: StatesCtx, id: string) {
  const prep = (await ctx.page.evaluate((i) => (window as any).__h2s.userPrep(i), id)) as { kind: string; key: string | null; number: boolean };
  if (prep.kind === "text") {
    await ctx.cdp.send("Input.insertText", { text: prep.number ? "1" : "x" });
    await key(ctx, { key: "Backspace", code: "Backspace", vk: 8 });
  } else if (prep.kind === "check") await key(ctx, { key: " ", code: "Space", vk: 32, text: " " });
  else if (prep.kind === "select") {
    if (prep.key) await key(ctx, { key: prep.key, code: /[a-z]/i.test(prep.key) ? "Key" + prep.key.toUpperCase() : "", vk: prep.key.toUpperCase().charCodeAt(0), text: prep.key });
  } else if (prep.kind === "file") {
    const nodeId = ctx.nodes.ids.get(id);
    if (nodeId !== undefined) await ctx.cdp.send("DOM.setFileInputFiles", { files: [fileURLToPath(import.meta.url)], nodeId });
  } else await key(ctx, { key: "ArrowUp", code: "ArrowUp", vk: 38 });
  await ctx.page.evaluate((i) => (window as any).__h2s.userDone(i), id);
}
/** (v2.5) fn with the page's scripts running, then two frames for its handlers, then stopped again */
async function withScripts(ctx: StatesCtx, fn: () => Promise<unknown>) {
  if (ctx.scriptsOff) { await fn(); return; }
  if (ctx.frozen) await ctx.cdp.send("Emulation.setScriptExecutionDisabled", { value: false });
  try {
    await fn();
    await ctx.page.evaluate("new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => r(0))))");
  } finally {
    if (ctx.frozen) await ctx.cdp.send("Emulation.setScriptExecutionDisabled", { value: true });
  }
}

export function diffStyle(base: Style, at: Style): Style {
  const d: Style = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  for (const k of Object.keys(base)) if (!(k in at)) d[k] = "unset";
  return d;
}
export function diffText(base: Style | undefined, at: Style | undefined): Style | null {
  if (!at || !base) return null;
  const d: Style = {};
  for (const [k, v] of Object.entries(at)) if (base[k] !== v) d[k] = v;
  return Object.keys(d).length ? d : null;
}
function overlay(cur: Style, diff: Style | undefined) {
  if (!diff) return;
  for (const [k, v] of Object.entries(diff)) {
    if (v === "unset") delete cur[k];
    else cur[k] = v;
  }
}
const sameMap = (a: Style | undefined, b: Style | undefined) => {
  const ka = Object.keys(a ?? {}), kb = Object.keys(b ?? {});
  return ka.length === kb.length && ka.every((k) => a![k] === b![k]);
};

export async function apply(ctx: StatesCtx, cond: Cond) {
  if (cond.dark) await ctx.page.emulateMedia({ colorScheme: "dark" });
  for (const o of cond.owners) {
    const forced = o.states.filter((s) => FORCED.has(s));
    if (forced.length) {
      await ctx.cdp.send("CSS.forcePseudoState", { nodeId: ctx.nodes.ids.get(o.id)!, forcedPseudoClasses: forced });
      // (v2.5) a control's parts take its forced states (::file-selector-button:hover under the control's hover)
      for (const p of ctx.nodes.parts?.get(o.id) ?? []) await ctx.cdp.send("CSS.forcePseudoState", { nodeId: p.nodeId, forcedPseudoClasses: forced });
    }
    for (const s of o.states) {
      beat(`apply ${o.id}:${s}`);
      if (FORCED.has(s)) continue;
      if (s === "user-invalid") { await userInvalid(ctx, o.id); continue; }
      const t = () => ctx.page.evaluate(([id, k]) => (window as any).__h2s.toggle(id, k), [o.id, plainState(s)] as const);
      if (OPEN.has(plainState(s))) await withScripts(ctx, t);
      else await t();
    }
  }
}
export async function revert(ctx: StatesCtx, cond: Cond) {
  beat(`revert ${cond.owners.map((o) => o.id + ":" + o.states.join(":")).join(" ")}`);
  for (const o of cond.owners) {
    if (!o.states.some((s) => FORCED.has(s))) continue;
    await ctx.cdp.send("CSS.forcePseudoState", { nodeId: ctx.nodes.ids.get(o.id)!, forcedPseudoClasses: [] });
    for (const p of ctx.nodes.parts?.get(o.id) ?? []) await ctx.cdp.send("CSS.forcePseudoState", { nodeId: p.nodeId, forcedPseudoClasses: [] });
  }
  if (opens(cond)) {
    // (v2.5) closed with the page's scripts (its toggle handlers put back what they did), then, frozen, every change to
    // the page since the open undone (an inline position a handler set and left)
    await withScripts(ctx, () => ctx.page.evaluate("window.__h2s.untoggle()"));
    await ctx.page.evaluate("window.__h2s.undoMutations()");
  } else await ctx.page.evaluate("window.__h2s.untoggle()");
  if (cond.dark) await ctx.page.emulateMedia({ colorScheme: "light" });
}
export const still = (ctx: StatesCtx) => ctx.page.evaluate("window.__h2s.still()");
/** The document timeline held (rate 0) or running (1). A motion's change is made with it held, so the transitions it
 *  starts stay at time 0 until motionStart pauses them, however long the change took: on a loaded machine a 0.2 s
 *  transition could finish before motionStart saw it, and t0 drew its end (states-raw study3-try-ma-118, lead
 *  msg_a6b2c306e6b4). H2F_MOTION_LAG (ms) waits that long after the change, as a loaded machine would (tests). */
export async function timeline(ctx: StatesCtx, rate: 0 | 1) {
  await ctx.cdp.send("Animation.setPlaybackRate", { playbackRate: rate });
}
export const motionLag = async () => {
  const ms = Number(process.env.H2F_MOTION_LAG ?? 0);
  if (ms > 0) await new Promise((ok) => setTimeout(ok, ms));
};

type Built = { style: Style; text: Style; pseudo: Record<string, { style: Style; text: Style; content?: string } | null> };
type SvgNow = { svg: string; transition: Style | null };
type Truth = { built: Record<string, Built>; texts: Record<string, Style>; svgs: Record<string, SvgNow>; attrs?: Record<string, Attrs>; layers?: Record<string, number | null>; parts?: Record<string, PartsEntry> };
/** (v2.5) what a control's parts differ by from the base's */
function partsDiff(base: Record<string, Part>, now: Record<string, Part>): PartsEntry | null {
  const out: PartsEntry = {};
  for (const name of new Set([...Object.keys(base), ...Object.keys(now)])) {
    const ds = diffStyle(base[name]?.style ?? {}, now[name]?.style ?? {});
    const dt = diffText(base[name]?.text ?? (now[name]?.text ? {} : undefined), now[name]?.text);
    const e: { style?: Style; text?: Style } = {};
    if (Object.keys(ds).length) e.style = ds;
    if (dt && Object.keys(dt).length) e.text = dt;
    if (e.style || e.text) out[name] = e;
  }
  return Object.keys(out).length ? out : null;
}
type AttrMap = Record<string, Record<string, string>>;

export async function resolveStates(
  ctx: StatesCtx,
  opts: { all?: boolean; ranges?: Array<{ min: number; max: number | null; at: number }>; setWidth?: (w: number) => Promise<void> } = {},
) {
  const { page, index } = ctx;
  const plan = (await page.evaluate("window.__h2s.plan()")) as {
    owners: Array<{ id: string; states: string[]; base: { checked: boolean | null; disabled: boolean | null; placeholderShown: boolean | null; open: boolean | null; modal: boolean | null; popoverOpen: boolean | null; indeterminate: boolean | null } }>;
    parts: number; unsupported: string[]; widthRules: number; dark: boolean; darkRule: boolean; darkScheme: boolean;
  };
  const tS = Date.now();
  if (process.env.H2F_TRACE) console.error(`trace states plan ${Date.now() - tS} ms ${"owners " + plan.owners.length + " parts " + plan.parts + " dark " + plan.dark}`);
  const parent = new Map<string, string>();
  const walk = (n: any) => {
    for (const k of n.children ?? []) if (k.id) { parent.set(k.id, n.id); walk(k); }
  };
  walk(ctx.root);
  const ancestors = (id: string) => {
    const out: string[] = [];
    for (let p = parent.get(id); p; p = parent.get(p)) out.unshift(p);
    return out;
  };
  // (v2.2) the svgs, each with its ancestors: one a condition reaches (itself or above it) is drawn again under it
  const svgUp = new Map<string, string[]>();
  for (const n of index.values()) if (n?.tag === "svg" && !String(n.id).includes("::")) svgUp.set(n.id, ancestors(n.id));
  // ids under an element that carry text (inherited text changes land on them), pseudo-elements included
  const textBelow = (id: string, into: Set<string>) => {
    const n = index.get(id);
    if (!n) return;
    if (n.text) into.add(id);
    for (const p of Object.values(n.pseudo ?? {}) as any[]) if (p.text) into.add(p.id);
    for (const k of n.children ?? []) if (k.id) textBelow(k.id, into);
  };

  // computed-style hashes at rest and under the dark scheme alone: the reference an element is checked against
  const sigsOf = async (ids: string[] | null) => (await page.evaluate((i) => (window as any).__h2s.sigs(i), ids)) as Record<string, number>;
  const baseSig = await sigsOf(null);
  const schemeReach = plan.dark ? ((await page.evaluate("window.__h2s.schemeIds()")) as string[]) : [];
  let darkSig: Record<string, number> | null = null;
  let cascades = 0, skipped = 0;
  const truth = async (cond: Cond, extra: Iterable<string>, ref: Record<string, number> = baseSig): Promise<Truth> => {
    const pis = (await page.evaluate((o) => (window as any).__h2s.partsFor(o), cond.owners)) as number[];
    await page.evaluate((p) => (window as any).__h2s.snapParts(p), pis);
    // (v2.5) an open state: the page's scripts run, so any element may change; its attrs are compared too
    const opening = opens(cond);
    const attrs0 = opening ? ((await page.evaluate("window.__h2s.attrSnap()")) as AttrMap) : null;
    await apply(ctx, cond);
    await still(ctx);
    const attrs1 = opening ? ((await page.evaluate("window.__h2s.attrSnap()")) as AttrMap) : null;
    // (v2.5) and the top layer: an element that enters it, leaves it (null) or moves in it
    let layers: Record<string, number | null> | undefined;
    if (opening && ctx.topLayer) {
      const now = await ctx.topLayer();
      layers = {};
      for (const id of ctx.nodes.ids.keys()) {
        const was = index.get(id)?.layer ?? null, is = now.get(id) ?? null;
        if (was !== is) layers[id] = is;
      }
    }
    const delta = (await page.evaluate((p) => (window as any).__h2s.deltaParts(p), pis)) as Array<[string, string[]]>;
    const affected = new Set<string>(cond.owners.map((o) => o.id));
    for (const [id] of delta) affected.add(id);
    for (const id of extra) affected.add(id.replace(/::.*$/, ""));
    // the scheme alone can reach any element; a condition under it is checked against the scheme alone (ref darkSig), so
    // only what its owners' states reach can differ from that (M4: a Tailwind dark: page has hundreds of such conditions)
    const darkAlone = cond.dark && !cond.owners.length;
    if (darkAlone || opening) for (const id of ctx.nodes.ids.keys()) affected.add(id);
    if (cond.dark && !cond.owners.length) darkSig = await sigsOf(null);
    // an element is cascaded unless its computed values are the reference's and no state rule (or, under the dark
    // scheme, no scheme rule) starts or stops reaching it, and no part of a combined key has an entry for it
    const keep = new Set([...extra].map((id) => id.replace(/::.*$/, "")));
    for (const [id] of delta) keep.add(id);
    if (darkAlone) for (const id of schemeReach) keep.add(id);
    const cand = [...affected].filter((id) => ctx.nodes.ids.has(id));
    const now = await sigsOf(cand);
    const raw: Record<string, any> = {};
    for (const id of cand) {
      if (now[id] === ref[id] && !keep.has(id)) { skipped++; continue; }
      raw[id] = await ctx.matchedFor(id);
      cascades++;
    }
    const built = (await page.evaluate((r) => (window as any).__h2s.buildSome(r), raw)) as Record<string, Built>;
    const below = new Set<string>();
    for (const id of affected) textBelow(id, below);
    const texts = (await page.evaluate((ids) => (window as any).__h2s.textsOf(ids), [...below])) as Record<string, Style>;
    const svgCand = [...svgUp].filter(([id, up]) => affected.has(id) || up.some((a) => affected.has(a))).map(([id]) => id);
    const svgs = svgCand.length ? ((await page.evaluate((i) => (window as any).__h2f.svgOf(i), svgCand)) as Record<string, SvgNow>) : {};
    if (ctx.platform) await ctx.platform(below);
    // (v2.5) the parts of the controls the condition reaches
    let parts: Record<string, PartsEntry> | undefined;
    if (ctx.readParts && ctx.nodes.parts?.size) {
      for (const id of affected) {
        const list = ctx.nodes.parts.get(id);
        if (!list) continue;
        const d = partsDiff(index.get(id)?.parts ?? {}, await ctx.readParts(id, list));
        if (d) (parts ??= {})[id] = d;
      }
    }
    await revert(ctx, cond);
    await still(ctx);
    let attrs: Record<string, Attrs> | undefined;
    if (attrs0 && attrs1) {
      attrs = {};
      for (const [id, a1] of Object.entries(attrs1)) {
        const a0 = attrs0[id] ?? {};
        const d: Attrs = {};
        for (const [k, v] of Object.entries(a1)) if (a0[k] !== v) d[k] = v;
        for (const k of Object.keys(a0)) if (!(k in a1)) d[k] = null;
        if (Object.keys(d).length) attrs[id] = d;
      }
    }
    if (process.env.H2F_TRACE === "2") console.error(`trace truth ${cond.key} affected ${affected.size} cand ${cand.length} cascaded ${Object.keys(raw).length} below ${below.size}`);
    return { built, texts, svgs, attrs, layers, parts };
  };

  // a ::before/::after that only a condition brings: listed with base content none (FORMAT v2)
  const conditionalPseudo = (id: string, which: string) => {
    const node = index.get(id);
    const p = { id: `${id}::${which}`, tag: `::${which}`, name: null, attrs: {}, style: { content: "none" }, children: [], states: {}, ranges: [] };
    node.pseudo = { ...(node.pseudo ?? {}), [which]: p };
    index.set(p.id, p);
    created.push(p.id);
    return p;
  };
  const created: string[] = [];

  // what a truth says per id, as effective style/text (full), and as entries (differences from the base)
  const effectiveOf = (t: Truth) => {
    const eff = new Map<string, { style?: Style; text?: Style; svg?: SvgNow; attrs?: Attrs; layer?: number | null; parts?: PartsEntry }>();
    for (const [id, b] of Object.entries(t.built)) {
      const node = index.get(id);
      if (!node) continue;
      eff.set(id, { style: b.style, text: node.text ? b.text : undefined });
      for (const which of ["before", "after", "placeholder", "backdrop", "marker"]) {
        const cp = b.pseudo[which];
        if (cp === undefined) continue;
        const pid = `${id}::${which}`;
        let bp = index.get(pid);
        if (cp && !bp && which !== "placeholder") bp = conditionalPseudo(id, which);
        if (!bp) continue;
        if (!cp) eff.set(pid, { style: { ...bp.style, content: "none" }, text: bp.text });
        else eff.set(pid, { style: cp.style, text: bp.text ? cp.text : (cp.content ?? "").trim() ? cp.text : undefined });
      }
    }
    for (const [id, txt] of Object.entries(t.texts)) {
      const node = index.get(id);
      if (!node?.text) continue;
      const e = eff.get(id);
      if (e) e.text = txt;
      else eff.set(id, { text: txt });
    }
    for (const [id, s] of Object.entries(t.svgs ?? {})) {
      const e = eff.get(id);
      if (e) e.svg = s;
      else eff.set(id, { svg: s });
    }
    for (const [id, a] of Object.entries(t.attrs ?? {})) {
      if (!index.has(id)) continue;
      const e = eff.get(id);
      if (e) e.attrs = a;
      else eff.set(id, { attrs: a });
    }
    for (const [id, n] of Object.entries(t.layers ?? {})) {
      if (!index.has(id)) continue;
      const e = eff.get(id);
      if (e) e.layer = n;
      else eff.set(id, { layer: n });
    }
    for (const [id, d] of Object.entries(t.parts ?? {})) {
      if (!index.has(id)) continue;
      const e = eff.get(id);
      if (e) e.parts = d;
      else eff.set(id, { parts: d });
    }
    return eff;
  };
  const entryOf = (id: string, e: { style?: Style; text?: Style; svg?: SvgNow; attrs?: Attrs; layer?: number | null; parts?: PartsEntry }): Entry | null => {
    const node = index.get(id);
    const out: Entry = {};
    if (e.style) {
      const d = diffStyle(node.style, e.style);
      if (Object.keys(d).length) out.style = d;
    }
    if (e.text) {
      const d = node.text ? diffText(node.text, e.text) : e.text;
      if (d && Object.keys(d).length) out.text = d;
    }
    // (v2.2) an svg drawn otherwise under the condition: its whole markup, and the longest transition its inside carries
    // as the svg's transition-* (unless the entry gives the svg one of its own)
    if (e.svg && typeof node.svg === "string" && e.svg.svg !== node.svg) {
      out.svg = e.svg.svg;
      for (const [k, v] of Object.entries(e.svg.transition ?? {})) if (node.style[k] !== v && out.style?.[k] === undefined) (out.style ??= {})[k] = v;
    }
    // (v2.5) what an open state changes beyond style: the attrs that differ, null for one removed
    if (e.attrs && Object.keys(e.attrs).length) out.attrs = e.attrs;
    if (e.layer !== undefined) out.layer = e.layer;
    if (e.parts) out.parts = e.parts;
    return out.style || out.text || out.svg || out.attrs || out.layer !== undefined || out.parts ? out : null;
  };

  const conds = new Map<string, Cond>();
  const keyIds = new Map<string, Set<string>>();
  const put = (cond: Cond, id: string, e: Entry) => {
    index.get(id).states[cond.key] = e;
    conds.set(cond.key, cond);
    if (!keyIds.has(cond.key)) keyIds.set(cond.key, new Set());
    keyIds.get(cond.key)!.add(id);
  };
  // The emitter's layering for one element under a condition (FORMAT v2 composition), leaving out the entry the
  // condition's own key would hold: the scheme first, then the owners outermost first; a combined key already written
  // for the owner set, or for one owner's states, replaces the layering of that set.
  const layered = (id: string, cond: Cond) => {
    const node = index.get(id);
    const st = node.states ?? {};
    const style: Style = { ...node.style };
    const text: Style | undefined = node.text ? { ...node.text } : undefined;
    const add = (k: string) => {
      const e = k === cond.key ? null : st[k];
      if (!e) return;
      overlay(style, e.style);
      if (text) overlay(text, e.text);
    };
    if (cond.dark) add("scheme:dark");
    if (!cond.owners.length) return { style, text };
    const chain = condKey(cond.owners, false);
    if (chain !== cond.key && st[chain]) {
      add(chain);
      return { style, text };
    }
    for (const o of cond.owners) {
      const k = ownerKey(o);
      if (o.states.length > 1 && k !== cond.key && st[k]) add(k);
      else for (const s of o.states) add(`${o.id}:${s}`);
    }
    return { style, text };
  };
  // a combined condition: its entry where layering the parts differs from Chrome
  // under the dark scheme an element the condition leaves as dark alone has it says what layering says, unless the
  // condition has an entry for it; elsewhere, as at rest, unless a part has one
  const combine = async (cond: Cond, partKeys: string[]) => {
    const extra = new Set<string>();
    const underDark = cond.dark && cond.owners.length > 0 && darkSig !== null;
    for (const k of partKeys) if (!(underDark && k === "scheme:dark")) for (const id of keyIds.get(k) ?? []) extra.add(id);
    const eff = effectiveOf(await truth(cond, extra, underDark ? darkSig! : baseSig));
    let n = 0;
    for (const [id, e] of eff) {
      const l = layered(id, cond);
      const styleSame = !e.style || sameMap(l.style, e.style);
      const textSame = !e.text || !l.text || sameMap(l.text, e.text);
      if (styleSame && textSame) continue;
      const entry = entryOf(id, { style: e.style ?? l.style, text: e.text ?? l.text });
      if (entry) { put(cond, id, entry); n++; }
    }
    return n;
  };

  const stats = { owners: plan.owners.length, singles: 0, combos: 0, chains: 0, dark: 0, darkCombos: 0, conditions: 0, cascades: 0, skipped: 0 };
  const tokenOf = (o: (typeof plan.owners)[number], s: string) => {
    if (s === "checked" && o.base.checked) return "not(:checked)";
    if (s === "disabled" && o.base.disabled) return "not(:disabled)";
    if (s === "placeholder-shown" && o.base.placeholderShown) return "not(:placeholder-shown)";
    if (s === "open" && o.base.open) return "not(:open)";
    if (s === "modal" && o.base.modal) return "not(:modal)";
    if (s === "popover-open" && o.base.popoverOpen) return "not(:popover-open)";
    if (s === "indeterminate" && o.base.indeterminate) return "not(:indeterminate)";
    return s;
  };
  // 1. one owner, one state
  for (const o of plan.owners) {
    for (const s of o.states) {
      const owners = [{ id: o.id, states: [tokenOf(o, s)] }];
      const cond: Cond = { key: condKey(owners, false), owners, dark: false };
      stats.conditions++;
      const eff = effectiveOf(await truth(cond, []));
      for (const [id, e] of eff) {
        const entry = entryOf(id, e);
        if (entry) put(cond, id, entry);
      }
      if (conds.has(cond.key)) stats.singles++;
    }
  }
  if (process.env.H2F_TRACE) console.error(`trace states singles ${Date.now() - tS} ms ${"conditions " + stats.conditions + " cascades " + cascades + " skipped " + skipped}`);
  const owns = new Map(plan.owners.map((o) => [o.id, new Set(o.states)]));
  // 2. one owner, the states that come together: press (hover:active), keyboard focus (focus:focus-visible)
  for (const o of plan.owners) {
    for (const pair of [["hover", "active"], ["focus", "focus-visible"]]) {
      if (!pair.every((s) => owns.get(o.id)!.has(s))) continue;
      const owners = [{ id: o.id, states: pair }];
      const cond: Cond = { key: condKey(owners, false), owners, dark: false };
      stats.conditions++;
      if (await combine(cond, pair.map((s) => `${o.id}:${s}`))) stats.combos++;
    }
  }
  if (process.env.H2F_TRACE) console.error(`trace states pairs ${Date.now() - tS} ms ${"conditions " + stats.conditions + " cascades " + cascades}`);
  // 3. nested owners (lead's amendment): a pointer hovers (presses) the owner and its ancestors
  for (const o of plan.owners) {
    for (const press of [false, true]) {
      const want = press ? ["hover", "active"] : ["hover"];
      if (!owns.get(o.id)!.has(press ? "active" : "hover")) continue;
      const chain = [...ancestors(o.id), o.id]
        .map((id) => ({ id, states: want.filter((s) => owns.get(id)?.has(s)) }))
        .filter((x) => x.states.length);
      if (chain.length < 2) continue;
      const cond: Cond = { key: condKey(chain, false), owners: chain, dark: false };
      if (conds.has(cond.key)) continue;
      stats.conditions++;
      const partKeys = chain.flatMap((x) => [ownerKey(x), ...x.states.map((s) => `${x.id}:${s}`)]);
      if (await combine(cond, partKeys)) stats.chains++;
    }
  }
  if (process.env.H2F_TRACE) console.error(`trace states chains ${Date.now() - tS} ms ${"conditions " + stats.conditions + " cascades " + cascades}`);
  // 4. the dark scheme, and each condition under it where layering differs
  if (plan.dark && !ctx.noDark) {
    const cond: Cond = { key: "scheme:dark", owners: [], dark: true };
    stats.conditions++;
    const eff = effectiveOf(await truth(cond, []));
    for (const [id, e] of eff) {
      const entry = entryOf(id, e);
      if (entry) put(cond, id, entry);
    }
    if (conds.has("scheme:dark")) stats.dark++;
    for (const c of [...conds.values()]) {
      if (c.dark) continue;
      const dc: Cond = { key: condKey(c.owners, true), owners: c.owners, dark: true };
      stats.conditions++;
      if (await combine(dc, ["scheme:dark", c.key])) stats.darkCombos++;
    }
  }
  if (process.env.H2F_TRACE) console.error(`trace states dark ${Date.now() - tS} ms ${"conditions " + stats.conditions + " cascades " + cascades}`);
  // 5. (M4) range × state: in each other width range, every condition written at the base (and each owner × state
  // only that range has) is resolved again at the range's width; an element keeps, as the range entry's states, what
  // Chrome gives there that the composition (compose.ts) does not. Elements with an entry the condition layers are
  // cascaded again; the rest by the same computed-hash test as at the base (the range's rest is the reference).
  const rangeStats = { ranges: 0, conditions: 0, entries: 0, keys: 0, cascades: 0 };
  if (opts.ranges?.length && opts.setWidth) {
    const baseConds = [...conds.values()];
    const c0 = cascades;
    // a condition under the scheme is checked against the scheme alone (resolved first in each range): the scheme's
    // entries are not its parts there
    const partKeysOf = (cond: Cond) => {
      const out = [cond.key];
      if (cond.dark && !cond.owners.length) out.push("scheme:dark");
      if (cond.owners.length > 1) out.push(condKey(cond.owners, false));
      for (const o of cond.owners) out.push(ownerKey(o), ...o.states.map((s) => `${o.id}:${s}`));
      return out;
    };
    const darkOnly: Cond = { key: "scheme:dark", owners: [], dark: true };
    for (const r of opts.ranges) {
      await opts.setWidth(r.at);
      await still(ctx);
      rangeStats.ranges++;
      const refR = await sigsOf(null);
      let darkR: Record<string, number> | null = null;
      let schemeR: string[] = [];
      if (plan.dark) {
        schemeR = (await page.evaluate("window.__h2s.schemeIds()")) as string[];
        await apply(ctx, darkOnly);
        await still(ctx);
        darkR = await sigsOf(null);
        await revert(ctx, darkOnly);
        await still(ctx);
      }
      // the conditions at this width, in the base's order (singles, pairs, chains, the scheme, each under the scheme):
      // every key written at the base, and those this range's own state rules make
      const planR = (await page.evaluate("window.__h2s.plan()")) as typeof plan;
      const ownsR = new Map(planR.owners.map((o) => [o.id, new Set(o.states)]));
      const kind = (c: Cond) => (c.dark ? (c.owners.length ? 4 : 3) : c.owners.length > 1 ? 2 : c.owners[0]!.states.length > 1 ? 1 : 0);
      const byKey = new Map<string, Cond>();
      for (const c of baseConds) byKey.set(c.key, c);
      const want = (owners: OwnerSpec[]) => {
        const key = condKey(owners, false);
        if (!byKey.has(key)) byKey.set(key, { key, owners, dark: false });
      };
      for (const o of planR.owners) for (const s of o.states) want([{ id: o.id, states: [tokenOf(o, s)] }]);
      for (const o of planR.owners) {
        for (const pair of [["hover", "active"], ["focus", "focus-visible"]]) if (pair.every((s) => ownsR.get(o.id)!.has(s))) want([{ id: o.id, states: pair }]);
        for (const press of [false, true]) {
          const st2 = press ? ["hover", "active"] : ["hover"];
          if (!ownsR.get(o.id)!.has(press ? "active" : "hover")) continue;
          const chain = [...ancestors(o.id), o.id].map((id) => ({ id, states: st2.filter((s) => ownsR.get(id)?.has(s)) })).filter((x) => x.states.length);
          if (chain.length >= 2) want(chain);
        }
      }
      if ((planR.dark || plan.dark) && !ctx.noDark) byKey.set("scheme:dark", byKey.get("scheme:dark") ?? darkOnly);
      const list = [...byKey.values()].sort((a, b) => kind(a) - kind(b));
      // each condition under the scheme, once the plain ones are known: those with an entry at the base or here
      const underDark = () => {
        if (!(planR.dark || plan.dark) || ctx.noDark) return [];
        const out: Cond[] = [];
        for (const c of [...conds.values()]) {
          if (c.dark) continue;
          const key = condKey(c.owners, true);
          if (!list.some((x) => x.key === key)) out.push({ key, owners: c.owners, dark: true });
        }
        return out;
      };
      const runCond = async (cond: Cond) => {
        rangeStats.conditions++;
        const extra = new Set<string>();
        for (const k of partKeysOf(cond)) for (const id of keyIds.get(k) ?? []) extra.add(id);
        if (cond.dark && !cond.owners.length) for (const id of schemeR) extra.add(id);
        const eff = effectiveOf(await truth(cond, extra, cond.dark && cond.owners.length ? darkR! : refR));
        for (const [id, e] of eff) {
          const node = index.get(id);
          if (!node) continue;
          const comp = composeAt(node, r.at, cond.key);
          const ds = e.style ? diffStyle(comp.style, e.style) : {};
          // (v2.2) an svg's entry carries the longest transition its inside has as the svg's transition-* (entryOf): where
          // the composition holds that (an entry with the svg's markup), the svg's own computed transition-* is not
          // compared with it: the inside's is written only where it differs; the svg's own change, where it has one, wins (lead msg_853d838bc89b: svg-states e6 got all
          // four unset at 1000 px and up though its path's 0.3 s fill transition runs there as at 390)
          for (const [k, v] of Object.entries((e as any).svg?.transition ?? {})) {
            if (ds[k] !== "unset") continue;
            if (comp.style[k] === v) delete ds[k];
            else ds[k] = v as string;
          }
          const dt = e.text ? (comp.text ? diffText(comp.text, e.text) : e.text) : null;
          if (!Object.keys(ds).length && !dt) continue;
          let re = (node.ranges ?? []).find((x: any) => x.min === r.min && x.max === r.max);
          if (!re) {
            re = { min: r.min, max: r.max, style: {} };
            node.ranges = [...(node.ranges ?? []), re].sort((a: any, b: any) => a.min - b.min);
          }
          const entry: Entry = {};
          if (Object.keys(ds).length) entry.style = ds;
          if (dt) entry.text = dt;
          re.states = { ...(re.states ?? {}), [cond.key]: entry };
          if (!conds.has(cond.key)) {
            conds.set(cond.key, cond);
            rangeStats.keys++;
          }
          if (!keyIds.has(cond.key)) keyIds.set(cond.key, new Set());
          keyIds.get(cond.key)!.add(id);
          rangeStats.entries++;
        }
      };
      if (process.env.H2F_TRACE) console.error(`trace states range ${r.at}: ${list.length} conditions`);
      for (const cond of list) await runCond(cond);
      for (const cond of underDark()) await runCond(cond);
    }
    rangeStats.cascades = cascades - c0;
    if (process.env.H2F_TRACE) console.error(`trace states ranges ${Date.now() - tS} ms ${JSON.stringify(rangeStats)}`);

  }
  const stateIndex: Record<string, string[]> = {};
  const order = (a: string, b: string) => {
    const na = (s: string) => s.split("::")[0]!.slice(1).split(" ")[0];
    return Number(na(a)) - Number(na(b)) || a.localeCompare(b);
  };
  for (const [k, ids] of keyIds) stateIndex[k] = [...ids].sort(order);
  stats.cascades = cascades;
  stats.skipped = skipped;
  return { plan, conds, stateIndex, stats: { ...stats, range: rangeStats }, created };
}

/** The motion each condition starts, and the leaving motion where the transitions differ. Measured at the base width
 *  and, given the page's other width ranges, at each of them: a range can change a transition's duration or start one
 *  the base width has none of. ms is the base width's sampling; msAt holds, per oracle width, the times where that
 *  width's range samples otherwise (lead msg_c2bdb0dfbdd1: 0 to 400 ms from 1000 px up on nav-underline). */
export async function detectMotion(
  ctx: StatesCtx,
  conds: Map<string, Cond>,
  parked: Array<{ id: string; name: string; timing: any }>,
  wide?: { ranges: Array<{ min: number; max: number | null; at: number }>; setWidth: (w: number) => Promise<void>; base: number; widths: number[] },
) {
  const motion: Motion[] = [];
  const msOf = (span: number) => PCTS.map((p) => Math.round(span * p * 10) / 1000);
  // the spans one width gives, per key (the leaving one as key~out)
  const measure = async (range: { min: number; max: number | null } | null) => {
    const spans = new Map<string, number>();
    for (const [key, cond] of conds) {
      await timeline(ctx, 0);
      await apply(ctx, cond);
      await motionLag();
      const m = (await ctx.page.evaluate("window.__h2s.motionStart()")) as { count: number; span: number };
      await timeline(ctx, 1);
      await ctx.page.evaluate("window.__h2s.motionEnd(false)");
      spans.set(key, m.count ? m.span : 0);
      // leaving: measured where the state's transition-* differs from the base's (or, in a range, the range's)
      const differs = [...ctx.index.values()].some((n: any) => {
        const own = (e: any) => e?.style && Object.keys(e.style).some((k) => k.startsWith("transition-"));
        if (own(n.states?.[key])) return true;
        const r = range ? (n.ranges ?? []).find((x: any) => x.min === range.min && x.max === range.max) : null;
        return !!r && (own(r.states?.[key]) || (r.style && Object.keys(r.style).some((k) => k.startsWith("transition-")) && !!n.states?.[key]));
      });
      if (differs) {
        await still(ctx);
        await timeline(ctx, 0);
        await revert(ctx, cond);
        await motionLag();
        const o = (await ctx.page.evaluate("window.__h2s.motionStart()")) as { count: number; span: number };
        await timeline(ctx, 1);
        await ctx.page.evaluate("window.__h2s.motionEnd(false)");
        spans.set(`${key}~out`, o.count ? o.span : 0);
      } else await revert(ctx, cond);
      await still(ctx);
    }
    return spans;
  };
  const base = await measure(null);
  const others: Array<{ range: { min: number; max: number | null; at: number }; spans: Map<string, number> }> = [];
  if (wide?.ranges.length) {
    for (const range of wide.ranges) {
      await wide.setWidth(range.at);
      await still(ctx);
      others.push({ range, spans: await measure(range) });
    }
    // a leaving motion written for one width is measured at every width (where it equals the entering one too)
    const outKeys = new Set([base, ...others.map((o) => o.spans)].flatMap((m) => [...m.keys()].filter((k) => k.endsWith("~out"))));
    const fill = async (spans: Map<string, number>) => {
      for (const k of outKeys) {
        if (spans.has(k)) continue;
        const cond = conds.get(k.slice(0, -4))!;
        await apply(ctx, cond);
        await still(ctx);
        await timeline(ctx, 0);
        await revert(ctx, cond);
        await motionLag();
        const o = (await ctx.page.evaluate("window.__h2s.motionStart()")) as { count: number; span: number };
        await timeline(ctx, 1);
        await ctx.page.evaluate("window.__h2s.motionEnd(false)");
        spans.set(k, o.count ? o.span : 0);
        await still(ctx);
      }
    };
    for (const o of others) {
      if ([...outKeys].every((k) => o.spans.has(k))) continue;
      await wide.setWidth(o.range.at);
      await still(ctx);
      await fill(o.spans);
    }
    await wide.setWidth(wide.base);
    await still(ctx);
    await fill(base);
  }
  const spanAt = (key: string, w: number) => {
    const o = others.find((x) => w >= x.range.min && (x.range.max === null || w <= x.range.max));
    return (o ? o.spans : base).get(key) ?? 0;
  };
  // in the order of the conditions, each key's entering motion before its leaving one
  for (const key of conds.keys()) {
    for (const k of [key, `${key}~out`]) {
      const s0 = base.get(k) ?? 0;
      const moving = s0 > 0 || others.some((o) => (o.spans.get(k) ?? 0) > 0);
      if (!moving) continue;
      const ms = msOf(s0);
      const msAt: Record<number, number[]> = {};
      for (const w of wide?.widths ?? []) {
        const at = msOf(spanAt(k, w));
        if (at.some((v, i) => v !== ms[i])) msAt[w] = at;
      }
      const m: Motion = { key: k, kind: "transition", ms, cond: key, ...(k !== key ? { out: true } : {}) };
      if (Object.keys(msAt).length) m.msAt = msAt;
      motion.push(m);
    }
  }
  const byEl = new Map<string, { names: string[]; span: number }>();
  for (const p of parked) {
    const span = Math.max(0, (p.timing.delay ?? 0) + (p.timing.duration ?? 0));
    const cur = byEl.get(p.id) ?? { names: [], span: 0 };
    cur.names.push(p.name);
    cur.span = Math.max(cur.span, span);
    byEl.set(p.id, cur);
  }
  for (const [id, a] of byEl) if (a.span > 0) motion.push({ key: `anim:${id}`, kind: "animation", name: a.names.join(", "), ms: msOf(a.span), anim: id });
  return motion;
}
