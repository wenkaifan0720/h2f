import { expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";
import { expand } from "../src/expand.ts";

function read(html: string) {
  const dir = mkdtempSync(join(tmpdir(), "h2f-v3-"));
  try {
    const path = join(dir, "page.html");
    writeFileSync(path, "<!DOCTYPE html>" + html);
    const page = readPage(path, { viewport: { width: 390, height: 844 } }).page;
    expect(page.format).toBe("h2f.page/3");
    const nodes: any[] = [];
    function walk(n: any) { nodes.push(n); for (const c of n.children ?? []) walk(c); }
    walk(page.root);
    return (tag: string) => nodes.find(n => n.tag === tag);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test("conic zero is angular and linear zero remains a length", () => {
  expect(expand("background-image", "conic-gradient(#CF4500 0 33%, #F2F2F1 33% 100%)")[0]![1]).toContain("rgb(207, 69, 0) 0deg");
  expect(expand("background-image", "linear-gradient(red 0, blue)")[0]![1]).toContain("red 0px");
});

test("resolved accessible references, direction and logical edges survive region boundaries", () => {
  const get = read('<header><b id="first">Add</b><i id="second">item</i></header><main><button dir="rtl" lang="ar" tabindex="2" aria-hidden="false" aria-labelledby="first second" aria-describedby="desc" style="padding-inline-start:18px">+</button></main><p id="desc">To cart</p>');
  const b = get("button");
  expect(b.attrs).toMatchObject({dir:"rtl", lang:"ar", tabindex:"2", "aria-hidden":"false", "aria-labelledby":"first second", "aria-describedby":"desc"});
  expect(b.accessibleName).toBe("Add item");
  expect(b.accessibleDescription).toBe("To cart");
  expect(b.style["padding-inline-start"]).toBe("18px");
});

test("icon attributes preserve role and theme", () => {
  const icon = read('<style>:root{--quiet:#123456}@media(prefers-color-scheme:dark){:root{--quiet:#abcdef}}</style><icon color="var(--quiet)" name="bell"></icon>')("icon");
  expect(icon.vars.color).toBe("--quiet");
  expect(icon.attrs.color).toBe("#123456");
  expect(icon.states["scheme:dark"].attrs.color).toBe("#abcdef");
});

test("width by dark applies to SVG, token identity, progress shadow parts and icon attributes", () => {
  const get = read(`<style>:root { --a:red; --b:red; --c:#111 }
    progress::-webkit-progress-value {background:red}
    div {color:var(--a)}
    @media(min-width:450px) and (prefers-color-scheme:dark) {
      path{fill:white} div{color:var(--b)} :root{--c:#eee}
      progress::-webkit-progress-value {background:blue}
    }</style><svg><path fill="#111" d="M0 0h1v1Z"/></svg><progress max="0" value="0.8"></progress><div></div><icon color="var(--c)"></icon>`);
  function intersection(tag: string) {return get(tag).ranges.find((r:any) => r.min === 450).states["scheme:dark"];}
  expect(intersection("svg").svg).toContain("255, 255, 255");
  expect(intersection("progress").parts["progress-value"].style["background-color"]).toBe("blue");
  expect(intersection("div").vars.color).toBe("--b");
  expect(intersection("icon").attrs.color).toBe("#eee");
  expect(get("progress").control).toEqual({kind:"progress", max:1, value:0.8});
});

test("SVG outlined text paints stroke behind fill including nested spans", () => {
  for (const paint of ['paint-order="stroke"', 'style="paint-order:stroke fill; stroke:red; fill:white"']) {
    const xml = read(`<svg><text ${paint} fill="white" stroke="red"><tspan>Y</tspan></text></svg>`)("svg").svg;
    expect(xml.match(/<text /g)).toHaveLength(2);
    const [, back, front] = xml.split("<text ");
    expect(back).not.toContain("fill:white");
    expect(front).not.toContain("stroke:red");
    expect(xml).toMatch(/<text [^>]*fill="none".*<text [^>]*stroke="none"/);
  }
});


test("picker defaults follow host theme only for native colors", () => {
  expect(read('<input type="date">')("input").control.nativeColor).toBe(true);
  expect(read('<input type="date" style="color: black">')("input").control.nativeColor).toBeUndefined();
});
