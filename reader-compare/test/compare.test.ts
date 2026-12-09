import { expect, test } from "bun:test";
import { compare } from "../src/compare";
import { css, localPath } from "../src/normalize";

const el = (id: string, tag = "div"): any => ({
  id,
  tag,
  name: null,
  attrs: {},
  style: { display: "block" },
  states: {},
  ranges: [],
  children: [],
});
function page(): any {
  const root = el("e0");
  const child = el("e1", "span");
  root.children.push(child);
  child.children.push({ text: " A   red 0px " });
  child.text = { color: "#fff" };
  root.states["e1:hover"] = { style: { opacity: "0.5" } };
  root.states["scheme:dark"] = { style: { "background-color": "#000" } };
  root.ranges = [
    { min: 500, max: null, style: { width: "20px" }, states: { "e1:hover": { style: { "transition-delay": "1s" } } } },
  ];
  return {
    format: "h2f.page/2",
    source: "/home/user/corpus/card.html",
    viewport: { width: 390, height: 800 },
    frame: "e0",
    fonts: [],
    tokens: {},
    root,
    stateIndex: { "e1:hover": ["e0"], "scheme:dark": ["e0"] },
    keyframes: {
      spin: [
        { offset: 0, style: { opacity: "0" } },
        { offset: 1, style: { opacity: "1" } },
      ],
    },
  };
}
test("one difference under a state within a range; unchanged base properties are counted once", () => {
  const a = page(),
    c = structuredClone(a);
  c.root.ranges[0].states["e1:hover"].style["transition-delay"] = "2s";
  const report = compare(c, a);
  expect(report.differences).toEqual([
    {
      via: "id",
      candidate: { id: "e0", path: "/div[1]" },
      answer: { id: "e0", path: "/div[1]" },
      property: "style.transition-delay",
      condition: "width 500..∞ / e1:hover",
      candidateValue: "2s",
      answerValue: "1s",
    },
  ]);
  expect(report.features.condition["width + state hover"]).toEqual({ eligible: 1, matched: 0 });
  expect(report.features.family.transition).toEqual({ eligible: 1, matched: 0 });
  expect(report.features.condition.base.eligible).toBe(3);
});
test("width bounds are inclusive and an absent contribution differs from an explicit reset", () => {
  const a = page(),
    c = structuredClone(a);
  c.root.ranges[0].max = 700;
  c.root.ranges.push({ ...structuredClone(c.root.ranges[0]), min: 701, max: null });
  expect(compare(c, a).equal).toBe(true);
  c.root.ranges[1].min++;
  expect(compare(c, a).differences.map((x) => x.condition)).toEqual(["width 701..701", "width 701..701 / e1:hover"]);
  delete c.root.ranges[0].style.width;
  a.root.ranges[0].style.width = "unset";
  expect(compare(c, a).differences[0]).toMatchObject({ answerValue: "unset", candidateValue: { absent: true } });
});
test("path fallback translates references, qualified animation names and compound state keys", () => {
  const a = page();
  a.root.states["scheme:dark e0:hover e1:focus:focus-visible"] = { style: { opacity: ".1" } };
  a.stateIndex["scheme:dark e0:hover e1:focus:focus-visible"] = ["e0"];
  a.keyframes["spin@e1"] = a.keyframes.spin;
  a.root.children[0].style["animation-name"] = "spin@e1";
  a.openers = { "e1:open": ["e0"] };
  const c = JSON.parse(JSON.stringify(a).replaceAll("e0", "e8").replaceAll("e1", "e9"));
  const r = compare(c, a);
  expect(r.differences).toEqual([]);
  expect(r.elements.map((e) => e.via)).toEqual(["path", "path"]);
  expect(r.validation.candidate.length).toBeGreaterThan(0);
});
test("text runs, child order, tag, attribute values and unmatched subtree declarations", () => {
  const a = page(),
    c = structuredClone(a);
  c.root.children.unshift({ text: "before" });
  c.root.children[1].tag = "strong";
  c.root.children[1].children[0].text = "A red 0";
  c.root.children[1].attrs.title = "#000000";
  c.root.children.push(el("e2"));
  const r = compare(c, a);
  expect(r.differences.some((d) => d.property === "childIndex" && d.answerValue === 0)).toBe(true);
  expect(r.differences.find((d) => d.property === "tag" && d.via === "id")).toMatchObject({
    candidateValue: "strong",
    answerValue: "span",
  });
  expect(r.differences.some((d) => d.property === "attrs.title")).toBe(true);
  expect(r.differences.some((d) => d.answerValue === " A   red 0px ")).toBe(true);
  expect(r.differences.some((d) => d.property === "style.display" && d.via === "unpaired")).toBe(true);
});
test("relocated source paths retain their subdirectories", () => {
  expect(localPath("/private/tmp/job/css/font.ttf", ["/private/tmp/job"])).toBe("local:css/font.ttf");
});
test("an inserted sibling shifts ids while the old tag path still locates its declarations", () => {
  const a = page(),
    c = JSON.parse(JSON.stringify(a).replaceAll("e1", "e2"));
  c.root.children.unshift(el("e1", "button"));
  const r = compare(c, a);
  expect(r.elements).toContainEqual({
    via: "path",
    candidate: { id: "e2", path: "/div[1]/span[1]" },
    answer: { id: "e1", path: "/div[1]/span[1]" },
  });
  expect(r.differences.filter((d) => d.via === "path").map((d) => d.property)).toEqual(["childIndex"]);
  expect(r.differences.some((d) => d.property.startsWith("stateIndex"))).toBe(false);
});
test("empty required FORMAT containers still carry presence", () => {
  const a = page(),
    c = structuredClone(a);
  delete c.fonts;
  delete c.root.children[0].ranges;
  expect(compare(c, a).differences.map((d) => d.property)).toEqual(["ranges", "fonts"]);
});
test("pictures, pseudo elements, parts, keyframes, starting and the dark scheme", () => {
  const a = page();
  a.root.attrs.src = "picture:abcdef";
  a.pictures = { abcdef: { width: 20, height: 10, ratio: 2 } };
  a.root.pseudo = { before: { ...el("e0::before", "::before"), style: { content: '"red"' } } };
  a.root.parts = { "file-selector-button": { style: { color: "blue" } } };
  a.root.starting = { style: { opacity: "0" } };
  const c = structuredClone(a);
  c.root.attrs.src = "picture:other";
  c.pictures.abcdef.width = 22;
  c.keyframes.spin[1].style.opacity = ".9";
  c.root.starting.style.opacity = ".2";
  c.root.parts["file-selector-button"].style.color = "red";
  c.root.pseudo.before.style.content = '"blue"';
  c.root.states["scheme:dark"].style["background-color"] = "#fff";
  const r = compare(c, a);
  expect(r.differences).toHaveLength(7);
  expect(r.features.condition.dark).toEqual({ eligible: 1, matched: 0 });
  expect(r.features.selector["::file-selector-button"]).toEqual({ eligible: 1, matched: 0 });
  expect(r.features.selector["::before"]).toEqual({ eligible: 1, matched: 0 });
  expect(r.features.condition.keyframe).toEqual({ eligible: 2, matched: 1 });
});
test("CSS token normalization preserves strings, fragments, typed math, case-sensitive identifiers and percentages", () => {
  for (const [p, a, b] of [
    ["box-shadow", "0px 0.20000001px #f008", "0 0.2px rgba(255,0,0,.533)"],
    ["color", "hsl(0.5turn 100% 50% / 50%)", "rgb(0% 100% 100% / .5)"],
    ["background-image", "linear-gradient(red, #000)", "linear-gradient( #ff0000 , rgb(0 0 0) )"],
    ["background-image", "url('picture:f00')", "url(picture:f00)"],
  ])
    expect(css(p, a)).toBe(css(p, b));
  for (const [p, a, b] of [
    ["width", "0%", "0px"],
    ["color", "#f007", "#f008"],
    ["color", "rgb(4.1 0 0)", "rgb(4 0 0)"],
    ["background-image", "url(#f00)", "url(#ff0000)"],
    ["content", '"0px   #000"', '"0 #000000"'],
    ["font-family", "Red", "red"],
    ["width", "calc(0px * 1)", "calc(0 * 1)"],
  ])
    expect(css(p, a)).not.toBe(css(p, b));
});
