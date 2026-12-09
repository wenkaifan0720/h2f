// Serialisations Chrome 156 gives (probed through CSSOM, step 8 WPT): a grid line's integer before its name, a counter's
// default integer, text-overflow's keywords only, and textarea's resize.
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const styleOf = (css: string, tag = "div") => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-ser-"));
  try {
    writeFileSync(join(dir, "p.html"), "<!doctype html><style>#a { " + css + " }</style><" + tag + ' id="a"></' + tag + ">");
    const page = (readPage(join(dir, "p.html"), { viewport: { width: 800, height: 600 }, states: false }) as any).page;
    let s: any = null;
    const walk = (n: any) => { if (n.tag === tag) s = n.style; for (const c of n.children ?? []) walk(c); };
    walk(page.root);
    return s;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("all resets an explicit border image while the input's implicit UA resets stay absent", () => {
  expect(styleOf("all: unset", "input")["border-image-source"]).toBeUndefined();
  expect(styleOf("border-image-source: url(logo.png); all: unset", "input")["border-image-source"]).toBe("none");
});

test("a native select exposes the border image resets of its auto/base border", () => {
  const select = styleOf("border: 1px solid black", "select");
  expect(select["border-image-source"]).toBe("none");
  expect(select["border-image-width"]).toBe("1");
  expect(styleOf("", "input")["border-image-width"]).toBeUndefined();
});

test("a grid line: span, then the integer, then the name; span in the middle is dropped", () => {
  expect(styleOf("grid-column-start: u 1")["grid-column-start"]).toBe("1 u");
  expect(styleOf("grid-column-end: a -1")["grid-column-end"]).toBe("-1 a");
  expect(styleOf("grid-row-start: span b 2")["grid-row-start"]).toBe("span 2 b");
  expect(styleOf("grid-row-end: 2 b span")["grid-row-end"]).toBe("span 2 b");
  expect(styleOf("grid-row-start: 3; grid-row-start: b span 2")["grid-row-start"]).toBe("3");
  expect(styleOf("grid-area: x 1 / span y 2")["grid-row-start"]).toBe("1 x");
});

test("a counter with no integer gets 0 (reset, set) or 1 (increment); reversed() is dropped", () => {
  const s = styleOf("counter-reset: a b 3 list-item; counter-increment: a; counter-set: a -2 b");
  expect(s["counter-reset"]).toBe("a 0 b 3 list-item 0");
  expect(s["counter-increment"]).toBe("a 1");
  expect(s["counter-set"]).toBe("a -2 b 0");
  expect(styleOf("counter-reset: x; counter-reset: reversed(a)")["counter-reset"]).toBe("x 0");
});

test("CSS strings serialize control characters as terminated hexadecimal escapes", () => {
  expect(styleOf(String.raw`content: "\000004A\7f z"`).content).toBe(String.raw`"\4 A\7f z"`);
  expect(styleOf(String.raw`content: "\110000\dfff"`).content).toBe('"��"');
});

test("a math function after the background-position slash sizes its own layer", () => {
  const s = styleOf("background: linear-gradient(red, blue) left top/calc(100% - 6px) 1px no-repeat, linear-gradient(red, blue) right bottom/1px calc(100% - 6px) no-repeat");
  expect(s["background-size"]).toBe("calc(100% - 6px) 1px, 1px calc(100% - 6px)");
  expect(s["background-position-x"]).toBe("left, right");
  expect(s["background-position-y"]).toBe("top, bottom");
});

test("text-overflow takes clip or ellipsis alone; a <string> is dropped", () => {
  expect(styleOf('text-overflow: ellipsis; text-overflow: "-"')["text-overflow"]).toBe("ellipsis");
  expect(styleOf("text-overflow: ellipsis; text-overflow: clip ellipsis")["text-overflow"]).toBe("ellipsis");
});

test("a canvas's width and height give aspect-ratio only, read as integers", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-canvas-"));
  try {
    writeFileSync(join(dir, "p.html"), '<!doctype html><canvas width="20" height=" 10.7px"></canvas><canvas width="20"></canvas>');
    const page = (readPage(join(dir, "p.html"), { viewport: { width: 800, height: 600 }, states: false }) as any).page;
    const cs: any[] = [];
    const walk = (n: any) => { if (n.tag === "canvas") cs.push(n.style); for (const c of n.children ?? []) walk(c); };
    walk(page.root);
    expect(cs[0]["aspect-ratio"]).toBe("auto 20 / 10");
    expect(cs[0].width).toBeUndefined();
    expect(cs[0].height).toBeUndefined();
    expect(cs[1]["aspect-ratio"]).toBeUndefined();
    expect(cs[1].width).toBeUndefined();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("textarea's resize is both", () => {
  expect(styleOf("", "textarea").resize).toBe("both");
});
