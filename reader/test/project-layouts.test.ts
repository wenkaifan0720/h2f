import { describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPage } from "../src/build.ts";

const PNG_1X1 = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2dIAAAAASUVORK5CYII=",
  "base64",
);

function findByIdAttr(node: any, domId: string): any {
  if (!node || typeof node !== "object") return null;
  if (node.attrs?.id === domId) return node;
  for (const c of node.children ?? []) {
    const hit = findByIdAttr(c, domId);
    if (hit) return hit;
  }
  return null;
}

describe("project layouts and HTML/CSS resource graph", () => {
  test("honors first <base href> for links, stylesheets, inline styles, img/srcset, poster, and form action", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-base-"));
    try {
      mkdirSync(join(dir, "app/assets"), { recursive: true });
      mkdirSync(join(dir, "pages"), { recursive: true });
      writeFileSync(join(dir, "app/assets/theme.css"), "#box { color: rgb(10, 20, 30); }");
      writeFileSync(join(dir, "app/assets/bg.png"), PNG_1X1);
      writeFileSync(join(dir, "app/assets/hero.png"), PNG_1X1);
      writeFileSync(join(dir, "app/assets/poster.png"), PNG_1X1);

      const html = join(dir, "pages/view.html");
      writeFileSync(
        html,
        `<!doctype html><html><head>
          <base href="/app/">
          <base href="/ignored-second-base/">
          <link rel="stylesheet" href="assets/theme.css">
        </head><body>
          <div id="box" style="background-image: url('assets/bg.png')">Hello</div>
          <img id="pic" src="assets/hero.png" srcset="assets/hero.png 1x, assets/bg.png 2x">
          <video id="vid" poster="assets/poster.png"></video>
          <a id="lnk" href="docs/guide.html">Guide</a>
          <form id="frm" action="submit"><button id="btn" formaction="alt-submit">Go</button></form>
        </body></html>`,
      );
      const { page } = readPage(html, { viewport: { width: 390, height: 844 }, siteRoot: dir, ranges: false, states: false });
      const box = findByIdAttr(page.root, "box");
      const pic = findByIdAttr(page.root, "pic");
      const vid = findByIdAttr(page.root, "vid");
      const lnk = findByIdAttr(page.root, "lnk");
      const frm = findByIdAttr(page.root, "frm");
      const btn = findByIdAttr(page.root, "btn");

      expect(box.text.color).toBe("rgb(10, 20, 30)");
      expect(box.style["background-image"]).toContain("picture:");
      expect(pic.attrs.src).toStartWith("picture:");
      expect(vid.attrs.poster).toStartWith("picture:");
      expect(lnk.attrs.href).toBe("/app/docs/guide.html");
      expect(frm.attrs.action).toBe("/app/submit");
      expect(btn.attrs.formaction).toBe("/app/alt-submit");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("guards @import cycles with active stack while preserving legitimate repeated imports and @layer order", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-import-"));
    try {
      // Cycle: a.css -> b.css -> a.css
      writeFileSync(join(dir, "a.css"), `@import "./b.css"; #a { padding-top: 11px; }`);
      writeFileSync(join(dir, "b.css"), `@import "./a.css"; #b { padding-top: 22px; }`);
      // Diamond repeated import + @layer
      writeFileSync(join(dir, "shared.css"), `#dup { padding-left: 7px; }`);
      writeFileSync(join(dir, "left.css"), `@import "./shared.css"; #dup { padding-left: 15px; }`);
      writeFileSync(join(dir, "right.css"), `@import "./shared.css";`);
      writeFileSync(join(dir, "layered.css"), `#lay { color: rgb(200, 0, 0); }`);
      writeFileSync(
        join(dir, "main.css"),
        `@import "./a.css";
         @import "./left.css";
         @import "./right.css";
         @import "./layered.css" layer(base);
         #lay { color: rgb(0, 128, 0); }`,
      );
      const html = join(dir, "index.html");
      writeFileSync(
        html,
        `<!doctype html><html><head><link rel="stylesheet" href="main.css"></head>
         <body><div id="a">A</div><div id="b">B</div><div id="dup">D</div><div id="lay">L</div></body></html>`,
      );
      const { page, messages } = readPage(html, { viewport: { width: 390, height: 844 }, siteRoot: dir, ranges: false, states: false });
      expect(messages.list.some((m) => m.what.includes("@import cycle ignored"))).toBe(true);
      expect(findByIdAttr(page.root, "a").style["padding-top"]).toBe("11px");
      expect(findByIdAttr(page.root, "b").style["padding-top"]).toBe("22px");
      // right.css re-imported shared.css AFTER left.css, so 7px wins over 15px per CSS cascade.
      expect(findByIdAttr(page.root, "dup").style["padding-left"]).toBe("7px");
      // Unlayered #lay beats layer(base) #lay.
      expect(findByIdAttr(page.root, "lay").text.color).toBe("rgb(0, 128, 0)");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("detects dark-only and responsive media queries on <link media>, @import, and <style media>", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-media-link-"));
    try {
      writeFileSync(join(dir, "dark-link.css"), `#card { background-color: rgb(15, 23, 42); }`);
      writeFileSync(join(dir, "wide-link.css"), `#card { padding-top: 40px; }`);
      writeFileSync(join(dir, "dark-imp.css"), `#tag { background-color: rgb(99, 102, 241); }`);
      writeFileSync(join(dir, "entry.css"), `@import "./dark-imp.css" (prefers-color-scheme: dark);`);

      const html = join(dir, "index.html");
      writeFileSync(
        html,
        `<!doctype html><html><head>
          <style>#card { background-color: rgb(255, 255, 255); padding-top: 10px; } #tag { background-color: rgb(240, 240, 240); }</style>
          <link rel="stylesheet" href="dark-link.css" media="(prefers-color-scheme: dark)">
          <link rel="stylesheet" href="wide-link.css" media="(min-width: 768px)">
          <link rel="stylesheet" href="entry.css">
        </head><body><div id="card"><span id="tag">Hi</span></div></body></html>`,
      );
      const { page } = readPage(html, { viewport: { width: 390, height: 844 }, siteRoot: dir, states: false });
      const card = findByIdAttr(page.root, "card");
      const tag = findByIdAttr(page.root, "tag");

      expect(card.style["background-color"]).toBe("rgb(255, 255, 255)");
      expect(card.states?.["scheme:dark"]?.style?.["background-color"]).toBe("rgb(15, 23, 42)");
      expect(tag.states?.["scheme:dark"]?.style?.["background-color"]).toBe("rgb(99, 102, 241)");
      expect(card.ranges?.some((r: any) => r.min === 768 && r.style?.["padding-top"] === "40px")).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("resolves external <svg><use href='sprite.svg#id'> with scoped defs, viewBox, currentColor, and confinement", () => {
    const outer = mkdtempSync(join(tmpdir(), "h2f-svg-ext-"));
    try {
      const site = join(outer, "site");
      mkdirSync(join(site, "icons"), { recursive: true });
      writeFileSync(
        join(outer, "secret.svg"),
        `<svg xmlns="http://www.w3.org/2000/svg"><symbol id="leak" viewBox="0 0 10 10"><rect width="10" height="10"/></symbol></svg>`,
      );
      writeFileSync(
        join(site, "icons/sprite.svg"),
        `<svg xmlns="http://www.w3.org/2000/svg">
          <defs><linearGradient id="grad"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs>
          <symbol id="arrow" viewBox="0 0 24 24">
            <path d="M5 12h14" stroke="currentColor" fill="url(#grad)" stroke-width="2"/>
          </symbol>
        </svg>`,
      );
      writeFileSync(
        join(site, "icons/logo.svg"),
        `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><circle cx="16" cy="16" r="14" fill="#22c55e"/></svg>`,
      );
      const html = join(site, "index.html");
      writeFileSync(
        html,
        `<!doctype html><html><head><style>.ico { color: rgb(234, 88, 12); }</style></head><body>
          <img id="extImg" src="icons/logo.svg" width="32" height="32">
          <svg id="extUse" class="ico" width="24" height="24"><use href="icons/sprite.svg#arrow"></use></svg>
          <svg id="blockedUse" width="10" height="10"><use href="../secret.svg#leak"></use></svg>
        </body></html>`,
      );
      const { page, messages } = readPage(html, { viewport: { width: 390, height: 844 }, siteRoot: site, ranges: false, states: false });
      const extImg = findByIdAttr(page.root, "extImg");
      const extUse = findByIdAttr(page.root, "extUse");
      const blockedUse = findByIdAttr(page.root, "blockedUse");

      expect(extImg.attrs.src).toStartWith("picture:");
      expect(extUse.svg).toContain('href="#h2f_ext_0_arrow"');
      expect(extUse.svg).toContain('id="h2f_ext_0_arrow"');
      expect(extUse.svg).toContain('id="h2f_ext_0_grad"');
      expect(extUse.svg).toContain("url(#h2f_ext_0_grad)");
      expect(extUse.svg).toContain("viewBox=");
      expect(extUse.svg).toContain("currentColor");
      expect(extUse.text?.color).toBe("rgb(234, 88, 12)");
      // External path outside siteRoot must be blocked.
      expect(blockedUse.svg).not.toContain("h2f_ext_");
      expect(messages.list.some((m) => m.what.includes("external svg <use> file not found"))).toBe(true);
    } finally {
      rmSync(outer, { recursive: true, force: true });
    }
  });

  test("handles HTML fragments, standalone extraCss, Tailwind escaped classes, @property, and CSS nesting", () => {
    const dir = mkdtempSync(join(tmpdir(), "h2f-modern-"));
    try {
      const frag = join(dir, "card.html");
      writeFileSync(
        frag,
        `<section class="card bg-[#1e293b] md:p-6">
          <h2 id="title" class="title">Tailwind + Sass</h2>
        </section>`,
      );
      const css = join(dir, "bundle.css");
      writeFileSync(
        css,
        `@property --accent { syntax: "<color>"; inherits: true; initial-value: #38bdf8; }
         .bg-\\[\\#1e293b\\] { background-color: #1e293b; padding: 12px; }
         @media (min-width: 768px) { .md\\:p-6 { padding: 24px; } }
         .card {
           & .title { color: var(--accent); font-size: 20px; }
           &:hover .title { color: rgb(255, 255, 255); }
         }`,
      );
      const { page } = readPage(frag, { viewport: { width: 390, height: 844 }, siteRoot: dir, extraCss: [css] });
      const title = findByIdAttr(page.root, "title");
      const section = page.root.children.find((c: any) => c.tag === "body").children.find((c: any) => c.tag === "section");

      expect(section.style["background-color"]).toBe("rgb(30, 41, 59)");
      expect(section.style["padding-top"]).toBe("12px");
      expect(section.ranges?.some((r: any) => r.min === 768 && r.style?.["padding-top"] === "24px")).toBe(true);
      expect(title.text.color).toBe("rgb(56, 189, 248)");
      expect(Object.keys(title.states ?? {}).some((k) => k.endsWith(":hover"))).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
