// The three value mechanisms the held-out Taffy run showed (lead msg_4c1a21d4a442), from Chrome 156's behaviour.
import { expect, test } from "bun:test";
import { expand } from "../src/expand.ts";

test("an unknown keyword drops the declaration", () => {
  expect(expand("flex-wrap", "no-wrap")).toEqual([]);
  expect(expand("display", "flexbox")).toEqual([]);
  expect(expand("position", "fixed-ish")).toEqual([]);
  expect(expand("overflow", "no-scroll")).toEqual([]);
  expect(expand("align-items", "centre")).toEqual([]);
  expect(expand("width", "no-wrap")).toEqual([]);
  expect(expand("flex-wrap", "wrap")).toEqual([["flex-wrap", "wrap"]]);
});
test("multi-keyword values in their shortest form", () => {
  expect(expand("flex-wrap", "wrap balance")).toEqual([["flex-wrap", "balance"]]);
  expect(expand("flex-wrap", "balance wrap-reverse")).toEqual([["flex-wrap", "wrap-reverse balance"]]);
  expect(expand("grid-auto-flow", "row dense")).toEqual([["grid-auto-flow", "dense"]]);
  expect(expand("grid-auto-flow", "dense column")).toEqual([["grid-auto-flow", "column dense"]]);
  expect(expand("grid-auto-flow", "row column")).toEqual([]);
  expect(expand("display", "block flex")).toEqual([["display", "flex"]]);
  expect(expand("display", "inline flow-root")).toEqual([["display", "inline-block"]]);
});
test("a large repeat() count is kept; numbers elsewhere take six significant digits", () => {
  expect(expand("grid-template-columns", "repeat(1000000, 10px)")).toEqual([["grid-template-columns", "repeat(1000000, 10px)"]]);
  expect(expand("grid-template-columns", "repeat(2147483647, 1fr)")).toEqual([["grid-template-columns", "repeat(2147483647, 1fr)"]]);
  expect(expand("grid-template-columns", "repeat(1000000, 1000000px)")).toEqual([["grid-template-columns", "repeat(1000000, 1e+06px)"]]);
  expect(expand("z-index", "99999999999")).toEqual([["z-index", "2147483647"]]);
  expect(expand("order", "1000000")).toEqual([["order", "1000000"]]);
  expect(expand("flex-grow", "1000000")).toEqual([["flex-grow", "1e+06"]]);
  expect(expand("width", "1000000px")).toEqual([["width", "1e+06px"]]);
});

test("aliases are their target property (Chrome's alias_for)", () => {
  expect(expand("-webkit-text-size-adjust", "100%")).toEqual([["text-size-adjust", "100%"]]);
  expect(expand("-webkit-appearance", "none")).toEqual([["appearance", "none"]]);
  expect(expand("grid-gap", "4px")).toEqual([["row-gap", "4px"], ["column-gap", "4px"]]);
});
test("background-position with several layers", () => {
  expect(expand("background-position", "0 0, 5px 5px")).toEqual([["background-position-x", "0px, 5px"], ["background-position-y", "0px, 5px"]]);
});

// expected: Chrome 156's CSSOM (element.style.clipPath after setting the value)
test("inset() in its shortest form, zero radii and clip-path's border-box left out", () => {
  const cases: [string, string][] = [["inset(0 -400px -900px -400px)","inset(0px -400px -900px)"],["inset(0)","inset(0px)"],["inset(1px 2px)","inset(1px 2px)"],["inset(1px 2px 1px 2px)","inset(1px 2px)"],["inset(1px 2px 3px 2px round 4px)","inset(1px 2px 3px round 4px)"],["inset(1px round 0)","inset(1px)"],["inset(1px round 4px 4px 4px 4px)","inset(1px round 4px)"],["inset(1px round 4px 5px / 2px)","inset(1px round 4px 5px / 2px)"],["inset(10% 0 0 0) border-box","inset(10% 0px 0px)"],["inset(1px round 4px 5px 4px 5px / 2px 2px)","inset(1px round 4px 5px / 2px)"]];
  for (const [v, w] of cases) expect(expand("clip-path", v)).toEqual([["clip-path", w]]);
});

// expected: Chrome 156's CSSOM longhands (element.style after setting the shorthand)
test("shorthands Chrome expands: transition, animation, mask, border-image, grid, font-variant and others", () => {
  const cases: [string, string, [string, string][]][] = [["transition","transform .22s cubic-bezier(.2,.8,.2,1), background-color 220ms",[["transition-behavior","normal, normal"],["transition-delay","0s, 0s"],["transition-duration","0.22s, 220ms"],["transition-property","transform, background-color"],["transition-timing-function","cubic-bezier(0.2, 0.8, 0.2, 1), ease"]]],["transition","width .3s linear(0, 1)",[["transition-behavior","normal"],["transition-delay","0s"],["transition-duration","0.3s"],["transition-property","width"],["transition-timing-function","linear(0 0%, 1 100%)"]]],["animation","2s infinite alternate paused both 1s steps(4, end) fade",[["animation-delay","1s"],["animation-direction","alternate"],["animation-duration","2s"],["animation-fill-mode","both"],["animation-iteration-count","infinite"],["animation-name","fade"],["animation-play-state","paused"],["animation-range-end","normal"],["animation-range-start","normal"],["animation-timeline","auto"],["animation-timing-function","steps(4)"]]],["animation","spin",[["animation-delay","0s"],["animation-direction","normal"],["animation-duration","auto"],["animation-fill-mode","none"],["animation-iteration-count","1"],["animation-name","spin"],["animation-play-state","running"],["animation-range-end","normal"],["animation-range-start","normal"],["animation-timeline","auto"],["animation-timing-function","ease"]]],["mask","url(a.png) 10px 20px / 50% repeat-x content-box padding-box subtract luminance, linear-gradient(red, blue)",[["-webkit-mask-position-x","10px, 0%"],["-webkit-mask-position-y","20px, 0%"],["mask-clip","padding-box, border-box"],["mask-composite","subtract, add"],["mask-image","url(\"a.png\"), linear-gradient(red, blue)"],["mask-mode","luminance, match-source"],["mask-origin","content-box, border-box"],["mask-repeat","repeat-x, repeat"],["mask-size","50% auto, auto"]]],["border-image","url(a.png) 10% fill / auto stretch round",[["border-image-outset","0"],["border-image-repeat","stretch round"],["border-image-slice","10% fill"],["border-image-source","url(\"a.png\")"],["border-image-width","auto"]]],["-webkit-text-stroke","1px red",[["-webkit-text-stroke-color","red"],["-webkit-text-stroke-width","1px"]]],["grid-template","[a] \"x x\" 30px [b] \"y z\" / 100px 1fr",[["grid-template-areas","\"x x\" \"y z\""],["grid-template-columns","100px 1fr"],["grid-template-rows","[a] 30px [b] auto"]]],["grid","100px / auto-flow dense 50px",[["grid-auto-columns","50px"],["grid-auto-flow","column dense"],["grid-auto-rows","auto"],["grid-template-areas","none"],["grid-template-columns","none"],["grid-template-rows","100px"]]],["font-variant","tabular-nums lining-nums small-caps",[["font-variant-alternates","normal"],["font-variant-caps","small-caps"],["font-variant-east-asian","normal"],["font-variant-emoji","normal"],["font-variant-ligatures","normal"],["font-variant-numeric","tabular-nums lining-nums"],["font-variant-position","normal"]]],["contain-intrinsic-size","auto 1px auto 2px",[["contain-intrinsic-height","auto 2px"],["contain-intrinsic-width","auto 1px"]]],["columns","3 200px",[["column-count","3"],["column-height","auto"],["column-width","200px"],["column-wrap","auto"]]],["clip","rect(0 0 0 0)",[["clip","rect(0px, 0px, 0px, 0px)"]]]];
  for (const [p, v, w] of cases) expect(expand(p, v).slice().sort((a, b) => (a[0] < b[0] ? -1 : 1))).toEqual(w);
});

test("scroll-margin and scroll-padding block and inline pairs", () => {
  expect(expand("scroll-padding-inline", "6px")).toEqual([["scroll-padding-inline-start", "6px"], ["scroll-padding-inline-end", "6px"]]);
  expect(expand("scroll-margin-block", "4px 2px")).toEqual([["scroll-margin-block-start", "4px"], ["scroll-margin-block-end", "2px"]]);
});

// expected: Chrome 156's CSSOM
test("basic shapes: a zero length is 0px in polygon(), circle(), ellipse()", () => {
  expect(expand("clip-path", "polygon(0 0, 100% 0, calc(100% - 18px) 100%, 0 100%)")).toEqual([["clip-path", "polygon(0px 0px, 100% 0px, calc(100% - 18px) 100%, 0px 100%)"]]);
  expect(expand("clip-path", "circle(0 at 0 0)")).toEqual([["clip-path", "circle(0px at 0px 0px)"]]);
  expect(expand("shape-outside", "polygon(evenodd, 0 0, 1px 0, 0 1px)")).toEqual([["shape-outside", "polygon(evenodd, 0px 0px, 1px 0px, 0px 1px)"]]);
});

// expected: Chrome 156's CSSOM (resolver run on a page of these transforms)
test("transform functions: a bare 0 is a number in scale/matrix, 0deg in rotate/skew, 0px in translate/perspective", () => {
  expect(expand("transform", "scaleX(0)")).toEqual([["transform", "scaleX(0)"]]);
  expect(expand("transform", "rotate(0)")).toEqual([["transform", "rotate(0deg)"]]);
  expect(expand("transform", "skew(0)")).toEqual([["transform", "skew(0deg)"]]);
  expect(expand("transform", "translate(0)")).toEqual([["transform", "translate(0px)"]]);
  expect(expand("transform", "matrix(1,0,0,1,0,0)")).toEqual([["transform", "matrix(1, 0, 0, 1, 0, 0)"]]);
  expect(expand("transform", "scale(0, 1) translateX(0)")).toEqual([["transform", "scale(0, 1) translateX(0px)"]]);
  expect(expand("transform", "rotate3d(0,0,1,0)")).toEqual([["transform", "rotate3d(0, 0, 1, 0deg)"]]);
  expect(expand("transform", "perspective(0)")).toEqual([["transform", "perspective(0px)"]]);
  expect(expand("transform", "skewX(0) skewY(0) rotateZ(0)")).toEqual([["transform", "skewX(0deg) skewY(0deg) rotateZ(0deg)"]]);
});

// expected: Chrome 156's CSSOM (element.style.width after setting it)
test("calc() simplified as Chrome writes it: groups, products, like units, px, sorted terms, min/max/clamp", () => {
  const cases: [string, string][] = [["calc((100% - 8px) * 0.9032 + 7px)","calc(90.32% - 0.2256px)"],["calc((164px - 61.24px) / 2 - 10px + 5px)","calc(46.38px)"],["calc(92px + (100% - 92px) * 10 / 12)","calc(83.3333% + 15.3333px)"],["calc((100% - 92px) / 12)","calc(8.33333% - 7.66667px)"],["calc(98px + (calc(100% - 192px)) * 0.8125)","calc(81.25% - 58px)"],["calc(1em + 1px)","calc(1em + 1px)"],["calc(1px + 1em)","calc(1em + 1px)"],["calc(10vw + 1px)","calc(1px + 10vw)"],["calc(1rem + 2em + 3px + 4%)","calc(4% + 2em + 3px + 1rem)"],["calc(1in + 1px)","calc(97px)"],["calc(10px)","calc(10px)"],["calc(100% - 0px)","calc(100% - 0px)"],["calc(2 * (1px + 1em))","calc(2em + 2px)"],["calc(100%/3)","calc(33.3333%)"],["calc(100% / 3 - 2px)","calc(33.3333% - 2px)"],["min(10px, 5vw)","min(10px, 5vw)"],["max(10px, 20px)","calc(20px)"],["clamp(1rem, 2vw + 1rem, 3rem)","clamp(1rem, 1rem + 2vw, 3rem)"],["calc(min(10px, 5%) + 2px)","calc(2px + min(10px, 5%))"],["calc(-1 * 10px)","calc(-10px)"],["calc(1px - 2em)","calc(-2em + 1px)"],["calc(0px + 0%)","calc(0% + 0px)"],["calc(50% + 0px)","calc(50% + 0px)"],["calc(1.23456789px)","calc(1.23457px)"],["calc(1px * 3 / 7)","calc(0.428571px)"],["calc(10px + 1vh + 1vw + 1em)","calc(1em + 10px + 1vh + 1vw)"],["calc(1ch + 1ex + 1lh)","calc(1ch + 1ex + 1lh)"],["calc(1svh + 1dvw + 2px)","calc(1dvw + 2px + 1svh)"]];
  for (const [v, w] of cases) expect(expand("width", v)).toEqual([["width", w]]);
});

test("font-feature-settings as Chrome's CSSOM writes it: value 1 and on left out, off as 0", () => {
  expect(expand("font-feature-settings", '"tnum" 1, "lnum" 1')).toEqual([["font-feature-settings", '"tnum", "lnum"']]);
  expect(expand("font-feature-settings", '"tnum" on, "liga" off, "ss01" 2, "tnum"')).toEqual([["font-feature-settings", '"tnum", "liga" 0, "ss01" 2, "tnum"']]);
});
