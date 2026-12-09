#!/usr/bin/env bun
import {
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
} from "node:fs";
import { basename, dirname, extname, join, relative, resolve } from "node:path";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import { parseArgs } from "node:util";
import { batch, compareFiles, pageId } from "./io";
import { inside, stageSource, type Source } from "./stage";

const profile = [
  "(version 1)",
  "(deny default)",
  '(import "dyld-support.sb")',
  '(allow process-exec (literal (param "PROGRAM")))',
  "(allow sysctl-read dynamic-code-generation)",
  '(allow file-read-metadata (path-ancestors (param "PROGRAM")) (path-ancestors (param "JOB")) (path-ancestors (param "TOOL")))',
  '(allow file-read* file-map-executable (literal (param "PROGRAM")) (subpath (param "JOB")) (subpath (param "TOOL"))',
  '  (subpath "/System/Library") (subpath "/usr/lib") (subpath "/Library/Apple/usr/lib"))',
  '(allow file-read* (literal "/dev/null") (literal "/dev/random") (literal "/dev/urandom") (literal "/dev/zero"))',
  '(allow file-read* (subpath "/usr/share/icu") (subpath "/usr/share/zoneinfo") (subpath "/private/var/db/timezone"))',
  '(allow file-write* (subpath (param "OUTPUT")) (subpath (param "TEMP")) (literal "/dev/null"))',
].join("\n");

const code =
  /\.[cm]?[jt]sx?$|\.node$|\.wasm$|(?:^|\/)ua(?:-[a-z]+)?\.css$|(?:^|\/)(?:package|fonts|fontmap|sysfonts|initial|keywords|aliases|tsconfig)\.json$/i;
function stageRuntime(root: string, dest: string) {
  function walk(relativePath: string) {
    for (const ent of readdirSync(join(root, relativePath), { withFileTypes: true })) {
      if (ent.name.startsWith(".")) continue;
      const name = join(relativePath, ent.name);
      if (ent.isDirectory()) {
        walk(name);
        continue;
      }
      if (!code.test(name)) continue;
      if (ent.isSymbolicLink()) throw Error("bundle linked runtime code before staging: " + name);
      if (!ent.isFile()) continue;
      const target = join(dest, name);
      mkdirSync(dirname(target), { recursive: true });
      copyFileSync(join(root, name), target);
    }
  }
  walk("");
}

function sources(path: string): Source[] {
  const raw = readFileSync(path, "utf8").trim();
  const rows = raw.startsWith("[") ? JSON.parse(raw) : raw.split(/\r?\n/).filter(Boolean);
  if (!Array.isArray(rows) || !rows.length) throw Error("empty source list");
  const ids = new Set<string>();
  return rows.map((item) => {
    const s: Source = typeof item === "string" ? { html: item, id: basename(item, extname(item)) } : item;
    if (!s?.html || !pageId(s.id) || ids.has(s.id)) throw Error("invalid or duplicate source: " + JSON.stringify(item));
    ids.add(s.id);
    const abs = (p: string) => resolve(dirname(path), p);
    return { ...s, html: abs(s.html), root: s.root && abs(s.root), pictures: s.pictures && abs(s.pictures) };
  });
}

export function harness(argv: string[]) {
  const sep = argv.indexOf("--");
  if (sep < 0 || argv.length < sep + 2) throw Error("expected -- <reader command and args with {input} and {out}>");
  const { values: v } = parseArgs({
    args: argv.slice(0, sep),
    options: {
      sources: { type: "string" },
      answers: { type: "string" },
      out: { type: "string" },
      runtime: { type: "string" },
      temp: { type: "string" },
      timeout: { type: "string" },
    },
  });
  const [exe, ...args] = argv.slice(sep + 1);
  if (!(
    v.sources &&
    v.answers &&
    v.out &&
    args.some((s) => s.includes("{input}")) &&
    args.some((s) => s.includes("{out}"))
  ))
    throw Error(
      "harness.ts --sources <list> --answers <dir> --out <reports> [--runtime <code dir>] -- <program> ... {input} ... {out}",
    );
  if (process.platform !== "darwin") throw Error("reader isolation requires macOS sandbox-exec");
  const timeout = Number(v.timeout ?? 60000);
  if (!Number.isSafeInteger(timeout) || timeout <= 0) throw Error("timeout must be a positive number of milliseconds");
  const program = realpathSync(Bun.which(exe) ?? exe);
  // Bun otherwise initializes auto-install from the staged input cwd even though
  // the reader's packages are already installed in the read-only runtime directory.
  const bunFlags = program === realpathSync(process.execPath) && !args.includes("--no-install") ? ["--no-install"] : [];
  const runtime = v.runtime && realpathSync(v.runtime);
  const pages = sources(v.sources);
  const byId = new Map(pages.map((s) => [s.id, s]));
  const scratch = realpathSync(v.temp ?? tmpdir());
  const tool = mkdtempSync(join(scratch, "reader-compare-runtime-"));
  try {
    if (runtime) stageRuntime(runtime, tool);
    const template = args.map((arg) => {
      if (arg.includes("{runtime}")) return arg.replaceAll("{runtime}", tool);
      if (!/\.[cm]?[jt]sx?$/.test(arg) || !existsSync(arg)) return arg;
      const real = realpathSync(arg);
      if (!code.test(real)) throw Error("reader script must resolve to code: " + arg);
      if (runtime && inside(runtime, real)) return join(tool, relative(runtime, real));
      const dest = join(tool, basename(real));
      copyFileSync(real, dest);
      return dest;
    });
    return batch([...byId.keys()], v.out, (id) => {
      const job = mkdtempSync(join(scratch, "reader-compare-"));
      try {
        const input = join(job, "input"),
          output = join(job, "out"),
          temp = join(job, "tmp");
        for (const d of [input, output, temp]) mkdirSync(d);
        const staged = stageSource(byId.get(id)!, input);
        const cmdArgs = template.map((s) => s.replaceAll("{input}", staged.html).replaceAll("{out}", output));
        const invocation = spawnSync(
          "/usr/bin/sandbox-exec",
          [
            "-D",
            "PROGRAM=" + program,
            "-D",
            "JOB=" + job,
            "-D",
            "TOOL=" + tool,
            "-D",
            "OUTPUT=" + output,
            "-D",
            "TEMP=" + temp,
            "-p",
            profile,
            program,
            ...bunFlags,
            ...cmdArgs,
          ],
          {
            cwd: input,
            env: { PATH: dirname(program), NODE_PATH: join(tool, "node_modules"), TMPDIR: temp, LANG: "en_US.UTF-8" },
            encoding: "utf8",
            timeout,
            killSignal: "SIGKILL",
            maxBuffer: 8 * 1024 * 1024,
          },
        );
        if (invocation.error || invocation.status !== 0)
          throw Error(
            "reader failed (" +
              (invocation.error ?? invocation.signal ?? invocation.status) +
              ")\n" +
              invocation.stderr +
              "\n" +
              invocation.stdout,
          );
        // the reader writes <out>/<id>/page.json, id the staged HTML's basename without its extension
        const candidate = join(output, basename(staged.html).replace(/\.[^.]+$/, ""), "page.json");
        if (!existsSync(candidate) || !lstatSync(candidate).isFile() || !inside(output, realpathSync(candidate)))
          throw Error("reader must write a regular out/<id>/page.json");
        // Only the parent loads saved answers, after the reader has exited.
        const answerPage = join(v.answers!, id, "page.json");
        return compareFiles(candidate, answerPage, {
          candidate: [realpathSync.native(input)],
          answer: [realpathSync.native(staged.root)],
        });
      } finally {
        rmSync(job, { recursive: true, force: true });
      }
    });
  } finally {
    rmSync(tool, { recursive: true, force: true });
  }
}
if (import.meta.main)
  try {
    process.exitCode = harness(Bun.argv.slice(2));
  } catch (err) {
    console.error(String(err));
    process.exitCode = 2;
  }
