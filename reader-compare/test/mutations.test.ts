import { expect, test } from "bun:test";
import { runMutations } from "../src/mutations";

function page() {
  const el = (id: string): Record<string, any> => ({
    id,
    tag: "div",
    name: null,
    attrs: {},
    style: { display: "block" },
    children: [],
    states: {},
    ranges: [],
  });
  const root = el("e0");
  let leaf = root;
  for (let i = 1; i <= 5; i++) {
    const child = el("e" + i);
    leaf.children = [child];
    leaf = child;
  }
  const answer = {
    format: "h2f.page/2",
    source: import.meta.path,
    frame: "e0",
    viewport: { width: 390, height: 844 },
    fonts: [],
    root,
    tokens: {},
    stateIndex: {} as Record<string, string[]>,
    keyframes: {} as Record<string, any>,
  };
  return { answer, leaf };
}

test("twenty seeded changes, a removal and an addition verify independent locations across native conditions and families", () => {
  const { answer, leaf } = page();
  Object.assign(leaf.style, {
    width: "20px",
    opacity: ".5",
    color: "red",
    "font-size": "15px",
    "line-height": "20px",
    position: "relative",
    "border-top-width": "2px",
    "margin-top": "1px",
    "padding-top": "1px",
    display: "flex",
    "align-items": "center",
    overflow: "hidden",
    "background-color": "white",
    "flex-grow": "1",
    filter: "blur(2px)",
    transform: "scale(2)",
    visibility: "visible",
    cursor: "pointer",
    "box-shadow": "none",
    "outline-offset": "1px",
    "transition-duration": "1s",
    "scrollbar-width": "thin",
    "writing-mode": "horizontal-tb",
    hyphens: "none",
    order: "1",
    "animation-name": "pulse.v2",
  });
  leaf.starting = { style: { width: "100px" } };
  for (const key of ["e5:hover", "scheme:dark", "scheme:dark e5:hover"]) {
    leaf.states[key] = { style: { color: "blue" } };
    answer.stateIndex[key] = ["e5"];
  }
  leaf.ranges = [{ min: 500, max: 900, style: { width: "40px" }, states: { "e5:hover": { text: { color: "red" } } } }];
  answer.keyframes["pulse.v2"] = [
    { offset: 0, style: { opacity: "0" } },
    { offset: 1, style: { opacity: "1" } },
  ];
  const run = (seed: number) => runMutations(structuredClone(answer), answer, seed, "card");
  const snapshot = JSON.stringify(answer);
  const r = run(1130);
  expect(r.mutations.map((t) => t.operation)).toEqual([...Array(20).fill("change"), "remove", "add"]);
  expect(new Set(r.mutations.slice(0, 20).map((t) => JSON.stringify(t.expected))).size).toBe(20);
  expect(r.mutations.every((t) => t.ok && t.differences.length === 1)).toBe(true);
  expect(r.mutations.every((t) => t.depth === null || t.depth >= 3)).toBe(true);
  expect([...new Set(r.mutations.map((t) => t.kind))].sort()).toEqual([
    "base",
    "dark",
    "dark-state",
    "keyframe",
    "starting",
    "state",
    "width",
    "width-state",
  ]);
  const frame = r.mutations.find((t) => t.kind === "keyframe")!;
  expect(frame.expected.answer).toEqual({ id: null, path: "$page" });
  expect(frame.expected.property).toMatch(/^keyframes\["pulse\.v2"\]\[[01]\]\.style\.opacity$/);
  expect(r.mutations.find((t) => t.kind === "width-state")!.expected.condition).toBe("width 500..900 / e5:hover");
  expect(r.mutations[20].expected.candidateValue).toEqual({ absent: true });
  expect(r.mutations[21].expected.answerValue).toEqual({ absent: true });
  expect(r.familyChecks.length).toBeGreaterThan(0);
  expect(r.familyChecks.every((t) => t.ok)).toBe(true);
  expect(r.availableFamilies.every((f) => [...r.mutations, ...r.familyChecks].some((t) => t.family === f))).toBe(true);
  expect(r.conditionChecks.every((t) => t.ok)).toBe(true);
  expect(
    r.availableConditions.every((c) =>
      [...r.mutations, ...r.familyChecks, ...r.conditionChecks].some((t) => t.expected.condition === c),
    ),
  ).toBe(true);
  expect(r.conditionControls).toHaveLength(0);
  expect(run(1130)).toEqual(r);
  expect(run(1131).mutations).not.toEqual(r.mutations);
  expect(JSON.stringify(answer)).toBe(snapshot);
});

test("absent conditions have explicitly augmented controls separate from native page mutations", () => {
  const { answer } = page();
  const copy = structuredClone(answer);
  const r = runMutations(copy, answer, 713, "bare");
  expect(r.availableKinds).toEqual(["base"]);
  expect(r.conditionControls.map((t) => t.kind)).toEqual(["width", "state", "dark", "keyframe"]);
  expect(r.conditionControls.every((t) => t.ok && t.differences.length === 1)).toBe(true);
  expect(r.mutations.every((t) => t.kind === "base")).toBe(true);
  expect(copy).toEqual(answer);
  expect(answer.keyframes).toEqual({});
});
