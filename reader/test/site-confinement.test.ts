import { describe, expect, test } from "bun:test";
import { mkdtempSync, mkdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ORIGIN, Site } from "../src/site.ts";

describe("Site canonical path confinement", () => {
  test("blocks symlink escape, traversal, malformed percent-encoding, and arbitrary file: URLs", () => {
    const base = mkdtempSync(join(tmpdir(), "h2f-site-confine-"));
    try {
      const siteRoot = join(base, "site");
      const outside = join(base, "outside");
      const fontsDir = join(base, "fonts");
      mkdirSync(siteRoot, { recursive: true });
      mkdirSync(outside, { recursive: true });
      mkdirSync(join(fontsDir, "gf"), { recursive: true });

      const htmlPath = join(siteRoot, "index.html");
      const okCss = join(siteRoot, "app.css");
      const secretFile = join(outside, "secret.css");
      const fontFile = join(fontsDir, "inter.ttf");
      const gfFont = join(fontsDir, "gf", "cached.ttf");
      writeFileSync(htmlPath, "<h1>hi</h1>");
      writeFileSync(okCss, "body { color: red; }");
      writeFileSync(secretFile, "/* secret */");
      writeFileSync(fontFile, "font-bytes");
      writeFileSync(gfFont, "gf-bytes");

      // Symlink escaping siteRoot to outside directory (must be blocked)
      symlinkSync(secretFile, join(siteRoot, "leak.css"));
      // Symlink pointing into authorized fontsDir (must be allowed, as dev_audit stages fonts/)
      symlinkSync(fontsDir, join(siteRoot, "fonts"));

      const site = new Site(siteRoot, htmlPath, fontsDir, null);

      // Confined file succeeds
      expect(site.fileOf(`${ORIGIN}/app.css`)).not.toBeNull();
      // Authorized fonts symlink succeeds
      expect(site.fileOf(`${ORIGIN}/fonts/inter.ttf`)).not.toBeNull();
      // Cached GF font succeeds
      expect(site.fileOf(`${ORIGIN}/__h2f/gf/cached.ttf`)).not.toBeNull();
      // Symlink escape to outside directory is blocked
      expect(site.fileOf(`${ORIGIN}/leak.css`)).toBeNull();
      // Lexical traversal is blocked
      expect(site.fileOf(`${ORIGIN}/../outside/secret.css`)).toBeNull();
      // GF cache traversal is blocked
      expect(site.fileOf(`${ORIGIN}/__h2f/gf/../../outside/secret.css`)).toBeNull();
      // Malformed percent-encoding does not throw and returns null
      expect(site.fileOf(`${ORIGIN}/%E0%A4%A`)).toBeNull();
      // Arbitrary file:// outside siteRoot is blocked
      expect(site.fileOf(`file://${secretFile}`)).toBeNull();
      // Confined file:// inside fontsDir is allowed
      expect(site.fileOf(`file://${fontFile}`)).not.toBeNull();
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });
});
