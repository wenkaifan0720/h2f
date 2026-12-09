import { execFileSync } from "node:child_process";
import { mkdirSync, rmdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const pause = () => Bun.sleep(15000);

export async function waitForCapacity() {
  for (;;) {
    const kb = Number(execFileSync("df", ["-k", "/"], { encoding: "utf8" }).trim().split("\n")[1]!.split(/\s+/)[3]);
    const mem = Number(/free percentage:\s*(\d+)%/.exec(execFileSync("memory_pressure", { encoding: "utf8" }))?.[1]);
    if (kb >= 5242880 && mem >= 25) {
      console.log(`${execFileSync("df", ["-h", "/"], { encoding: "utf8" }).trim()}\nmemory free ${mem}%`);
      return;
    }
    await pause();
  }
}

export async function takeLock(path: string, owner: string) {
  for (;;) {
    try { mkdirSync(path); break; }
    catch (e) { if ((e as NodeJS.ErrnoException).code !== "EEXIST") throw e; }
    await Bun.sleep(1000);
  }
  try {
    writeFileSync(join(path, "owner.txt"), `${owner}\npid=${process.pid}\ncommand=${JSON.stringify(process.argv)}\nstarted=${new Date().toISOString()}\n`, { flag: "wx" });
  } catch (e) { rmdirSync(path); throw e; }
}
