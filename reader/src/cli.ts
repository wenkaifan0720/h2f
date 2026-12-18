// bun h2f/reader/src/cli.ts <page.html>... -o <dir> [--viewport WxH] [--board <id>] [--site-root <dir>] [--fonts-dir <dir>] [--pics <dir>] [--stand-ins <dir>]
//   [--widths 390,768,1440] [--no-ranges] [--no-scheme] [--no-states]
// bun h2f/reader/src/cli.ts --pages <list> -o <dir> [...]: each line "<id><TAB><page.html>[<TAB><site root>]", written to <dir>/<id>/.
// Each page: <dir>/<id>/page.json and <dir>/<id>/messages.json, id the HTML file's basename without its extension
// (or the id --pages gives). Exit 1 only when a page could not be read at all; what isn't supported is a message.
// The site root is where root-relative addresses resolve (default: the page's directory); --fonts-dir is the resolver's
// font store, read for its Google Fonts cache; --pics copies each picture file there. The page is read as it is (as
// bench-raw and catalog-raw were resolved); --stand-ins <dir> applies drip's stand-in rule as the resolver's plain pages
// have it (general, Taffy), native's stand-in faces read from <dir> (packages/native/assets/fonts). Nothing else is read
// outside the page's site and the folders given.
// (M2) Media ranges: the page is read again at a width inside each range its width queries make, the first of --widths
// inside it (default 390,768,1440, the responsive sets' oracle widths; bench and catalog were resolved with 375,390,430),
// else its lower bound; each element keeps what differs there (FORMAT ranges). --no-ranges reads the base width only.
// (step 3) The dark scheme: a page with an @media (prefers-color-scheme: dark) rule or a color-scheme listing dark is read
// again preferring dark; each element keeps what differs as its scheme:dark state. --no-scheme leaves it out.
// (step 4) The states (FORMAT v2, v2.5): each owner's pseudo-class states, read with the state forced; the pairs, the nested
// owners, each under the dark scheme and in each width range; openers and closers static HTML declares. --no-states
// leaves them out.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { readPage } from "./build.ts";
import { discoverJsxRoots, isJsxPath, prepareTailwind } from "./jsx/index.ts";

const args = process.argv.slice(2);
const jobs: { id: string | null; html: string; siteRoot?: string }[] = [];
const extraCss: string[] = [];
let widths: number[] | undefined, ranges = true;
let scheme: "light" | undefined;
let states = true;
let tailwind = true;
let jsxRoots = false;
let out = "", vw = 390, vh = 844, board: string | undefined, siteRoot: string | undefined, fontsDir: string | undefined, picsDir: string | undefined, standIns: string | undefined;

const USAGE = "usage: cli.ts <page.html|page.jsx|page.tsx>... | --pages <list> -o <dir> [--viewport WxH] [--board id] [--site-root dir] [--fonts-dir dir] [--pics dir] [--stand-ins dir] [--extra-css file.css] [--widths W,W,...] [--no-ranges] [--no-scheme] [--no-states] [--no-tailwind]";
function needVal(flag: string, i: number): string {
  if (i >= args.length) {
    console.error(`${flag}: missing value`);
    process.exit(2);
  }
  return args[i]!;
}
function validId(id: string): boolean {
  if (!id || id === "." || id === ".." || id.toLowerCase() === "pics") return false;
  if (/[/\\:\r\n\t\0]/.test(id) || id.includes("..")) return false;
  return true;
}

let endOpts = false;
for (let i = 0; i < args.length; i++) {
  const a = args[i]!;
  if (endOpts) { jobs.push({ id: null, html: resolve(a) }); continue; }
  if (a === "--") { endOpts = true; continue; }
  if (a === "-h" || a === "--help") { console.log(USAGE); process.exit(0); }
  else if (a === "-o" || a === "--out") out = needVal(a, ++i);
  else if (a === "--viewport") {
    const v = needVal(a, ++i);
    const m = /^(\d+)x(\d+)$/.exec(v);
    if (!m || +m[1]! <= 0 || +m[2]! <= 0) { console.error("--viewport expects WxH with positive integers"); process.exit(2); }
    vw = +m[1]!; vh = +m[2]!;
  }
  else if (a === "--board") board = needVal(a, ++i);
  else if (a === "--widths") {
    widths = needVal(a, ++i).split(",").map(Number);
    if (!widths.length || widths.some((w) => !Number.isFinite(w) || w <= 0)) { console.error("--widths expects positive comma-separated numbers"); process.exit(2); }
  }
  else if (a === "--no-ranges") ranges = false;
  else if (a === "--no-scheme") scheme = "light";
  else if (a === "--no-states") states = false;
  else if (a === "--no-tailwind") tailwind = false;
  else if (a === "--jsx-roots") jsxRoots = true;
  else if (a === "--site-root") siteRoot = resolve(needVal(a, ++i));
  else if (a === "--fonts-dir") fontsDir = resolve(needVal(a, ++i));
  else if (a === "--pics") picsDir = resolve(needVal(a, ++i));
  else if (a === "--stand-ins") standIns = resolve(needVal(a, ++i));
  else if (a === "--extra-css") extraCss.push(resolve(needVal(a, ++i)));
  else if (a === "--pages") {
    const listFile = needVal(a, ++i);
    for (const line of readFileSync(listFile, "utf8").split("\n")) {
      if (!line.trim()) continue;
      const parts = line.split("\t");
      const [id, html, root] = parts;
      if (!id || !html || !validId(id)) {
        console.error(`${listFile}: invalid --pages entry (unsafe or missing id/path): ${line}`);
        process.exit(2);
      }
      jobs.push({
        id,
        html: resolve(html),
        siteRoot: root ? resolve(root) : undefined,
      });
    }
  } else if (a.startsWith("-") && a !== "-") {
    console.error(`unknown option: ${a}\n${USAGE}`);
    process.exit(2);
  } else {
    jobs.push({ id: null, html: resolve(a) });
  }
}
if (jsxRoots) {
  if (!siteRoot || !jobs.length) {
    console.error("--jsx-roots requires --site-root <dir> and at least one .jsx/.tsx file");
    process.exit(2);
  }
  try {
    const res = discoverJsxRoots(jobs.map((j) => j.html), siteRoot);
    console.log(JSON.stringify(res));
    process.exit(0);
  } catch (e) {
    console.error((e as Error).message ?? String(e));
    process.exit(1);
  }
}
if (!jobs.length || !out) { console.error(USAGE); process.exit(2); }
if (tailwind && jobs.some((j) => isJsxPath(j.html))) {
  await prepareTailwind();
}
let failed = 0;
for (const j of jobs) {
  const id = j.id ?? basename(j.html).replace(/\.[^.]+$/, "");
  if (!validId(id)) {
    failed++;
    console.error(`${j.html}: unsafe page id "${id}"`);
    continue;
  }
  const dir = join(out, id);
  try {
    const { page, messages } = readPage(j.html, { viewport: { width: vw, height: vh }, boardId: board, siteRoot: j.siteRoot ?? siteRoot, fontsDir, picsDir, standIns, widths, ranges, scheme, states, tailwind, extraCss: extraCss.length ? extraCss : undefined });
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "page.json"), JSON.stringify(page, null, 1) + "\n");
    writeFileSync(join(dir, "messages.json"), JSON.stringify(messages.list, null, 1) + "\n");
  } catch (e) {
    failed++;
    console.error(j.html + ": " + ((e as Error).stack ?? e));
  }
}
process.exit(failed ? 1 : 0);
