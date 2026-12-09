// The grid track grammars Chrome checks at parse time (grid.ts). Expectations probed in Chrome 156 through the resolver
// (the declared style of page.json): 330 auto-repeat combinations and 60 other track lists, shorthands included.
import { test, expect } from "bun:test";
import { serLonghand, expand } from "../src/expand.ts";
import { tokenize } from "../src/values.ts";

const col = (v: string) => serLonghand("grid-template-columns", tokenize(v));

test("an auto repeat takes fixed sizes only, beside fixed sizes only, once", () => {
  expect(col("repeat(auto-fill, 10px) 20px")).toBe("repeat(auto-fill, 10px) 20px");
  expect(col("repeat(auto-fill, minmax(10px, 1fr)) minmax(auto, 5px)")).toBe("repeat(auto-fill, minmax(10px, 1fr)) minmax(auto, 5px)");
  expect(col("repeat(auto-fill, 10px) 1fr")).toBe(null);
  expect(col("repeat(auto-fill, 10px) auto")).toBe(null);
  expect(col("repeat(auto-fill, 10px) fit-content(5px)")).toBe(null);
  expect(col("repeat(auto-fill, 10px) repeat(auto-fit, 5px)")).toBe(null);
  expect(col("repeat(auto-fit, minmax(auto, 1fr))")).toBe(null);
  expect(col("repeat(auto-fit, fit-content(10px))")).toBe(null);
  expect(col("repeat(auto-fill, minmax(1fr, 10px))")).toBe(null);
  expect(col("repeat(3, 10px) repeat(5000, [x] 1fr) repeat(auto-fit, 5px)")).toBe(null);
});

test("a repeat count is any integer from 1; Chrome keeps it whole", () => {
  expect(col("repeat(1000001, 1px)")).toBe("repeat(1000001, 1px)");
  expect(col("repeat(0, 1px)")).toBe(null);
  expect(col("repeat(2.5, 1px)")).toBe(null);
  expect(col("repeat(2, repeat(2, 1px))")).toBe(null);
  expect(col("repeat(2, [a])")).toBe(null);
});

test("line names: never two groups in a row, not span or auto, their case kept", () => {
  expect(col("[a] [b] 1fr")).toBe(null);
  expect(col("[span] 1fr")).toBe(null);
  expect(col("[A] 1px")).toBe("[A] 1px");
  expect(col("-10px 1fr")).toBe(null);
  expect(col("subgrid [a] [b]")).toBe("subgrid [a] [b]");
  expect(col("var(--x) 1fr")).toBe("var(--x) 1fr");
});

test("grid-auto-columns and the grid shorthand's auto-flow sizes are track sizes only", () => {
  expect(serLonghand("grid-auto-columns", tokenize("repeat(2, 1fr)"))).toBe(null);
  expect(serLonghand("grid-auto-columns", tokenize("minmax(10px, 1fr) fit-content(5px)"))).toBe("minmax(10px, 1fr) fit-content(5px)");
  expect(expand("grid", "auto-flow repeat(2, 1fr) / 1fr")).toEqual([]);
});
