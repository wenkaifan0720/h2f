// Wave 11 (Round 4 PR #61): <details>/<summary> edge cases & interactive <dialog> top-layer + ::backdrop.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string, opts: { widths?: number[]; states?: boolean; scheme?: "light" } = {}) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-w11-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, ...opts }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

const byName = (root: any) => {
  const out: Record<string, any> = {};
  const walk = (n: any) => {
    if (n.name) out[n.name] = n;
    for (const c of n.children ?? []) if (c.id) walk(c);
  };
  walk(root);
  return out;
};

test("implicit <summary>Details</summary> synthesized when <details> has no direct <summary>", () => {
  const page = read(`<!doctype html><style>
    details { color: rgb(10, 20, 30); }
    summary { color: rgb(255, 0, 0); }
  </style>
  <details layer-name=d1><p layer-name=p1>Hidden body</p></details>
  <details layer-name=d2><p layer-name=p2>Body before summary</p><summary layer-name=s2>Custom</summary></details>`);
  const n = byName(page.root);

  // d1 had no <summary> -> synthesized implicit UA <summary>Details</summary> at index 0.
  const d1Kids = n.d1.children.filter((c: any) => c.id);
  expect(d1Kids.length).toBe(2);
  const implicitSum = d1Kids[0];
  expect(implicitSum.tag).toBe("summary");
  expect(implicitSum.children).toEqual([{ text: "Details" }]);
  expect(implicitSum.style.display).toBe("list-item");
  expect(implicitSum.pseudo?.marker?.symbol).toBe("disclosure-closed");
  expect(implicitSum.pseudo?.marker?.position).toBe("inside");
  // UA shadow summary inherits details color and is not styled by author `summary` rule.
  expect(implicitSum.text?.color).toBe("rgb(10, 20, 30)");

  const d1Key = `${n.d1.id}:open`;
  expect(page.openers[d1Key]).toEqual([implicitSum.id]);
  expect(page.closers[d1Key]).toEqual([implicitSum.id]);
  expect(n.d1.states[d1Key]?.attrs).toEqual({ open: "" });
  expect(implicitSum.states[d1Key]?.style?.["list-style-type"]).toBe("disclosure-open");

  // d2 already has an explicit <summary> (after <p>) -> no implicit summary synthesized.
  const d2Summaries = n.d2.children.filter((c: any) => c.tag === "summary");
  expect(d2Summaries.length).toBe(1);
  expect(d2Summaries[0].id).toBe(n.s2.id);
  expect(n.s2.style.color).toBe("rgb(255, 0, 0)");
});

test("modal <dialog> activates :-internal-dialog-in-top-layer UA rules and ::backdrop pseudo-element", () => {
  const page = read(`<!doctype html><style>
    #dlg::backdrop {
      background-color: rgba(15, 23, 42, 0.6);
      backdrop-filter: blur(6px);
    }
  </style>
  <button layer-name=openBtn commandfor="dlg" command="show-modal">Open Modal</button>
  <dialog id="dlg" layer-name=dlg>
    <p>Modal content</p>
    <button layer-name=closeBtn commandfor="dlg" command="close">Close</button>
    <form method="dialog"><button layer-name=formClose>Submit Close</button></form>
  </dialog>`);
  const n = byName(page.root);
  const key = `${n.dlg.id}:modal`;

  // Closed at rest.
  expect(n.dlg.style.display).toBe("none");
  expect(n.dlg.style.position).toBe("absolute");

  // Modal state activates :-internal-dialog-in-top-layer rules.
  const modalState = n.dlg.states[key];
  expect(modalState).toBeDefined();
  expect(modalState.style.display).toBe("block");
  expect(modalState.style.position).toBe("fixed");
  expect(modalState.style.top).toBe("0px");
  expect(modalState.style.bottom).toBe("0px");
  expect(modalState.style["overflow-x"]).toBe("auto");
  expect(modalState.style["overflow-y"]).toBe("auto");
  expect(modalState.style["max-width"]).toContain("100%");
  expect(modalState.style["max-height"]).toContain("100%");
  expect(modalState.attrs).toEqual({ open: "" });

  // ::backdrop pseudo-element: display: none at rest, styled & fixed in :modal state.
  const bd = n.dlg.pseudo?.backdrop;
  expect(bd).toBeDefined();
  expect(bd.style).toEqual({ display: "none" });
  const bdModal = bd.states[key]?.style;
  expect(bdModal).toBeDefined();
  expect(bdModal.display).toBe("unset");
  expect(bdModal.position).toBe("fixed");
  expect(bdModal.top).toBe("0px");
  expect(bdModal.right).toBe("0px");
  expect(bdModal.bottom).toBe("0px");
  expect(bdModal.left).toBe("0px");
  expect(bdModal["background-color"]).toBe("rgba(15, 23, 42, 0.6)");
  expect(bdModal["backdrop-filter"]).toBe("blur(6px)");

  // Openers & closers wired cleanly.
  expect(page.openers[key]).toEqual([n.openBtn.id]);
  expect(page.closers[key]).toContain(n.closeBtn.id);
  expect(page.closers[key]).toContain(n.formClose.id);
});

test("modal <dialog> without author ::backdrop rule still gets UA rgba(0, 0, 0, 0.1) backdrop", () => {
  const page = read(`<!doctype html>
  <button layer-name=openBtn commandfor="dlg" command="show-modal">Open</button>
  <dialog id="dlg" layer-name=dlg><p>Default UA backdrop</p></dialog>`);
  const n = byName(page.root);
  const key = `${n.dlg.id}:modal`;
  const bd = n.dlg.pseudo?.backdrop;
  expect(bd).toBeDefined();
  expect(bd.style).toEqual({ display: "none" });
  expect(bd.states[key]?.style?.["background-color"]).toBe("rgba(0, 0, 0, 0.1)");
  expect(bd.states[key]?.style?.position).toBe("fixed");
});

test("initially-open <dialog open> registers command=show-modal as closer of :not(:open) for re-opening", () => {
  const page = read(`<!doctype html>
  <button layer-name=openBtn commandfor="dlg" command="show-modal">Re-open</button>
  <dialog id="dlg" open layer-name=dlg>
    <p>Initially open</p>
    <button layer-name=closeBtn commandfor="dlg" command="close">Close</button>
    <form method="dialog"><button layer-name=formClose>Done</button></form>
  </dialog>`);
  const n = byName(page.root);
  const key = `${n.dlg.id}:not(:open)`;

  expect(n.dlg.style.display).toBe("block");
  expect(n.dlg.attrs.open).toBe("");
  expect(n.dlg.states[key]?.style?.display).toBe("none");
  expect(n.dlg.states[key]?.attrs).toEqual({ open: null });

  expect(page.openers[key]).toContain(n.closeBtn.id);
  expect(page.openers[key]).toContain(n.formClose.id);
  expect(page.closers[key]).toEqual([n.openBtn.id]);
});

test("popover activates :-internal-popover-in-top-layer::backdrop", () => {
  const page = read(`<!doctype html><style>
    #pop::backdrop { background-color: rgba(0, 0, 0, 0.25); }
  </style>
  <button layer-name=btn popovertarget="pop">Toggle</button>
  <div id="pop" popover layer-name=pop>Popover content</div>`);
  const n = byName(page.root);
  const key = `${n.pop.id}:popover-open`;
  const bd = n.pop.pseudo?.backdrop;
  expect(bd).toBeDefined();
  expect(bd.style).toEqual({ display: "none" });
  expect(bd.states[key]?.style?.position).toBe("fixed");
  expect(bd.states[key]?.style?.["background-color"]).toBe("rgba(0, 0, 0, 0.25)");
});

test("<details> with direct plain-text Run child still records attrs.open in :open state", () => {
  const page = read(`<!doctype html>
  <details layer-name=det><summary layer-name=sum>Question</summary>Plain text answer</details>`);
  const n = byName(page.root);
  const key = `${n.det.id}:open`;
  expect(n.det.text).toBeDefined();
  expect(n.det.states?.[key]?.attrs).toEqual({ open: "" });
  expect(page.stateIndex[key]).toContain(n.det.id);
  expect(page.openers[key]).toEqual([n.sum.id]);
  expect(page.closers[key]).toEqual([n.sum.id]);
});
