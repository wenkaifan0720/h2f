import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { harness } from "../src/harness";

test.skipIf(process.platform !== "darwin")(
  "isolated Bun command sees the HTML, CSS imports and assets; an absolute answer path is unreadable",
  () => {
    const dir = mkdtempSync(join(tmpdir(), "reader-compare-test-"));
    try {
      for (const d of [
        "site",
        "site/styles",
        "site/fonts",
        "answers/card/store",
        "code/node_modules/card-logic",
        "temp",
      ])
        mkdirSync(join(dir, d), { recursive: true });
      const alias = join(dir, "linked-temp");
      symlinkSync(dir, alias, "dir");
      const html = join(dir, "site/card.html"),
        answer = join(dir, "answers/card/page.json");
      writeFileSync(
        html,
        '<link rel="stylesheet" href="styles/a.css"><style>@font-face{font-family:Ahem;src:url(fonts/Ahem.ttf)}.card { background: url(mark.svg) }</style><main>Hello</main>',
      );
      writeFileSync(join(dir, "site/styles/a.css"), '@import "b.css";');
      writeFileSync(join(dir, "site/styles/b.css"), "main { width: 123px }");
      writeFileSync(join(dir, "site/fonts/Ahem.ttf"), "font bytes");
      writeFileSync(join(dir, "answers/card/store/copy-Ahem.ttf"), "font bytes");
      writeFileSync(join(dir, "site/mark.svg"), "<svg/>");
      writeFileSync(join(dir, "site/other.html"), "UNRELATED");
      writeFileSync(
        join(dir, "code/package.json"),
        JSON.stringify({ name: "reader", type: "module", dependencies: { "card-logic": "1.0.0" } }),
      );
      writeFileSync(
        join(dir, "code/node_modules/card-logic/package.json"),
        JSON.stringify({ name: "card-logic", version: "1.0.0", type: "module", exports: "./index.js" }),
      );
      writeFileSync(join(dir, "code/node_modules/card-logic/index.js"), 'export const tag = "main";');
      writeFileSync(join(dir, "code/logic.ts"), 'export { tag } from "card-logic";');
      writeFileSync(join(dir, "sources.txt"), "site/card.html\n");
      const page = {
        format: "h2f.page/2",
        source: join(alias, "site/card.html"),
        viewport: { width: 390, height: 800 },
        frame: "e0",
        fonts: [{ family: "Ahem", file: "store/copy-Ahem.ttf", weight: "400", style: "normal" }],
        tokens: {},
        root: {
          id: "e0",
          tag: "main",
          attrs: {},
          name: null,
          style: { display: "block", width: "123px" },
          ranges: [],
          states: {},
          children: [],
        },
        stateIndex: {},
        keyframes: {},
      };
      writeFileSync(answer, JSON.stringify(page));
      writeFileSync(
        join(dir, "code/run.ts"),
        [
          'import { tag } from "./logic";',
          'import { mkdirSync, readFileSync, writeFileSync, readdirSync } from "node:fs";',
          "const [source, out, forbidden] = Bun.argv.slice(2);",
          'try { readFileSync(forbidden); throw Error("reader could see the answer") }',
          'catch (e) { if (!["EPERM","EACCES"].includes(e.code)) throw e; }',
          'if (readdirSync(".").sort().join(",") !== "card.html,fonts,mark.svg,styles") throw Error("wrong staged input");',
          'if (!readFileSync(source,"utf8").includes("Hello")) throw Error("wrong source");',
          'const width = readFileSync("styles/b.css","utf8").match(/[0-9]+px/)[0];',
          'mkdirSync(out+"/card");writeFileSync(out+"/card/page.json",JSON.stringify({format:"h2f.page/2",source,viewport:{width:390,height:800},frame:"e0",fonts:[{family:"Ahem",file:"../../input/fonts/Ahem.ttf",weight:"400",style:"normal"}],tokens:{},',
          'root:{id:"e0",tag,attrs:{},name:null,style:{display:"block",width},ranges:[],states:{},children:[]},stateIndex:{},keyframes:{}}));',
        ].join("\n"),
      );
      const out = join(dir, "reports");
      const result = harness([
        "--sources",
        join(dir, "sources.txt"),
        "--answers",
        join(dir, "answers"),
        "--out",
        out,
        "--runtime",
        join(dir, "code"),
        "--temp",
        join(alias, "temp"),
        "--",
        process.execPath,
        join(dir, "code/run.ts"),
        "{input}",
        "{out}",
        answer,
      ]);
      const summary = JSON.parse(readFileSync(join(out, "summary.json"), "utf8"));
      expect(summary.pages[0].error).toBeUndefined();
      expect(result).toBe(0);
      expect(summary.features.family.sizing).toEqual({ eligible: 1, matched: 1 });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  },
);
