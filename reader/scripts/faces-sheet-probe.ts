/**
 * One-time check (not run by the reader): how the resolver can give a page its stand-in faces without touching the
 * markup. Variants: old (the plainPage wrapper), init (adoptedStyleSheets from an init script), eval (adoptedStyleSheets
 * set by DevTools evaluation after load), cdp (CSS.createStyleSheet + CSS.setStyleSheetText). Each with the page's
 * scripts on and off (javaScriptEnabled false + Emulation.setScriptExecutionDisabled, as resolve.ts does), on a
 * doctype-less page with no head tag, and an XHTML page. Reads compatMode, whether the page's script and the init script
 * ran, the face's load status, and what the document holds.
 *   bun scripts/faces-sheet-probe.ts <font.ttf> <out.json>
 */
import { chromium } from "../../resolver/node_modules/playwright-core/index.mjs";
import { CHROME } from "../../resolver/src/paths.ts";
import { readFileSync, writeFileSync } from "node:fs";

const [fontFile, out] = process.argv.slice(2) as [string, string];
const ORIGIN = "http://h2f.probe";
const FACES = "@font-face{font-family:'H2F Probe';src:url('" + ORIGIN + "/__font/probe.ttf');font-display:swap;}";
const PAGE = "<title>p</title><style>p{font-family:'H2F Probe',monospace}</style>\n<p>Hello</p><script>document.documentElement.setAttribute('data-ran','1')</script>\n";
const XPAGE = '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>x</title><style>p{font-family:"H2F Probe",monospace}</style></head><body><p>Hello</p><script>document.documentElement.setAttribute("data-ran","1")</script></body></html>';
const wrap = (p: string) => '<!doctype html><html><head><meta charset="utf-8"><style data-h2f-own="">' + FACES + "</style></head><body>" + p + "</body></html>";
const ADOPT = "(() => { if (window.top !== window || window.__h2fFaces) return; const s = new CSSStyleSheet(); s.replaceSync(" + JSON.stringify(FACES) + "); s.__h2fOwn = true; window.__h2fFaces = s; document.adoptedStyleSheets = [...document.adoptedStyleSheets, s]; })()";
const INIT = "window.__h2fInit = 1;" + ADOPT;
const browser = await chromium.launch({ executablePath: CHROME, headless: true });
const rows: any[] = [];
for (const doc of ["html", "xhtml"] as const)
  for (const variant of ["old", "init", "eval", "cdp"] as const)
    for (const scriptsOff of [false, true]) {
      if (doc === "xhtml" && variant === "old") continue;
      const context = await browser.newContext({ javaScriptEnabled: !scriptsOff, viewport: { width: 800, height: 600 } });
      if (variant === "init") await context.addInitScript(INIT);
      await context.route("**/*", (route) => {
        const u = new URL(route.request().url());
        if (u.pathname === "/__font/probe.ttf") return route.fulfill({ status: 200, contentType: "font/ttf", body: readFileSync(fontFile) });
        if (u.pathname === "/page") {
          const body = doc === "xhtml" ? XPAGE : variant === "old" ? wrap(PAGE) : PAGE;
          return route.fulfill({ status: 200, contentType: doc === "xhtml" ? "application/xhtml+xml" : "text/html; charset=utf-8", body });
        }
        return route.abort();
      });
      const page = await context.newPage();
      const cdp = await context.newCDPSession(page);
      if (scriptsOff) await cdp.send("Emulation.setScriptExecutionDisabled", { value: true });
      await page.goto(ORIGIN + "/page", { waitUntil: "load" });
      let note = "";
      if (variant === "eval") await page.evaluate(ADOPT);
      if (variant === "cdp") {
        try {
          await cdp.send("DOM.enable"); await cdp.send("CSS.enable");
          const { frameTree } = (await cdp.send("Page.getFrameTree")) as any;
          const { styleSheetId } = (await cdp.send("CSS.createStyleSheet", { frameId: frameTree.frame.id })) as any;
          await cdp.send("CSS.setStyleSheetText", { styleSheetId, text: FACES });
        } catch (e) { note = String(e).split("\n")[0]!.slice(0, 200); }
      }
      const r = await page.evaluate(async () => {
        document.body?.offsetHeight;
        await document.fonts.ready;
        const p = document.querySelector("p")!;
        return {
          compatMode: document.compatMode,
          pageScriptRan: document.documentElement.getAttribute("data-ran") === "1",
          initRan: (window as any).__h2fInit === 1,
          faces: [...document.fonts].filter((f) => f.family.replace(/["']/g, "") === "H2F Probe").map((f) => f.status),
          check: document.fonts.check("16px 'H2F Probe'"),
          pWidth: p.getBoundingClientRect().width,
          styleSheets: document.styleSheets.length,
          adopted: document.adoptedStyleSheets.length,
          styleEls: document.querySelectorAll("style").length,
          headKids: document.head ? [...document.head.children].map((e) => e.localName).join(",") : null,
          bodyFirstText: JSON.stringify((document.body?.firstChild as any)?.data ?? (document.body?.firstChild as any)?.nodeName ?? null),
        };
      });
      rows.push({ doc, variant, scriptsOff, ...r, note });
      await context.close();
    }
await browser.close();
writeFileSync(out, JSON.stringify(rows, null, 1));
console.log(JSON.stringify(rows));
