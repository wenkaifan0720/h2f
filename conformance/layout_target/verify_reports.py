"""Recheck the development pages whose only JS prints a result, with script execution disabled."""

import csv
import os
import shutil
import subprocess
import tarfile
from io import BytesIO

from baseline import H2F, LANE_DIR, OUT, RUN, Path, load, save

ROOT = Path(__file__).resolve().parents[3]
LOCAL = OUT / "report-only-validation"
CODE = LOCAL / "code"
SDK = Path(os.environ.get("H2F_FLUTTER_BIN", ""))
LANE = ROOT.parent / "h2f-i/h2f"


def run(argv, cwd=None):
    subprocess.run([str(arg) for arg in argv], cwd=cwd, check=True)


def main(rows=None, private=False):
    manifest = load(LANE_DIR / "corpora/wpt.json")
    if rows is None:
        selection = {
            p["path"]
            for p in csv.DictReader((OUT / "scope-dev.csv").open())
            if p["reason"] == "only writes a result about the existing layout"
        }
        assert selection
        rows = [p for p in manifest["tests"] if p["path"] in selection]
        assert all(p["split"] == "dev" for p in rows) and len(rows) == len(selection)
    elif not private or not all(p["split"] == "heldout" for p in rows):
        raise ValueError("Unexpected reference selection")
    tmp = LOCAL / "tmp"
    tmp.mkdir(parents=True, exist_ok=True)
    os.environ["TMPDIR"] = str(tmp)
    CODE.mkdir(exist_ok=True)
    archive = subprocess.check_output(["git", "-C", str(ROOT), "archive", "d8971664", "h2f"])
    with tarfile.open(fileobj=BytesIO(archive), mode="r:") as tar:
        tar.extractall(CODE, filter="data")
    h2f = CODE / "h2f"
    for sub in ["resolver", "guard"]:
        link = h2f / sub / "node_modules"
        if not link.exists():
            link.symlink_to(LANE / sub / "node_modules", target_is_directory=True)
    print("script-off HTML resolves", len(rows), flush=True)
    save(LOCAL / "selection.json", dict(checkout=manifest["checkout"], rows=rows))
    driver = CODE / "check.ts"
    driver.write_text("""
import {chromium} from './h2f/resolver/node_modules/playwright-core/index.mjs';
import {resolvePage} from './h2f/resolver/src/resolve.ts';
import {CHROME} from './h2f/resolver/src/paths.ts';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
const dir=process.argv[2];
const {checkout,rows}=JSON.parse(readFileSync(join(dir,'selection.json'),'utf8'));
const browser=await chromium.launch({executablePath:CHROME, headless:true});
// Keep the resolver's CDP inspection and animation-frame waits working. Author
// scripts are blocked by response policy before the browser parses the document.
const disabled={newContext:async opts=>{
 const ctx=await browser.newContext(opts);
 const register=ctx.route.bind(ctx);
 ctx.route=(pattern,handler)=>register(pattern,async route=>{
  if(route.request().isNavigationRequest()){
   const fulfill=route.fulfill.bind(route);
   route.fulfill=options=>fulfill({...options,headers:{...options.headers,
    'Content-Security-Policy':"script-src 'none'"}});
  }
  return handler(route);
 });
 return ctx;
}};
try {
 for(const p of rows) {
  await resolvePage(disabled as any, {html:join(checkout,p.path),siteRoot:checkout,
   out:join(dir,'off',p.id),widths:[800],viewport:{width:800,height:600},pageId:p.id,
   timeoutS:40,fontsDir:join(dir,'fonts'),picsDir:join(dir,'pics'),ranges:true,
   rangeText:true,check:false,states:false});
 }
}finally{await browser.close();}
""")
    run(["bun", driver, LOCAL])
    for p in [] if private else rows:
        archive = H2F / "fixtures/v2/wpt" / p["module"] / p["id"]
        dest = LOCAL / "control" / p["id"]
        dest.mkdir(parents=True, exist_ok=True)
        for name in ["page.json", "boxes.chrome.800.json", "shot.chrome.800.png"]:
            shutil.copy(archive / name, dest / name)
    harness = h2f / "emitter/harness"
    shutil.copy(LANE_DIR / "harness/test/guard_test.dart", harness / "test/guard_test.dart")
    run([SDK / "dart", "pub", "get", "--offline"], h2f / "conformance")
    run([SDK / "flutter", "pub", "get", "--offline"], harness)
    for kind in ["off"] if private else ["control", "off"]:
        dirs = LOCAL / (kind + "-dirs.txt")
        dirs.write_text("".join(str(LOCAL / kind / p["id"]) + "\n" for p in rows))
        run(
            [
                SDK / "dart",
                "run",
                "bin/flutter_side.dart",
                "--dirs",
                dirs,
                "--harness",
                harness,
                "--pictures",
                LOCAL / "pics",
                "--log",
                LOCAL / (kind + "-log"),
                "--emit-only",
                "--force",
            ],
            h2f / "conformance",
        )
        run([SDK / "flutter", "test", "test/guard_test.dart", "--no-pub", "-r", "expanded"], harness)
        run(
            [
                "bun",
                h2f / "guard/score.ts",
                LOCAL / kind,
                "--widths",
                "800",
                "--sheet-widths",
                "1",
                "--out",
                LOCAL / (kind + "-score"),
            ]
        )
    if private:
        return {p["id"]: p for p in load(LOCAL / "off-score/report.json")["pages"]}
    old = {
        p["path"]: p for p in load(RUN / "report.json")["pages"] if p["split"] == "dev" and p["corpus"] == "wpt"
    }
    output = []
    for p in rows:
        res = {
            kind: next(
                x for x in load(LOCAL / (kind + "-score") / "report.json")["pages"] if x["id"] == p["id"]
            )
            for kind in ["off", "control"]
        }
        keys = ["pass", "pass_boxes", "mae", "pixels_ok"]
        output.append(
            dict(
                path=p["path"],
                **{k: {s: v[s] for s in keys} for k, v in res.items()},
                archived={k: old[p["path"]][k] for k in keys},
            )
        )
    save(OUT / "report-only-dev.json", output)
    print(
        "controls matching all four archived scores",
        sum(x["control"] == x["archived"] for x in output),
        "/",
        len(rows),
    )
    if tmp.exists():
        shutil.rmtree(tmp)


if __name__ == "__main__":
    main()
