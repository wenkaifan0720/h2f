// Development diagnostic. Read the old preview's inline writes at its original design width.
// The script-free fixture builder never calls this on a raw or held-out document.
import { readFileSync } from "node:fs";
import { basename, extname } from "node:path";
import type { Browser } from "playwright-core";
import { definedFamilies, loadFaces } from "./fontmap.ts";
import { FONT_PREFIX, ORIGIN, facesScript, plainPage } from "./harness.ts";
import { standInFaces } from "./resolve.ts";

export async function previewChanges(browser: Browser, path: string) {
  const faces = standInFaces(loadFaces());
  const fonts = new Map(faces.map(f => [basename(f.file), f.file]));
  const html = plainPage(readFileSync(path, "utf8"), faces, definedFamilies(faces));
  const routes = JSON.parse(readFileSync(path.replace(/\.html$/, ".host.json"), "utf8")).routes;
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1, colorScheme: "light" });
  const facesInit = facesScript(faces);
  if (facesInit) await context.addInitScript(facesInit);
  try {
    await context.clock.setFixedTime(new Date("2026-11-28T10:00:00"));
    await context.route("**/*", async route => {
      const url = new URL(route.request().url());
      if (url.origin !== ORIGIN) return route.abort();
      if (url.pathname === "/preview.html") return route.fulfill({ contentType: "text/html", body: html });
      const file = routes[url.pathname + url.search] ?? (url.href.startsWith(FONT_PREFIX) ? fonts.get(decodeURIComponent(basename(url.pathname))) : undefined);
      if (!file) return route.abort();
      return route.fulfill({ contentType: extname(file) === ".jpg" ? "image/jpeg" : "font/ttf", body: readFileSync(file) });
    });
    const page = await context.newPage();
    await page.goto(ORIGIN + "/preview.html", { waitUntil: "networkidle" });
    await page.evaluate("document.fonts.ready.then(() => 0)");
    // The bench repeats fix() 40 ms after a font load or child-list change.
    await page.waitForTimeout(550);
    return await page.evaluate(source => {
      const before = new DOMParser().parseFromString(source, "text/html").querySelectorAll<HTMLElement>("#board *");
      const after = document.querySelectorAll<HTMLElement>("#board *");
      if (before.length !== after.length) throw new Error("preview changed its node count");
      const changed = [];
      for (let i = 0; i < before.length; i++) {
        const a = before[i]!, b = after[i]!;
        if (a.localName !== b.localName || a.getAttribute("data-p") !== b.getAttribute("data-p")) throw new Error("preview changed its node order");
        const props: Record<string, [string, string]> = {};
        for (const k of new Set([...a.style, ...b.style])) {
          const v = a.style.getPropertyValue(k), w = b.style.getPropertyValue(k);
          if (v !== w) props[k] = [v, w];
        }
        if (!Object.keys(props).length) continue;
        const data = Object.fromEntries([...b.attributes].filter(attr => attr.name.startsWith("data-") && a.getAttribute(attr.name) !== attr.value).map(attr => [attr.name, attr.value]));
        changed.push({ index: i, part: b.getAttribute("data-p"), label: b.getAttribute("layer-name") ?? b.textContent?.trim().slice(0, 72), props, data });
      }
      return changed;
    }, html);
  } finally { await context.close(); }
}
