#!/usr/bin/env bun
/**
 * Local h2f Dev-Loop Multi-Viewport + Dark-Mode + Scroll + Interaction + Visual-MAE Audit Harness.
 *
 * Intentionally local-only (NOT wired into CI) so developers can measure:
 *   1. Conversion latency (`resolveMs` via `reader` or `resolver`, plus `emitMs`)
 *   2. Generated Dart compactness (lines, largest classes, css_box count, zero unlowered keyframes)
 *   3. `dart analyze` cleanliness (0 errors)
 *   4. Multi-viewport visual parity (`1280x900` Light, `1280x900` Dark, `390x900` Light) vs Target HTML
 *   5. Live scroll + sticky-top / sticky-left / fixed-bottom pinning
 *   6. Live interactive clicks via Flutter semantics tree (zero page/console errors)
 *
 * Usage:
 *   bun tools/dev_audit/audit.ts --suite <suite.json> [--engine reader|resolver] [--only slug1,slug2] [--out <dir>] [--skip-web]
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { PNG } from "pngjs";

const H2F_ROOT = path.resolve(import.meta.dir, "../..");
const FLUTTER = process.env.H2F_FLUTTER || "/Users/wenkaifan/fvm/versions/3.47.0/bin/flutter";
const DART = process.env.H2F_DART || "/Users/wenkaifan/fvm/versions/3.47.0/bin/dart";
const CHROME = process.env.H2F_CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";

interface ScreenSpec {
  id: string;
  html: string;
  viewport?: { width: number; height: number };
  dark?: boolean;
  stickyTop?: boolean;
  stickyLeft?: boolean;
  fixedBottom?: boolean;
  expectScroll?: boolean;
  clicks1280?: string[];
  clicks390?: string[];
}

interface SuiteApp {
  slug: string;
  name: string;
  picsDir?: string;
  fontsDir?: string;
  screens: ScreenSpec[];
}

interface SuiteManifest {
  fontsDir?: string;
  apps: SuiteApp[];
}

function parseArgs(argv: string[]) {
  const out: Record<string, string | boolean> = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]!;
    if (!a.startsWith("--")) continue;
    const key = a.slice(2);
    if (i + 1 < argv.length && !argv[i + 1]!.startsWith("--")) {
      out[key] = argv[++i]!;
    } else {
      out[key] = true;
    }
  }
  return out;
}

function fontFaceCss(fontsDir: string, urlPrefix: string): string {
  const map: Array<[string, string]> = [
    ["Inter", "Inter.ttf"],
    ["Inter Tight", "InterTight.ttf"],
    ["Plus Jakarta Sans", "PlusJakartaSans.ttf"],
    ["Fraunces", "Fraunces.ttf"],
    ["Manrope", "Manrope.ttf"],
    ["DM Sans", "DMSans.ttf"],
    ["DM Serif Display", "DMSerifDisplay.ttf"],
    ["Geist", "Geist.ttf"],
    ["Geist Mono", "GeistMono.ttf"],
    ["Archivo", "Archivo.ttf"],
    ["Sora", "Sora.ttf"],
    ["Space Grotesk", "SpaceGrotesk.ttf"],
  ];
  const out: string[] = [];
  for (const [fam, file] of map) {
    if (fs.existsSync(path.join(fontsDir, file))) {
      out.push(
        `@font-face{font-family:'${fam}';src:url('${urlPrefix}${file}') format('truetype');font-weight:100 900;font-style:normal;font-display:block;}`,
      );
    }
  }
  return out.join("\n");
}

function wrapHtml(frag: string, fontsDir: string, picsDir: string | undefined, urlMode: "reader" | "file" | "http"): string {
  let body = frag;
  if (urlMode !== "reader" && picsDir && fs.existsSync(picsDir)) {
    body = body.replace(/picture:([a-zA-Z0-9_-]+)/g, (m, pid) => {
      for (const ext of [".jpg", ".png", ".webp"]) {
        const p = path.join(picsDir, `${pid}${ext}`);
        if (fs.existsSync(p)) {
          return urlMode === "file" ? `file://${p}` : `pictures/${pid}${ext}`;
        }
      }
      return m;
    });
  }
  const fcss = fontFaceCss(fontsDir, urlMode === "file" ? `file://${fontsDir}/` : `fonts/`);
  const hasDoc = /<!doctype|<html\b/i.test(body);
  if (hasDoc) {
    return body.replace(/<\/head>/i, `<style>${fcss}</style></head>`);
  }
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>${fcss}\nhtml,body{margin:0;padding:0;}*{box-sizing:border-box;}</style></head><body>${body}</body></html>`;
}

function pixelMae(bufA: Buffer, bufB: Buffer, crop?: { x: number; y: number; w: number; h: number }): { mae: number; diffPct: number } {
  const a = PNG.sync.read(bufA);
  const b = PNG.sync.read(bufB);
  const x0 = crop?.x ?? 0;
  const y0 = crop?.y ?? 0;
  const w = Math.min(crop?.w ?? a.width, a.width - x0, b.width - x0);
  const h = Math.min(crop?.h ?? a.height, a.height - y0, b.height - y0);
  let sum = 0;
  let big = 0;
  const total = Math.max(1, w * h);
  for (let y = y0; y < y0 + h; y++) {
    for (let x = x0; x < x0 + w; x++) {
      const iA = (y * a.width + x) * 4;
      const iB = (y * b.width + x) * 4;
      const dr = Math.abs(a.data[iA]! - b.data[iB]!);
      const dg = Math.abs(a.data[iA + 1]! - b.data[iB + 1]!);
      const db = Math.abs(a.data[iA + 2]! - b.data[iB + 2]!);
      const d = (dr + dg + db) / 3;
      sum += d;
      if (d > 14) big++;
    }
  }
  return { mae: +(sum / total).toFixed(2), diffPct: +((big / total) * 100).toFixed(2) };
}

function verticalCentroid(buf: Buffer): number {
  const img = PNG.sync.read(buf);
  const bgR = img.data[0]!, bgG = img.data[1]!, bgB = img.data[2]!;
  let wSum = 0, wySum = 0;
  for (let y = 0; y < img.height; y += 2) {
    for (let x = 0; x < img.width; x += 2) {
      const i = (y * img.width + x) * 4;
      const d = Math.abs(img.data[i]! - bgR) + Math.abs(img.data[i + 1]! - bgG) + Math.abs(img.data[i + 2]! - bgB);
      if (d > 24) {
        wSum += d;
        wySum += d * y;
      }
    }
  }
  return wSum > 0 ? +(wySum / wSum).toFixed(1) : img.height / 2;
}

function dartClassName(id: string): string {
  return id
    .split(/[^a-zA-Z0-9]+/)
    .filter(Boolean)
    .map((p) => p[0]!.toUpperCase() + p.slice(1))
    .join("");
}

function dartFileStem(id: string): string {
  return id.toLowerCase().replace(/[^a-z0-9]+/g, "_").replace(/^_|_$/g, "");
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const suitePath = path.resolve(String(args.suite || ""));
  if (!args.suite || !fs.existsSync(suitePath)) {
    console.error("Usage: bun tools/dev_audit/audit.ts --suite <suite.json> [--engine reader|resolver] [--only slug1,slug2] [--out <dir>] [--skip-web]");
    process.exit(2);
  }
  const engine = String(args.engine || "reader") as "reader" | "resolver";
  const only = typeof args.only === "string" ? new Set(args.only.split(",").map((s) => s.trim()).filter(Boolean)) : null;
  const skipWeb = Boolean(args["skip-web"]);
  const outDir = path.resolve(String(args.out || `/tmp/h2f_dev_audit_${engine}`));
  fs.rmSync(outDir, { recursive: true, force: true });
  fs.mkdirSync(outDir, { recursive: true });

  const manifest = JSON.parse(fs.readFileSync(suitePath, "utf8")) as SuiteManifest;
  const apps = manifest.apps.filter((a) => !only || only.has(a.slug));
  const defaultFontsDir = manifest.fontsDir || "/Users/wenkaifan/Dev/drip-h2f/packages/design_catalog/fonts";

  console.log(`\n=== h2f dev_audit | engine=${engine} | apps=${apps.length} | out=${outDir} ===\n`);

  const stageDir = path.join(outDir, "stage");
  const pagesDir = path.join(outDir, "pages");
  const pkgDir = path.join(outDir, "pkg");
  const shotsDir = path.join(outDir, "shots");
  fs.mkdirSync(stageDir, { recursive: true });
  fs.mkdirSync(pagesDir, { recursive: true });
  fs.mkdirSync(shotsDir, { recursive: true });

  // Dynamic import of chosen engine
  const readerMod = engine === "reader" ? await import(path.join(H2F_ROOT, "reader/src/build.ts")) : null;
  const resolverMod = engine === "resolver" ? await import(path.join(H2F_ROOT, "resolver/src/resolve.ts")) : null;
  const pw = !skipWeb || engine === "resolver" ? await import("playwright-core") : null;
  const resolveBrowser = engine === "resolver" ? await pw!.chromium.launch({ executablePath: CHROME, headless: true }) : null;

  interface ScreenItem {
    app: SuiteApp;
    screen: ScreenSpec;
    key: string;
    vw: number;
    vh: number;
    pageJsonDir: string;
    targetHtmlPath: string;
    resolveMs: number;
    readerMsgs: number;
  }

  const items: ScreenItem[] = [];
  const sharedPics = path.join(pagesDir, "pics");
  fs.mkdirSync(sharedPics, { recursive: true });

  try {
    for (const app of apps) {
      const fontsDir = app.fontsDir || defaultFontsDir;
      const targetDir = path.join(outDir, "targets", app.slug);
      fs.mkdirSync(targetDir, { recursive: true });
      if (fs.existsSync(fontsDir)) {
        const dstFonts = path.join(targetDir, "fonts");
        if (!fs.existsSync(dstFonts)) fs.symlinkSync(fontsDir, dstFonts);
        const stageFonts = path.join(stageDir, "fonts");
        if (!fs.existsSync(stageFonts)) fs.symlinkSync(fontsDir, stageFonts);
      }
      if (app.picsDir && fs.existsSync(app.picsDir)) {
        const dstPics = path.join(targetDir, "pictures");
        if (!fs.existsSync(dstPics)) fs.symlinkSync(app.picsDir, dstPics);
        for (const f of fs.readdirSync(app.picsDir)) {
          if (/\.(jpg|jpeg|png|webp|gif|svg)$/i.test(f)) {
            const dst = path.join(sharedPics, f);
            if (!fs.existsSync(dst)) fs.copyFileSync(path.join(app.picsDir, f), dst);
          }
        }
      }

      for (const scr of app.screens) {
        const key = `${app.slug}__${scr.id}`;
        const vw = scr.viewport?.width ?? 1024;
        const vh = scr.viewport?.height ?? 1280;
        const raw = fs.readFileSync(scr.html, "utf8");

        // Stage HTML for engine (relative fonts/ + raw picture:<id> work identically in both reader and resolver)
        const stageHtmlPath = path.join(stageDir, `${key}.html`);
        fs.writeFileSync(stageHtmlPath, wrapHtml(raw, fontsDir, app.picsDir, "reader"));

        // Target HTML for HTTP comparison (relative fonts/ & pictures/)
        const targetHtmlPath = path.join(targetDir, `${scr.id}.html`);
        fs.writeFileSync(targetHtmlPath, wrapHtml(raw, fontsDir, app.picsDir, "http"));

        const pDir = path.join(pagesDir, key);
        fs.mkdirSync(pDir, { recursive: true });

        const t0 = performance.now();
        let readerMsgs = 0;
        if (engine === "reader") {
          const { page, messages } = readerMod!.readPage(stageHtmlPath, {
            viewport: { width: vw, height: vh },
            siteRoot: stageDir,
            fontsDir,
            picsDir: sharedPics,
            ranges: true,
            states: true,
          });
          page.id = key;
          fs.writeFileSync(path.join(pDir, "page.json"), JSON.stringify(page));
          readerMsgs = messages.list?.length ?? 0;
        } else {
          await resolverMod!.resolvePage(resolveBrowser!, {
            html: stageHtmlPath,
            out: pDir,
            widths: [],
            ranges: true,
            states: true,
            scriptsOff: true,
            pageId: key,
            siteRoot: stageDir,
            picsDir: sharedPics,
            fontsDir,
            faces: [],
            viewport: { width: vw, height: vh },
          });
        }
        const resolveMs = Math.round(performance.now() - t0);
        items.push({ app, screen: scr, key, vw, vh, pageJsonDir: pDir, targetHtmlPath, resolveMs, readerMsgs });
        console.log(`  [resolve:${engine}] ${key.padEnd(32)} ${String(resolveMs).padStart(6)}ms  msgs=${readerMsgs}`);
      }
    }
  } finally {
    if (resolveBrowser) await resolverMod!.closeBrowserFast(resolveBrowser);
  }

  // Emit all screens into one Flutter package via h2f:h2f convert
  console.log(`\nEmitting ${items.length} screens via h2f emitter...`);
  const tEmit0 = performance.now();
  execFileSync(
    DART,
    [
      "run",
      path.join(H2F_ROOT, "emitter/bin/h2f.dart"),
      "convert",
      ...items.map((it) => it.pageJsonDir),
      "-o",
      pkgDir,
      "--name",
      "dev_audit_pkg",
      "--fonts-dir",
      defaultFontsDir,
      "--no-split-sections",
      "--fold-repeats",
    ],
    {
      cwd: path.join(H2F_ROOT, "emitter"),
      env: { ...process.env, PATH: `${path.dirname(DART)}:${process.env.PATH}` },
      stdio: "inherit",
    },
  );
  const totalEmitMs = Math.round(performance.now() - tEmit0);
  console.log(`Emitted ${items.length} screens in ${totalEmitMs}ms`);

  // Inspect generated Dart metrics per screen + full physical lib/ inventory
  function walkDartFiles(dir: string): string[] {
    if (!fs.existsSync(dir)) return [];
    const out: string[] = [];
    for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, ent.name);
      if (ent.isDirectory()) out.push(...walkDartFiles(full));
      else if (ent.isFile() && ent.name.endsWith(".dart")) out.push(full);
    }
    return out.sort();
  }
  const approxTokens = (s: string) => (s.match(/[A-Za-z_]\w*|\d+(?:\.\d+)?|[^\s]/g) || []).length;
  const allLibDart = walkDartFiles(path.join(pkgDir, "lib"));
  let physicalLibDartLines = 0;
  let physicalLibDartTokens = 0;
  const libLinesByRole: Record<string, number> = { screens: 0, styles: 0, theme: 0, components: 0, runtime: 0, barrel: 0 };
  for (const fp of allLibDart) {
    const rel = path.relative(path.join(pkgDir, "lib"), fp).replace(/\\/g, "/");
    const txt = fs.readFileSync(fp, "utf8");
    const lines = txt ? txt.split("\n").length : 0;
    physicalLibDartLines += lines;
    physicalLibDartTokens += approxTokens(txt);
    if (!rel.includes("/")) libLinesByRole.barrel! += lines;
    else if (rel.endsWith("_styles.dart") || rel.includes("shared_styles.dart")) libLinesByRole.styles! += lines;
    else if (rel.includes("tokens.dart") || rel.includes("/theme/")) libLinesByRole.theme! += lines;
    else if (rel.includes("components.dart") || rel.includes("/components/")) libLinesByRole.components! += lines;
    else if (/(?:css_states|form_controls|navigation|html_request|placeholders)\.dart$|\/runtime\//.test(rel)) libLinesByRole.runtime! += lines;
    else libLinesByRole.screens! += lines;
  }

  const dartMetrics = new Map<string, {
    screenLines: number;
    stylesLines: number;
    totalLines: number;
    unloweredKeyframes: number;
    isDark: number;
    sticky: number;
    fixed: number;
    topClasses: string;
  }>();

  let grandTotalLines = 0;
  for (const it of items) {
    const stem = dartFileStem(it.key);
    const scrCandidates = [
      path.join(pkgDir, "lib/src", `${stem}.dart`),
      path.join(pkgDir, "lib/src/screens", `${stem}.dart`),
      path.join(pkgDir, "lib/src/screens", stem, `${stem}.dart`),
    ];
    const styCandidates = [
      path.join(pkgDir, "lib/src", `${stem}_styles.dart`),
      path.join(pkgDir, "lib/src/screens", `${stem}_styles.dart`),
      path.join(pkgDir, "lib/src/screens", stem, `${stem}_styles.dart`),
    ];
    const scrFile = scrCandidates.find((f) => fs.existsSync(f)) ?? scrCandidates[0]!;
    const styFile = styCandidates.find((f) => fs.existsSync(f)) ?? styCandidates[0]!;
    const sTxt = fs.existsSync(scrFile) ? fs.readFileSync(scrFile, "utf8") : "";
    const stTxt = fs.existsSync(styFile) ? fs.readFileSync(styFile, "utf8") : "";
    const sL = sTxt ? sTxt.split("\n").length : 0;
    const stL = stTxt ? stTxt.split("\n").length : 0;
    grandTotalLines += sL;

    const parts = sTxt.split(/\n(?=class )/);
    const top = parts
      .map((p) => {
        const m = /^class (\w+)/.exec(p);
        return { n: p.split("\n").length, name: m ? m[1]! : "top" };
      })
      .sort((a, b) => b.n - a.n)
      .slice(0, 2)
      .map((x) => `${x.n}L ${x.name}`)
      .join(", ");

    dartMetrics.set(it.key, {
      screenLines: sL,
      stylesLines: stL,
      totalLines: sL + stL,
      unloweredKeyframes: (sTxt.match(/context\.keyframes\(/g) || []).length,
      isDark: (sTxt.match(/\bisDark\b/g) || []).length,
      sticky: (sTxt.match(/\bSticky(?:Block)?\(/g) || []).length,
      fixed: (sTxt.match(/\bFixedLayer\(/g) || []).length,
      topClasses: top,
    });
  }

  // Always run `flutter pub get` & `dart analyze` on the emitted package!
  console.log(`\nRunning flutter pub get + dart analyze on emitted package...`);
  execFileSync(FLUTTER, ["pub", "get"], { cwd: pkgDir, env: { ...process.env, PATH: `${path.dirname(FLUTTER)}:${process.env.PATH}` }, stdio: "pipe" });
  let analyzeOk = true;
  let analyzeOut = "";
  try {
    analyzeOut = execFileSync(DART, ["analyze", "lib/"], {
      cwd: pkgDir,
      env: { ...process.env, PATH: `${path.dirname(DART)}:${process.env.PATH}` },
      encoding: "utf8",
    });
  } catch (e: any) {
    analyzeOk = false;
    analyzeOut = String(e.stdout || "") + "\n" + String(e.stderr || "");
    console.error("ANALYZE FAILED:\n", analyzeOut.slice(0, 2500));
  }
  console.log(`dart analyze lib/: ${analyzeOk ? "PASS (0 issues)" : "FAIL"}`);

  const reportRows: any[] = [];

  if (skipWeb || !analyzeOk) {
    for (const it of items) {
      const m = dartMetrics.get(it.key)!;
      reportRows.push({
        key: it.key,
        resolveMs: it.resolveMs,
        readerMsgs: it.readerMsgs,
        ...m,
        analyzeOk,
      });
    }
    const summary = {
      engine,
      totalResolveMs: items.reduce((a, b) => a + b.resolveMs, 0),
      totalEmitMs,
      grandTotalLines,
      physicalLibDartLines,
      physicalLibDartTokens,
      libLinesByRole,
      analyzeOk,
      rows: reportRows,
    };
    fs.writeFileSync(path.join(outDir, "report.json"), JSON.stringify(summary, null, 2));
    printTable(summary);
    if (!analyzeOk) process.exit(1);
    return;
  }

  // Build ONE Flutter Web harness app hosting all screens via `?screen=<key>&theme=light|dark`
  const webAppDir = path.join(outDir, "web_app");
  fs.mkdirSync(path.join(webAppDir, "lib"), { recursive: true });
  fs.mkdirSync(path.join(webAppDir, "web"), { recursive: true });

  // Copy font + picture assets from pkgDir so Flutter Web loads exact fonts & photos
  const pubLines = [
    "name: dev_audit_web",
    "publish_to: none",
    "environment:",
    "  sdk: ^3.10.0",
    "dependencies:",
    "  flutter:",
    "    sdk: flutter",
    "  dev_audit_pkg:",
    `    path: ${pkgDir}`,
    "flutter:",
    "  uses-material-design: false",
  ];
  fs.writeFileSync(path.join(webAppDir, "pubspec.yaml"), pubLines.join("\n") + "\n");

  fs.writeFileSync(
    path.join(webAppDir, "web/index.html"),
    `<!DOCTYPE html><html><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>h2f dev audit</title></head><body><script src="flutter_bootstrap.js" async></script></body></html>`,
  );

  const cases = items.map((it) => `      '${it.key}' => const ${dartClassName(it.key)}(),`).join("\n");
  fs.writeFileSync(
    path.join(webAppDir, "lib/main.dart"),
    `import 'package:dev_audit_pkg/dev_audit_pkg.dart';
import 'package:flutter/widgets.dart';

void main() {
  final uri = Uri.base;
  final screenKey = uri.queryParameters['screen'] ?? '${items[0]!.key}';
  final isDark = uri.queryParameters['theme'] == 'dark';
  runApp(_AuditHost(screenKey: screenKey, isDark: isDark));
}

class _AuditHost extends StatelessWidget {
  const _AuditHost({required this.screenKey, required this.isDark});
  final String screenKey;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final screen = switch (screenKey) {
${cases}
      _ => const SizedBox.shrink(),
    };
    return WidgetsApp(
      color: isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
      debugShowCheckedModeBanner: false,
      builder: (context, _) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(platformBrightness: isDark ? Brightness.dark : Brightness.light),
          child: Directionality(textDirection: TextDirection.ltr, child: screen),
        );
      },
    );
  }
}
`,
  );

  console.log(`\nBuilding single Flutter Web harness for all ${items.length} screens...`);
  const tWeb0 = performance.now();
  execFileSync(FLUTTER, ["pub", "get"], { cwd: webAppDir, env: { ...process.env, PATH: `${path.dirname(FLUTTER)}:${process.env.PATH}` }, stdio: "pipe" });
  execFileSync(FLUTTER, ["build", "web", "--release", "--no-wasm-dry-run"], {
    cwd: webAppDir,
    env: { ...process.env, PATH: `${path.dirname(FLUTTER)}:${process.env.PATH}` },
    stdio: "inherit",
  });
  console.log(`Built Flutter Web harness in ${Math.round((performance.now() - tWeb0) / 1000)}s`);

  const webBuildDir = path.join(webAppDir, "build/web");
  const server = Bun.serve({
    port: 0,
    fetch(req) {
      const url = new URL(req.url);
      let rel = decodeURIComponent(url.pathname).replace(/^\/+/, "");
      let filePath = "";
      if (rel.startsWith("web/")) {
        filePath = path.join(webBuildDir, rel.slice(4) || "index.html");
      } else if (rel.startsWith("targets/")) {
        filePath = path.join(outDir, rel);
      } else {
        return new Response("Not found", { status: 404 });
      }
      if (fs.existsSync(filePath) && fs.statSync(filePath).isDirectory()) {
        filePath = path.join(filePath, "index.html");
      }
      if (!fs.existsSync(filePath)) return new Response("Not found", { status: 404 });
      return new Response(Bun.file(filePath));
    },
  });
  const baseUrl = `http://127.0.0.1:${server.port}`;

  const browser = await pw!.chromium.launch({ executablePath: CHROME, headless: true });
  try {
    for (const it of items) {
      const m = dartMetrics.get(it.key)!;
      const row: any = {
        key: it.key,
        resolveMs: it.resolveMs,
        readerMsgs: it.readerMsgs,
        ...m,
        analyzeOk,
        errors: [] as string[],
        viewports: {} as Record<string, any>,
      };

      const vps: Array<{ vw: number; vh: number; theme: "light" | "dark"; tag: string; clicks: string[]; testScroll: boolean }> = [
        { vw: 1280, vh: 900, theme: "light", tag: "1280_light", clicks: it.screen.clicks1280 || [], testScroll: true },
        ...(it.screen.dark !== false
          ? [{ vw: 1280, vh: 900, theme: "dark" as const, tag: "1280_dark", clicks: [], testScroll: false }]
          : []),
        { vw: 390, vh: 900, theme: "light", tag: "390_light", clicks: it.screen.clicks390 || [], testScroll: false },
      ];

      for (const vp of vps) {
        const ctxH = await browser.newContext({ viewport: { width: vp.vw, height: vp.vh }, colorScheme: vp.theme });
        const pH = await ctxH.newPage();
        await pH.goto(`${baseUrl}/targets/${it.app.slug}/${it.screen.id}.html`, { waitUntil: "networkidle" });
        await pH.evaluate(async () => {
          await document.fonts.ready;
          await Promise.all(Array.from(document.images).map((i) => (i.complete ? null : new Promise((r) => { i.onload = i.onerror = r; }))));
        });
        await pH.waitForTimeout(150);
        const ov = await pH.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth + 2);
        const htmlPng = await pH.screenshot();

        const ctxF = await browser.newContext({ viewport: { width: vp.vw, height: vp.vh }, colorScheme: vp.theme });
        const pF = await ctxF.newPage();
        pF.on("pageerror", (e) => row.errors.push(`${vp.tag} PAGEERROR: ${e.message}`));
        pF.on("console", (msg) => {
          if (msg.type() === "error" && !msg.text().includes("favicon")) row.errors.push(`${vp.tag} CONSOLE: ${msg.text()}`);
        });
        await pF.goto(`${baseUrl}/web/index.html?screen=${encodeURIComponent(it.key)}&theme=${vp.theme}`, { waitUntil: "networkidle" });
        await pF.waitForTimeout(3800);
        const fltPng = await pF.screenshot();

        const { mae, diffPct } = pixelMae(htmlPng, fltPng);
        const cyDiff = +Math.abs(verticalCentroid(htmlPng) - verticalCentroid(fltPng)).toFixed(1);

        let scrollMoved: boolean | null = null;
        let stickyTopOk: boolean | null = null;
        let stickyLeftOk: boolean | null = null;
        let fixedBottomOk: boolean | null = null;
        let liveResizeOk: boolean | null = null;

        if (vp.testScroll) {
          await pF.mouse.move(Math.round(vp.vw * 0.65), Math.round(vp.vh * 0.5));
          for (let i = 0; i < 6; i++) {
            await pF.mouse.wheel(0, 110);
            await pF.waitForTimeout(70);
          }
          await pF.waitForTimeout(300);
          const scrollPng = await pF.screenshot();
          const bodyDiff = pixelMae(fltPng, scrollPng, { x: Math.round(vp.vw * 0.25), y: 120, w: Math.round(vp.vw * 0.7), h: vp.vh - 240 });
          scrollMoved = bodyDiff.diffPct > 5;
          if (it.screen.stickyTop) {
            stickyTopOk = pixelMae(fltPng, scrollPng, { x: 0, y: 0, w: vp.vw, h: 52 }).mae < 12;
          }
          if (it.screen.stickyLeft) {
            stickyLeftOk = pixelMae(fltPng, scrollPng, { x: 0, y: 40, w: 180, h: 500 }).mae < 12;
          }
          if (it.screen.fixedBottom) {
            fixedBottomOk = pixelMae(fltPng, scrollPng, { x: 300, y: vp.vh - 76, w: 680, h: 68 }).mae < 14;
          }
          // scroll back to top
          for (let i = 0; i < 8; i++) {
            await pF.mouse.wheel(0, -140);
            await pF.waitForTimeout(50);
          }
          await pF.waitForTimeout(250);
        }

        const clicksOut: Array<{ label: string; found: boolean; changed: boolean; htmlFound: boolean; htmlChanged: boolean }> = [];
        if (vp.clicks.length > 0) {
          await pF.evaluate(() => (document.querySelector("flt-semantics-placeholder") as HTMLElement | null)?.click());
          await pF.waitForTimeout(600);
          const findFlutterTarget = (q: string) =>
            pF.evaluate(({ q, vw, vh }) => {
              const ql = q.toLowerCase();
              const esc = ql.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
              const re = new RegExp(`(?:^|\\W)${esc}(?:$|\\W)`, "i");
              const interactiveRoles = new Set(["button", "checkbox", "radio", "tab", "switch", "link", "option", "menuitem"]);
              const cands: Array<{ text: string; x: number; y: number; area: number; exact: boolean; interactive: boolean }> = [];
              for (const el of document.querySelectorAll("flt-semantics")) {
                const text = ((el.getAttribute("aria-label") || "") + " " + (el.textContent || "")).replace(/\s+/g, " ").trim();
                if (!text || text.length > 120) continue;
                const r = el.getBoundingClientRect();
                if (r.width <= 2 || r.height <= 2 || r.width > Math.min(480, vw) || r.height > 160) continue;
                const cx = Math.round(r.x + r.width / 2), cy = Math.round(r.y + r.height / 2);
                if (cy < 6 || cy > vh - 6 || cx < 0 || cx > vw) continue;
                if (text.toLowerCase().includes(ql) && re.test(text)) {
                  const role = (el.getAttribute("role") || "").toLowerCase();
                  const interactive = interactiveRoles.has(role) || el.hasAttribute("tabindex") || el.hasAttribute("aria-checked") || el.hasAttribute("aria-pressed");
                  cands.push({ text, x: cx, y: cy, area: r.width * r.height, exact: text.toLowerCase() === ql, interactive });
                }
              }
              cands.sort((a, b) =>
                a.interactive !== b.interactive
                  ? (a.interactive ? -1 : 1)
                  : a.exact !== b.exact
                    ? (a.exact ? -1 : 1)
                    : a.area - b.area,
              );
              return cands[0] ?? null;
            }, { q, vw: vp.vw, vh: vp.vh });

          for (const label of vp.clicks) {
            // 1. Verify against Chrome HTML reference (scrolling into view when offscreen).
            const htmlRes = await pH.evaluate((q) => {
              const ql = q.toLowerCase();
              const esc = ql.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
              const re = new RegExp(`(?:^|\\W)${esc}(?:$|\\W)`, "i");
              const sel = "label, button, a, summary, input, select, [role=button], [role=tab], [role=checkbox], [role=radio]";
              const cands: Array<{ el: HTMLElement; exact: boolean; area: number }> = [];
              for (const el of document.querySelectorAll<HTMLElement>(sel)) {
                const text = (el.textContent || el.getAttribute("aria-label") || "").replace(/\s+/g, " ").trim();
                if (!text || text.length > 120) continue;
                const r = el.getBoundingClientRect();
                if (r.width <= 2 || r.height <= 2) continue;
                if (text.toLowerCase().includes(ql) && re.test(text)) {
                  cands.push({ el, exact: text.toLowerCase() === ql, area: r.width * r.height });
                }
              }
              cands.sort((a, b) => (a.exact !== b.exact ? (a.exact ? -1 : 1) : a.area - b.area));
              const chosen = cands[0]?.el;
              if (!chosen) return null;
              chosen.scrollIntoView({ block: "center", behavior: "instant" });
              const r = chosen.getBoundingClientRect();
              return { x: Math.round(r.x + r.width / 2), y: Math.round(r.y + r.height / 2) };
            }, label);
            let htmlChanged = false;
            if (htmlRes) {
              const hb1 = await pH.screenshot();
              await pH.mouse.click(htmlRes.x, htmlRes.y);
              await pH.waitForTimeout(200);
              const hb2 = await pH.screenshot();
              htmlChanged = !hb1.equals(hb2);
            }

            // 2. Find target in Flutter semantics, scrolling down if below the fold.
            let target = await findFlutterTarget(label);
            let scrolledSteps = 0;
            if (!target) {
              await pF.mouse.move(Math.round(vp.vw * 0.65), Math.round(vp.vh * 0.5));
              for (let s = 0; s < 5 && !target; s++) {
                await pF.mouse.wheel(0, 360);
                await pF.waitForTimeout(200);
                scrolledSteps++;
                target = await findFlutterTarget(label);
              }
            }
            if (!target) {
              clicksOut.push({ label, found: false, changed: false, htmlFound: !!htmlRes, htmlChanged });
            } else {
              const b1 = await pF.screenshot();
              await pF.mouse.click(target.x, target.y);
              await pF.waitForTimeout(450);
              const b2 = await pF.screenshot();
              clicksOut.push({ label, found: true, changed: !b1.equals(b2), htmlFound: !!htmlRes, htmlChanged });
            }
            if (scrolledSteps > 0) {
              for (let s = 0; s < scrolledSteps + 1; s++) {
                await pF.mouse.wheel(0, -400);
                await pF.waitForTimeout(60);
              }
              await pF.waitForTimeout(200);
            }
          }
        }

        // Live resize verification (1280 -> 768 -> 390 -> 1280) on primary desktop pass.
        if (vp.tag === "1280_light") {
          const errsBefore = row.errors.length;
          for (const rw of [768, 390, 1280]) {
            await pF.setViewportSize({ width: rw, height: vp.vh });
            await pF.waitForTimeout(250);
          }
          liveResizeOk = row.errors.length === errsBefore;
        }

        await ctxH.close();

        if (mae > 10) {
          fs.writeFileSync(path.join(shotsDir, `${it.key}_${vp.tag}_html.png`), htmlPng);
          fs.writeFileSync(path.join(shotsDir, `${it.key}_${vp.tag}_flutter.png`), fltPng);
        }

        await ctxF.close();
        row.viewports[vp.tag] = { htmlOverflow: ov, mae, diffPct, cyDiff, scrollMoved, stickyTopOk, stickyLeftOk, fixedBottomOk, liveResizeOk, clicks: clicksOut };
      }

      reportRows.push(row);
      const v1280L = row.viewports["1280_light"];
      const v1280D = row.viewports["1280_dark"];
      const v390L = row.viewports["390_light"];
      const cOk = (v1280L?.clicks || []).filter((c: any) => c.changed).length;
      const cTot = (v1280L?.clicks || []).length;
      console.log(
        `  [audit] ${it.key.padEnd(32)} lines=${String(m.screenLines).padStart(5)}  MAE(1280L=${v1280L?.mae}, 1280D=${v1280D?.mae ?? "-"}, 390L=${v390L?.mae})  clicks=${cOk}/${cTot}  errs=${row.errors.length}`,
      );
    }
  } finally {
    await browser.close();
    server.stop(true);
  }

  const summary = {
    engine,
    totalResolveMs: items.reduce((a, b) => a + b.resolveMs, 0),
    totalEmitMs,
    grandTotalLines,
    physicalLibDartLines,
    physicalLibDartTokens,
    libLinesByRole,
    analyzeOk,
    rows: reportRows,
  };
  fs.writeFileSync(path.join(outDir, "report.json"), JSON.stringify(summary, null, 2));
  printTable(summary);
}

function printTable(summary: any) {
  console.log(`\n=== SUMMARY (${summary.engine}) | resolve=${summary.totalResolveMs}ms | emit=${summary.totalEmitMs}ms | screenLines=${summary.grandTotalLines} | physicalLib=${summary.physicalLibDartLines}L (${summary.physicalLibDartTokens} tok) | analyze=${summary.analyzeOk ? "OK" : "FAIL"} ===`);
  for (const r of summary.rows) {
    const vL = r.viewports?.["1280_light"];
    const vD = r.viewports?.["1280_dark"];
    const vM = r.viewports?.["390_light"];
    const maeStr = vL ? `MAE(${vL.mae}/${vD?.mae ?? "-"}/${vM?.mae})` : "(web skipped)";
    console.log(
      `  ${r.key.padEnd(32)} ${String(r.resolveMs).padStart(5)}ms  ${String(r.screenLines).padStart(5)}L  kf=${r.unloweredKeyframes}  ${maeStr.padEnd(24)}  top=[${r.topClasses}]`,
    );
  }
}

await main();
