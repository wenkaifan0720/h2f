import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expect, test } from "bun:test";
import { googleFontsCss, isWithinSiteRoot } from "./src/resolve.ts";

const sha = (s: string, n = 8) => createHash("sha1").update(s).digest("hex").slice(0, n);

test("googleFontsCss in offline mode fails cleanly without network fetch when uncached", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-gf-offline-"));
  try {
    expect(() => googleFontsCss("https://fonts.googleapis.com/css2?family=Inter:wght@400", dir, true)).toThrow(
      /offline, Google Fonts stylesheet not cached/,
    );
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("googleFontsCss in offline mode serves cached stylesheet and cached font files, and rejects uncached font files", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-gf-cache-"));
  try {
    const gfDir = join(dir, "gf");
    mkdirSync(gfDir, { recursive: true });
    const cssUrl = "https://fonts.googleapis.com/css2?family=Inter:wght@400";
    const fontUrl = "https://fonts.gstatic.com/s/inter/v18/inter-400.ttf";
    const cssFile = join(gfDir, `css-${sha(cssUrl, 16)}.css`);
    writeFileSync(
      cssFile,
      `@font-face { font-family: 'Inter'; font-style: normal; font-weight: 400; src: url(${fontUrl}) format('truetype'); }`,
    );

    // Font file not yet cached -> must throw in offline mode rather than shelling out to curl.
    expect(() => googleFontsCss(cssUrl, dir, true)).toThrow(/offline, Google Font file not cached/);

    // Cache the font file -> succeeds offline and rewrites URL to same-origin GF_PREFIX.
    const cachedName = `Inter-400-${sha(fontUrl)}.ttf`;
    writeFileSync(join(gfDir, cachedName), Buffer.from("\x00\x01\x00\x00dummyttf", "latin1"));
    const rewritten = googleFontsCss(cssUrl, dir, true);
    expect(rewritten).toContain(`/__h2f/gf/${cachedName}`);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("isWithinSiteRoot allows files inside root and rejects traversal and external symlinks", () => {
  const base = mkdtempSync(join(tmpdir(), "h2f-root-confine-"));
  try {
    const siteRoot = join(base, "site");
    const outside = join(base, "secret.txt");
    mkdirSync(siteRoot, { recursive: true });
    const inside = join(siteRoot, "ok.css");
    writeFileSync(inside, "body {}");
    writeFileSync(outside, "top-secret");
    const escapeLink = join(siteRoot, "escape.css");
    symlinkSync(outside, escapeLink);

    expect(isWithinSiteRoot(siteRoot, inside)).toBe(true);
    expect(isWithinSiteRoot(siteRoot, join(siteRoot, "../secret.txt"))).toBe(false);
    expect(isWithinSiteRoot(siteRoot, escapeLink)).toBe(false);
  } finally {
    rmSync(base, { recursive: true, force: true });
  }
});
