// Stage 1-2 CLI: bun h2f/reader/src/stage2/cli.ts <page.html> -o <dir> [--site-root <dir>] [--v25]
// Emits styled-source.json (h2f.styled-source/0.2), defaults.json, and messages.json.

import { mkdirSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { readStyledSource } from "./build.ts";
import { projectV25 } from "./eval.ts";

const args = process.argv.slice(2);
let htmlPath = "";
let outDir = "";
let siteRoot: string | undefined;
let emitV25 = false;

for (let i = 0; i < args.length; i++) {
  const a = args[i]!;
  if (a === "-o" || a === "--out") outDir = args[++i]!;
  else if (a === "--site-root") siteRoot = resolve(args[++i]!);
  else if (a === "--v25") emitV25 = true;
  else if (!htmlPath) htmlPath = resolve(a);
}

if (!htmlPath || !outDir) {
  console.error("usage: bun stage2/cli.ts <page.html> -o <dir> [--site-root <dir>] [--v25]");
  process.exit(2);
}

const { styledSource, defaults, messages } = readStyledSource(htmlPath, { siteRoot });
mkdirSync(outDir, { recursive: true });
writeFileSync(join(outDir, "styled-source.json"), JSON.stringify(styledSource, null, 2) + "\n");
writeFileSync(join(outDir, "defaults.json"), JSON.stringify(defaults, null, 2) + "\n");
writeFileSync(join(outDir, "messages.json"), JSON.stringify(messages.list, null, 2) + "\n");

if (emitV25) {
  const v25 = projectV25(htmlPath, { viewport: { width: 390, height: 844 }, siteRoot });
  writeFileSync(join(outDir, "page.json"), JSON.stringify(v25.page, null, 1) + "\n");
}
