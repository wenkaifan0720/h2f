// Registered custom properties (@property): typed computed values, registration validity, inherits and initial-value.
// Expectations probed in Chrome 156 through the resolver (two dev probe pages, 123 cases).
import { test, expect } from "bun:test";
import { registeredValue as rv, validRegistration } from "../src/registered.ts";
import { customProps, setRegistered, type Cand } from "../src/cascade.ts";
import { serTok, tokenize } from "../src/values.ts";
import { setViewport } from "../src/computed.ts";

test("values computed for their syntax", () => {
  setViewport({ width: 390, height: 844 });
  expect(rv("<length>", "calc(5px * 1)")).toBe("5px");
  expect(rv("<length>", "1in")).toBe("96px");
  expect(rv("<length>", "0")).toBe("0px");
  expect(rv("<length>", "10vw")).toBe("39px");
  expect(rv("<length>", "2em", { em: 20, rem: 16 })).toBe("40px");
  expect(rv("<length>", "calc(1px + 1em)", { em: 20, rem: 16 })).toBe("21px");
  expect(rv("<length>", "min(10px, 2em)", { em: 10, rem: 16 })).toBe("10px");
  expect(rv("<length>", "red")).toBe(null);
  expect(rv("<length>", "2px 3px")).toBe(null);
  expect(rv("<number>", "calc(1 + 1.5)")).toBe("2.5");
  expect(rv("<number>", "2px")).toBe(null);
  expect(rv("<integer>", "2.5")).toBe(null);
  expect(rv("<integer>", "calc(2.5)")).toBe("3");
  expect(rv("<percentage>", "calc(40% * 1.55)")).toBe("62%");
  expect(rv("<percentage>", "50")).toBe(null);
  expect(rv("<length-percentage>", "calc(10% + 5px)")).toBe("calc(10% + 5px)");
  expect(rv("<angle>", "0.5turn")).toBe("180deg");
  expect(rv("<time>", "200ms")).toBe("0.2s");
  expect(rv("<length>+", "1pt 2pt")).toBe("1.33333px 2.66667px");
  expect(rv("<length>#", "1pt, 2px")).toBe("1.33333px, 2px");
  expect(rv("auto | <length>", "auto")).toBe("auto");
  expect(rv("auto | none", "AUTO")).toBe(null);
  expect(rv("<transform-list>", "rotate(0.5turn) translate(1in)")).toBe("rotate(180deg) translate(1in)");
  expect(rv("*", "x")).toBe(undefined);
});

test("colours: rgb(), currentcolor kept, color-mix() in srgb and hsl", () => {
  expect(rv("<color>", "hsl(120 100% 50%)")).toBe("rgb(0, 255, 0)");
  expect(rv("<color>", "currentcolor")).toBe("currentcolor");
  expect(rv("<color>", "color-mix(in srgb, red 30%, blue)")).toBe("color(srgb 0.3 0 0.7)");
  expect(rv("<color>", "color-mix(in hsl, red, blue)")).toBe("color(srgb 1 0 1)");
  // a color-mix() share written as calc() is kept, simplified (study3-try-na-0)
  expect(serTok(tokenize("color-mix(in srgb, rgb(226, 75, 255) calc(62% * 1), transparent)")[0]!)).toBe("color-mix(in srgb, rgb(226, 75, 255) calc(62%), transparent)");
});

test("a registration needs a syntax that parses and a computationally independent initial value", () => {
  expect(validRegistration("<length>", "1px")).toBe(true);
  expect(validRegistration("<length>", "10vw")).toBe(true);
  expect(validRegistration("<color>", "currentcolor")).toBe(true);
  expect(validRegistration("<transform-list>", "none")).toBe(true);
  expect(validRegistration("*", null)).toBe(true);
  expect(validRegistration("<length>", null)).toBe(false);
  expect(validRegistration("<length>", "2em")).toBe(false);
  expect(validRegistration("<length>", "var(--x)")).toBe(false);
  expect(validRegistration("<length>", "red")).toBe(false);
  expect(validRegistration("<lenght>", "1px")).toBe(false);
  expect(validRegistration("< length >", "1px")).toBe(false);
  expect(validRegistration("<transform-list>+", "none")).toBe(false);
  expect(validRegistration("auto |", "auto")).toBe(false);
});

test("inherits, initial values, and a value invalid at computed-value time", () => {
  setRegistered(new Map([
    ["--l", { syntax: "<length>", inherits: false, initial: "10px" }],
    ["--li", { syntax: "<length>", inherits: true, initial: "3px" }],
  ]));
  const c = (name: string, value: string, order = 1): Cand => ({ name, value, important: false, origin: "author", order, at: "t" } as Cand);
  try {
    const root = customProps([c("--l", "5px"), c("--li", "1pt")], null);
    expect(root.get("--l")).toBe("5px");
    expect(root.get("--li")).toBe("1.33333px");
    const child = customProps([], root);
    expect(child.get("--l")).toBe("10px"); // not inherited: the initial value
    expect(child.get("--li")).toBe("1.33333px");
    expect(customProps([c("--l", "var(--nope)")], root).get("--l")).toBe("10px");
    expect(customProps([c("--l", "red")], root).get("--l")).toBe("10px");
    expect(customProps([c("--li", "red")], root).get("--li")).toBe("1.33333px"); // inherits: the parent's
    expect(customProps([c("--x", "var(--l)")], root).get("--x")).toBe("10px");
  } finally { setRegistered(new Map()); }
});
