// Options of a disabled select (step 7). Chrome 156 (probed: scripts/disabled-select-probe*.ts): option:disabled also
// matches an option of a disabled select, so a drop-down's options take
// "select:not(:-internal-list-box) option:disabled { color: -internal-auto-base(inherit, …) }" and keep the select's
// colour, while a listbox's options turn GrayText. A listbox has no option selected by default.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const optionColours = (body: string): string[][] => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-select-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><meta charset=utf-8><body>" + body);
    const page = (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false }) as any).page;
    const out: string[][] = [];
    const walk = (n: any) => {
      if (n.tag === "select") { const os: string[] = []; const w = (m: any) => { if (m.tag === "option") os.push(m.text?.color ?? m.style?.color); for (const c of m.children ?? []) w(c); }; w(n); out.push(os); }
      for (const c of n.children ?? []) walk(c);
    };
    walk(page.root);
    return out;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const BLUE = "rgb(0, 0, 255)", GRAY = "rgb(109, 109, 109)";
const O = "<option>a</option><option>b</option>";

test("a disabled drop-down's options keep the select's colour; a disabled listbox's turn GrayText", () => {
  expect(optionColours('<select disabled style="color:blue">' + O + "</select>")).toEqual([[BLUE, BLUE]]);
  expect(optionColours('<fieldset disabled><select style="color:blue">' + O + "</select></fieldset>")).toEqual([[BLUE, BLUE]]);
  expect(optionColours('<select size="1" disabled style="color:blue">' + O + "</select>")).toEqual([[BLUE, BLUE]]);
  expect(optionColours('<select size="3" disabled style="color:blue">' + O + "</select>")).toEqual([[GRAY, GRAY]]);
  expect(optionColours('<select multiple disabled style="color:blue">' + O + "</select>")).toEqual([[GRAY, GRAY]]);
});

test("a disabled option: inherits in a drop-down, GrayText in a listbox; a disabled optgroup greys both", () => {
  expect(optionColours('<select style="color:blue"><option>a</option><option disabled>b</option></select>')).toEqual([[BLUE, BLUE]]);
  expect(optionColours('<select size="3" style="color:blue"><option>a</option><option disabled>b</option></select>')).toEqual([[BLUE, GRAY]]);
  expect(optionColours('<select style="color:blue"><optgroup label="g" disabled>' + O + "</optgroup></select>")).toEqual([[GRAY, GRAY]]);
});
