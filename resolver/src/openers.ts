/**
 * (v2.5, G1) Openers: the elements whose click, on the page at rest, opens or closes a details, a dialog or a popover.
 *
 * Declared ones come from attributes (a details' summary, popovertarget, commandfor, a submit button of a dialog's form).
 * The rest are found by clicking, with trusted mouse input at the element's centre once it is scrolled into view, every
 * element with a click, mousedown, mouseup, pointerdown or pointerup listener of its own (CDP DOMDebugger), and every
 * pressable-looking element under an element (document, window) whose listener may delegate. The clicks run on a second
 * copy of the page at rest, its scripts on for each click, navigation (204), new windows and JS dialogs refused. After a
 * click the copy is put back: open states as they were (scripts on, so the page's handlers close what they opened), then,
 * frozen, every DOM change undone and its scroll, focus, checked boxes and address as they were.
 *
 * Closers (FORMAT v2.5, the way back): for each open state, from the copy put into it, the declared ones and the clicks
 * (candidates inside the element, its openers, two points outside it) that bring the element back to rest.
 * The census (M6): for each click at rest, what it changed beyond the open states (probeDiff), in trace.
 */
import { beat } from "./progress.ts";
import { createHash } from "node:crypto";
import type { CDPSession, Page } from "playwright-core";

export type Openers = Record<string, string[]>;
export type OpenerStats = { closers?: CloserStats; declared: number; own: number; delegated: number; candidates: number; clicked: number; covered: number; capped: number; drift: number; ms: number; loadMs?: number };
export type Census = { kinds: Record<string, number>; ids: string[]; touched: number; names: string[]; samples?: string[] };
export type OpenerProbe = {
  openers: Openers; closers?: Openers; dialogKinds: Record<string, string[]>; stats: OpenerStats; notes: string[];
  trace?: Array<{ id: string; at: { x: number; y: number; desc?: string } | null; keys?: string[]; diff?: Census | null }>;
  /** the stamped elements of the copy: their count and the sha1 of their tags in order, to match a page.json */
  sig?: { count: number; tags: string };
};
export type CloserStats = { states: number; entered: number; declared: number; clicked: number; points: number; ms: number };

const CLICKISH = new Set(["click", "mousedown", "mouseup", "pointerdown", "pointerup"]);
const frames = (pg: Page) => pg.evaluate("new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => r(0))))");

const ORDER = (a: string, b: string) => {
  const k = (s: string) => (s === "outside" ? [1e9, 2] : [Number(s.replace(/^e(\d+).*$/, "$1")), s.includes("::") ? 1 : 0]);
  const [x, y] = [k(a), k(b)];
  return x[0]! - y[0]! || x[1]! - y[1]!;
};

export async function probeOpeners(pg: Page, pc: CDPSession, frozen: boolean, limit = 300, withClosers = true): Promise<OpenerProbe> {
  const t0 = Date.now();
  const notes: string[] = [];
  const found = new Map<string, Set<string>>();
  const put = (key: string, id: string) => { if (!found.has(key)) found.set(key, new Set()); found.get(key)!.add(id); };
  const declared = (await pg.evaluate("window.__h2s.declaredOpeners()")) as Array<{ id: string; key: string }>;
  for (const d of declared) put(d.key, d.id);

  // listeners of their own: window, document and every stamped element
  const group = "h2f-openers";
  const { result: arr } = (await pc.send("Runtime.evaluate", { expression: "[window, document, ...document.querySelectorAll('[data-h2f-id]')]", objectGroup: group })) as any;
  const own: number[] = [];
  // an element with an inline handler attribute is not asked: asking compiles the handler, which fails while the page's
  // scripts are stopped and leaves it dead for the click (the attribute makes it a candidate in the page)
  const inline = new Set((await pg.evaluate("[window, document, ...document.querySelectorAll('[data-h2f-id]')].flatMap((e, i) => e.attributes && [...e.attributes].some((a) => /^on/i.test(a.name)) ? [i] : [])")) as number[]);
  try {
    const { result: props } = (await pc.send("Runtime.getProperties", { objectId: arr.objectId, ownProperties: true })) as any;
    const objs: Array<[number, string]> = props.filter((p: any) => /^\d+$/.test(p.name) && p.value?.objectId).map((p: any) => [Number(p.name), p.value.objectId]);
    for (const [i, objectId] of objs) {
      if (inline.has(i)) continue;
      const { listeners } = (await pc.send("DOMDebugger.getEventListeners", { objectId, depth: 0 })) as any;
      if (listeners.some((l: any) => CLICKISH.has(l.type))) own.push(i);
    }
  } finally {
    await pc.send("Runtime.releaseObjectGroup", { objectGroup: group }).catch(() => {});
  }
  const cand = (await pg.evaluate(([o, d, n]) => (window as any).__h2s.openerCandidates(o, d, n), [own, declared.map((d) => d.id), limit] as const)) as { ids: string[]; total: number; own: number; delegated: number };

  let clicked = 0, covered = 0, drift = 0;
  const trace: NonNullable<OpenerProbe["trace"]> = [];
  const scripts = (on: boolean) => (frozen ? pc.send("Emulation.setScriptExecutionDisabled", { value: !on }) : Promise.resolve());
  await pg.evaluate("window.__h2s.probeBegin()");
  for (const id of cand.ids) {
    beat(`opener probe: click ${id}`);
    const at = (await pg.evaluate((i) => (window as any).__h2s.probeAim(i), id)) as { x: number; y: number } | null;
    trace.push({ id, at });
    if (!at) {
      covered++;
      await pg.evaluate("window.__h2s.probeReset()");
      continue;
    }
    await pg.evaluate("window.__h2s.probeWatch()");
    await scripts(true);
    try {
      await pc.send("Input.dispatchMouseEvent", { type: "mouseMoved", x: at.x, y: at.y });
      await pc.send("Input.dispatchMouseEvent", { type: "mousePressed", x: at.x, y: at.y, button: "left", buttons: 1, clickCount: 1 });
      await pc.send("Input.dispatchMouseEvent", { type: "mouseReleased", x: at.x, y: at.y, button: "left", buttons: 0, clickCount: 1 });
      await frames(pg);
      await pg.waitForTimeout(30);
      clicked++;
      const keys = (await pg.evaluate("window.__h2s.probeRead()")) as string[];
      trace[trace.length - 1]!.keys = keys;
      trace[trace.length - 1]!.diff = (await pg.evaluate("window.__h2s.probeDiff()")) as Census | null;
      for (const key of keys) put(key, id);
      await pg.evaluate("window.__h2s.probeClose()");
      await frames(pg);
    } finally {
      await scripts(false);
    }
    const r = (await pg.evaluate("window.__h2s.probeReset()")) as { left: number };
    if (r.left) drift++;
  }
  if (drift) notes.push(`openers: ${drift} click(s) left an open state that would not close`);
  if (cand.total > cand.ids.length) notes.push(`openers: ${cand.total} candidates, the first ${cand.ids.length} clicked`);

  // document order of the ids, by their number
  const num = (id: string) => Number(id.replace(/^e/, ""));
  const openers: Openers = {};
  for (const key of [...found.keys()].sort((a, b) => num(a.split(":")[0]!) - num(b.split(":")[0]!) || (a < b ? -1 : 1))) openers[key] = [...found.get(key)!].sort((a, b) => num(a) - num(b));
  // a dialog closed at rest: modal where a click leaves it modal, open where it leaves it open and not modal
  const dialogKinds: Record<string, string[]> = {};
  for (const key of Object.keys(openers)) {
    const m = /^(e\d+):(modal|open)$/.exec(key);
    if (!m) continue;
    const isDialog = (await pg.evaluate((i) => (window as any).__h2s.isDialog(i), m[1]!)) as boolean;
    if (isDialog) (dialogKinds[m[1]!] ??= []).push(m[2]!);
  }
  for (const k of Object.values(dialogKinds)) k.sort((a, b) => (a === "modal" ? -1 : b === "modal" ? 1 : 0));

  // closers: each open state entered (scripts on, as the states pass does), then each candidate clicked from it
  let closers: Openers | undefined, cstats: CloserStats | undefined;
  if (withClosers) {
    const c0 = Date.now();
    const got = new Map<string, Set<string>>();
    const putC = (key: string, id: string) => { if (!got.has(key)) got.set(key, new Set()); got.get(key)!.add(id); };
    const states = (await pg.evaluate((k) => (window as any).__h2s.openStates(k), dialogKinds)) as Array<{ id: string; kind: string; key: string }>;
    cstats = { states: states.length, entered: 0, declared: 0, clicked: 0, points: 0, ms: 0 };
    const enter = async (s: { id: string; kind: string }) => {
      await pg.evaluate("window.__h2s.probeWatch()");
      await scripts(true);
      await pg.evaluate(([i, k]) => (window as any).__h2s.toggle(i, k), [s.id, s.kind] as const);
      await frames(pg);
      await pg.waitForTimeout(30);
    };
    const leave = async () => {
      try {
        await pg.evaluate("window.__h2s.untoggle()");
        await pg.evaluate("window.__h2s.probeClose()");
        await frames(pg);
      } finally {
        await scripts(false);
      }
      await pg.evaluate("window.__h2s.probeReset()");
    };
    const press = async (x: number, y: number) => {
      await pc.send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
      await pc.send("Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", buttons: 1, clickCount: 1 });
      await pc.send("Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", buttons: 0, clickCount: 1 });
      await frames(pg);
      await pg.waitForTimeout(30);
    };
    for (const s of states) {
      await enter(s);
      const inState = ((await pg.evaluate("window.__h2s.probeRead()")) as string[]).includes(s.key);
      const plan = inState ? ((await pg.evaluate(([x, o, op]) => (window as any).__h2s.closerCandidates(x, o, op, 60), [s.id, own, openers[s.key] ?? []] as const)) as { ids: string[]; points: Array<{ x: number; y: number; label: string }> }) : null;
      const decl = inState ? ((await pg.evaluate((x) => (window as any).__h2s.declaredClosers(x), s.id)) as string[]) : [];
      await leave();
      if (!plan) { notes.push(`closers: ${s.key} could not be entered`); continue; }
      cstats.entered++;
      cstats.declared += decl.length;
      for (const d of decl) putC(s.key, d);
      for (const id of plan.ids) {
        await enter(s);
        const at = (await pg.evaluate((i) => (window as any).__h2s.probeAim(i), id)) as { x: number; y: number } | null;
        if (at) {
          await press(at.x, at.y);
          cstats.clicked++;
          if (await pg.evaluate((x) => (window as any).__h2s.probeBack(x), s.id)) putC(s.key, id);
        }
        await leave();
      }
      for (const p of plan.points) {
        await enter(s);
        const label = (await pg.evaluate(([x, px, py]) => (window as any).__h2s.pointLabel(x, px, py), [s.id, p.x, p.y] as const)) as string | null;
        if (label) {
          await press(p.x, p.y);
          cstats.points++;
          if (await pg.evaluate((x) => (window as any).__h2s.probeBack(x), s.id)) putC(s.key, label);
        }
        await leave();
      }
    }
    closers = {};
    for (const key of [...got.keys()].sort((a, b) => ORDER(a.split(":")[0]!, b.split(":")[0]!) || (a < b ? -1 : 1))) closers[key] = [...got.get(key)!].sort(ORDER);
    cstats.ms = Date.now() - c0;
  }
  const tags = (await pg.evaluate("[...document.querySelectorAll('[data-h2f-id]')].map((e) => e.localName).join(',')")) as string;
  const sig = { count: tags ? tags.split(",").length : 0, tags: createHash("sha1").update(tags).digest("hex").slice(0, 16) };
  return {
    openers, ...(closers ? { closers } : {}), dialogKinds, notes, trace, sig,
    stats: { ...(cstats ? { closers: cstats } : {}), declared: declared.length, own: cand.own, delegated: cand.delegated, candidates: cand.total, clicked, covered, capped: Math.max(0, cand.total - cand.ids.length), drift, ms: Date.now() - t0 },
  };
}
