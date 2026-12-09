// Motion (step 5): @keyframes and @starting-style as the resolver writes them (FORMAT motion). The expectations are
// Chrome's answer for the same page (the resolver, Chrome 156).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const read = (html: string) => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-motion-"));
  try {
    writeFileSync(join(dir, "page.html"), html);
    return (readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false }) as any).page;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};
const nodes = (root: any) => {
  const out: any[] = [];
  const walk = (n: any) => {
    if (n.starting || n.style?.["animation-name"]) out.push({ id: n.id, an: n.style["animation-name"], starting: n.starting });
    for (const p of Object.values(n.pseudo ?? {})) walk(p);
    for (const c of n.children ?? []) if (c.id) walk(c);
  };
  walk(root);
  return out;
};

const PAGE = "<!doctype html><html><head><style>\n:root { font-size: 20px; --dist: 30px; }\n@keyframes rise { from { opacity: 0; transform: translateY(24px) } 60% { opacity: 1; animation-timing-function: ease-out } to { opacity: 1; transform: none } }\n@keyframes grow { 0%, 50% { inset: 0; margin: 1em 2rem } 100% { margin-inline-start: 3em; width: var(--dist); background: #fff } }\n@-webkit-keyframes wk { from { opacity: .2 } to { opacity: 1 } }\n@media (max-width: 100px) { @keyframes rise { from { opacity: .5 } to { opacity: 1 } } }\n@keyframes rise2 { from { color: red } }\n@keyframes later { from { opacity: 0 } }\n@keyframes later { to { opacity: .5 } }\n@keyframes pct { 25%, 75% { transform: scale(1.1) } 0% { transform: scale(1) } }\n.a { animation: rise 1s both; }\n.b { font-size: 10px; animation: grow 2s infinite, wk 1s; }\n.c { font-size: 30px; animation-name: grow; }\n.d::before { content: \"x\"; animation: rise 1s; font-size: 12px }\n.e { animation-name: missing }\n.f { transition: opacity .5s, translate .5s; opacity: 1 }\n@starting-style { .f { opacity: 0; translate: 0 16px } }\n.g { color: blue; transition: color 1s; @starting-style { color: red; } }\n@media (max-width: 100px) { @starting-style { .g { background-color: green } } }\n@starting-style { .h { margin: 1em !important } }\n.i { animation: later 1s, pct 2s; }\n</style></head><body>\n<div class=a>a</div><div class=b>b</div><div class=c>c</div><div class=d>d</div><div class=e>e</div>\n<div class=f>f</div><div class=g>g</div><div class=h>h</div><p style=\"animation: rise2 1s\">p</p><div class=i>i</div>\n</body></html>";

test("keyframes: used names only, offsets and easing, longhands with em/rem/var() resolved on the element, name@<id> for frames that differ", () => {
  const page = read(PAGE);
  expect(page.keyframes).toEqual({"rise":[{"offset":0,"style":{"opacity":"0","transform":"translateY(24px)"}},{"offset":0.6,"style":{"opacity":"1"},"easing":"ease-out"},{"offset":1,"style":{"opacity":"1","transform":"none"}}],"grow":[{"offset":0,"style":{"top":"0px","right":"0px","bottom":"0px","left":"0px","margin-top":"10px","margin-right":"40px","margin-bottom":"10px","margin-left":"40px"}},{"offset":0.5,"style":{"top":"0px","right":"0px","bottom":"0px","left":"0px","margin-top":"10px","margin-right":"40px","margin-bottom":"10px","margin-left":"40px"}},{"offset":1,"style":{"margin-left":"30px","width":"30px","background-image":"initial","background-position-x":"initial","background-position-y":"initial","background-size":"initial","background-repeat":"initial","background-attachment":"initial","background-origin":"initial","background-clip":"initial","background-color":"rgb(255, 255, 255)"}}],"wk":[{"offset":0,"style":{"opacity":"0.2"}},{"offset":1,"style":{"opacity":"1"}}],"grow@e4":[{"offset":0,"style":{"top":"0px","right":"0px","bottom":"0px","left":"0px","margin-top":"30px","margin-right":"40px","margin-bottom":"30px","margin-left":"40px"}},{"offset":0.5,"style":{"top":"0px","right":"0px","bottom":"0px","left":"0px","margin-top":"30px","margin-right":"40px","margin-bottom":"30px","margin-left":"40px"}},{"offset":1,"style":{"margin-left":"90px","width":"30px","background-image":"initial","background-position-x":"initial","background-position-y":"initial","background-size":"initial","background-repeat":"initial","background-attachment":"initial","background-origin":"initial","background-clip":"initial","background-color":"rgb(255, 255, 255)"}}],"rise2":[{"offset":0,"style":{"color":"red"}}],"later":[{"offset":1,"style":{"opacity":"0.5"}}],"pct":[{"offset":0,"style":{"transform":"scale(1)"}},{"offset":0.25,"style":{"transform":"scale(1.1)"}},{"offset":0.75,"style":{"transform":"scale(1.1)"}}]});
});

test("animation-name renamed where the frames differ; starting: @starting-style differences (nested, !important), a rule under @media that does not hold left out", () => {
  const page = read(PAGE);
  expect(nodes(page.root).map((n) => ({ ...n, an: n.an ?? undefined, starting: n.starting ?? undefined }))).toEqual([{"id":"e2","an":"rise"},{"id":"e3","an":"grow, wk"},{"id":"e4","an":"grow@e4"},{"id":"e5::before","an":"rise"},{"id":"e6","an":"missing"},{"id":"e7","starting":{"style":{"opacity":"0","translate":"0px 16px"}}},{"id":"e8","starting":{"style":{"color":"red"}}},{"id":"e9","starting":{"style":{"margin-top":"20px","margin-right":"20px","margin-bottom":"20px","margin-left":"20px"}}},{"id":"e10","an":"rise2"},{"id":"e11","an":"later, pct"}].map((n: any) => ({ ...n, an: n.an ?? undefined, starting: n.starting ?? undefined })));
});

test("no animation, no @starting-style: no keyframes, no starting", () => {
  const page = read("<!doctype html><style>@keyframes k { to { opacity: 0 } } .x { transition: opacity 1s }</style><div class=x>x</div>");
  expect(page.keyframes).toEqual({});
  expect(nodes(page.root)).toEqual([]);
});
