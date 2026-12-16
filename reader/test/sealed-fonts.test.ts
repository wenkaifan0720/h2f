// The reader is sealed: under a macOS sandbox that kills the process on any read of a file's contents outside the
// page's folder, the output folder, the reader's own code and tables, and the runtime's own files, it reads the page
// and gives the same page.json as outside the sandbox. The machine's font folders are outside: system faces come from
// src/sysfonts.json, their ch/ex metrics too.
import { test, expect } from "bun:test";
import { cpSync, existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const READER = realpathSync(fileURLToPath(new URL("..", import.meta.url)));
const BUN = realpathSync(process.execPath);
const can = process.platform === "darwin" && existsSync("/usr/bin/sandbox-exec");

function profile(reader: string, page: string, out: string): string {
  const q = (s: string) => JSON.stringify(s);
  const ancestors: string[] = [];
  for (let d = dirname(reader); d !== "/"; d = dirname(d)) ancestors.push(d);
  const bunHome = BUN.replace(/\/bin\/bun$/, "");
  return `(version 1)
(allow default)
(deny file-read-data (with send-signal SIGKILL)
  (subpath "/System/Library/Fonts") (subpath "/Library/Fonts") (subpath "/System/Library/PrivateFrameworks/FontServices.framework")
  (subpath "/System/Library/AssetsV2") (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp") (subpath "/private/var/folders"))
(allow file-read-data
  (subpath ${q(reader)}) (subpath ${q(page)}) (subpath ${q(out)}) (subpath ${q(bunHome)})
  (subpath ${q(join(homedir(), "Library/Caches/bun"))})
  ${ancestors.map((a) => "(literal " + q(a) + ")").join(" ")})
`;
}

test.skipIf(!can)("the reader reads nothing outside its inputs and its own tables (sandboxed: same page.json)", () => {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "h2f-sealed-")));
  try {
    const page = join(root, "page"), out = join(root, "out"), free = join(root, "free"), sb = join(root, "sealed.sb");
    Bun.spawnSync(["mkdir", "-p", page, out, free]);
    writeFileSync(join(page, "page.html"), `<!doctype html><style>@font-face{font-family:Gone;src:url(gone.woff2)}
      .a{font-family:Gone,"Lucida Grande",sans-serif;width:10ch;padding:2ex}
      .b{font-family:Helvetica;margin-left:3ch}</style><div class=a>Hello</div><p class=b>Times</p><ul><li>one</li></ul>`);
    // Bun inspects ancestor package.json files before running the CLI. Stage
    // the reader alone so the repository manifest stays outside the sandbox.
    const reader = join(root, "reader");
    for (const path of ["src", "node_modules", "package.json"]) {
      cpSync(join(READER, path), join(reader, path), { recursive: true });
    }
    const sandboxed = (args: string[]) => Bun.spawnSync(["/usr/bin/sandbox-exec", "-f", sb, BUN, ...args],
      { cwd: reader, stdout: "pipe", stderr: "pipe" });
    writeFileSync(sb, profile(reader, page, out));
    // the sandbox works: a read of a system font file is killed
    writeFileSync(join(page, "probe.ts"), `import { readFileSync } from "node:fs"; readFileSync("/System/Library/Fonts/Helvetica.ttc");`);
    expect(sandboxed([join(page, "probe.ts")]).exitCode).not.toBe(0);
    const inside = sandboxed(["src/cli.ts", join(page, "page.html"), "-o", out, "--no-states"]);
    expect(inside.exitCode).toBe(0);
    const outside = Bun.spawnSync([BUN, "src/cli.ts", join(page, "page.html"), "-o", free, "--no-states"], { cwd: READER });
    expect(outside.exitCode).toBe(0);
    const a = JSON.parse(readFileSync(join(out, "page", "page.json"), "utf8")), b = JSON.parse(readFileSync(join(free, "page", "page.json"), "utf8"));
    expect(a.root).toEqual(b.root);
    expect(a.fonts).toEqual(b.fonts);
    expect(a.fonts.map((f: any) => f.family)).toContain("Lucida Grande");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
