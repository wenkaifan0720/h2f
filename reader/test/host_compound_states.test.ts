import { expect, test } from "bun:test";
import { composeAt, readHtml } from "../src/build.ts";

const read = (css: string, html: string) => readHtml(`<!doctype html><style>${css}</style>${html}`, {
  viewport: { width: 390, height: 844 }, widths: [390, 800],
});
const fields = '<input type=checkbox id=a><input type=checkbox id=b><button>Apply</button>';

test("checked sibling occurrences in the same selector produce one conjunctive probe", () => {
  const { page } = read(`
    #a:checked ~ #b:checked ~ button { color: red }
    #a:checked ~ button { padding-left: 5px }
    #c:checked ~ button { background: black }
  `, '<input type=checkbox id=c>' + fields);
  expect(Object.keys(page.stateIndex).filter((k) => k.includes("checked "))).toEqual(["e3:checked e4:checked"]);
  expect(page.stateIndex["e3:checked e4:checked"]).toEqual(["e5"]);
  const button = page.root.children[0].children.at(-1);
  expect(button.states["e3:checked e4:checked"].style).toMatchObject({ color: "red", "padding-left": "5px" });
  expect(button.states["e3:checked"].style.color).toBeUndefined();
});

test("adjacent checked siblings resolve dark-only, range-only and initially checked conditions", () => {
  const { page } = read(`
    @media (prefers-color-scheme: dark) { #a:checked + #b:not(:checked) + button { color: blue } }
    @media (min-width: 600px) { #a:checked + #b:not(:checked) + button { padding-top: 13px } }
  `, fields.replace("id=b", "id=b checked"));
  const key = "e2:checked e3:not(:checked)";
  const button = page.root.children[0].children.at(-1);
  expect(page.stateIndex[key]).toContain("e4");
  expect(composeAt(button, 800, key).style["padding-top"]).toBe("13px");
  expect(composeAt(button, 390, `scheme:dark ${key}`).style.color).toBe("blue");
});

test("no cross-selector product and explicit diagnostics above the checked probe bound", () => {
  const inputs = Array.from({ length: 8 }, (_, i) => `<input type=checkbox id=c${i}>`).join("");
  const { page, messages } = read(`
    #c0:checked ~ button { color: red }
    #c1:checked ~ button { color: blue }
    input:checked ~ input:checked ~ input:checked ~ input:checked ~ input:checked ~ button { opacity: .2 }
  `, inputs + "<button>Confirm</button>");
  expect(Object.keys(page.stateIndex).some((k) => k.includes("checked "))).toBe(false);
  expect(messages.list.some((m) => m.what.includes("conjunction probe limit"))).toBe(true);
});

test("turning off an initially checked owner cancels the other owner's style", () => {
  const { page } = read("#a:checked ~ #b:checked ~ button {color:red}", fields.replace("id=a", "id=a checked"));
  const button = page.root.children[0].children.at(-1);
  expect(composeAt(button, 390, "e3:checked").style.color).toBe("red");
  expect(composeAt(button, 390, "e2:not(:checked) e3:checked").style.color).toBe(button.style.color);
});

test("checked triples probe the unsatisfied clauses even if one input starts checked", () => {
  const { page } = read(
    "#c:checked ~ #a:checked ~ #b:checked ~ button {color:red}",
    '<input type=checkbox id=c checked>' + fields,
  );
  const button = page.root.children[0].children.at(-1);
  expect(composeAt(button, 390, "e3:checked e4:checked").style.color).toBe("red");
  expect(composeAt(button, 390, "e2:not(:checked) e3:checked e4:checked").style.color).toBe(button.style.color);
});
