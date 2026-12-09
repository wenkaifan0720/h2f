// list-style-type counter styles: Blink's predefined styles (ua-counter-styles.css) and its algorithms (counters.ts), and
// the list item's ordinal. Expectations probed in Chrome 156 through the resolver (the ::marker text of page.json).
import { test, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { markerText } from "../src/counters.ts";
import { readPage } from "../src/build.ts";

// each type at the values -1, 0, 1, 12, 27, 4000 (an ol with that start)
const CHROME: Record<string, string> = {"decimal":"-1.  | 0.  | 1.  | 12.  | 27.  | 4000. ","decimal-leading-zero":"-1.  | 00.  | 01.  | 12.  | 27.  | 4000. ","lower-roman":"-1.  | 0.  | i.  | xii.  | xxvii.  | 4000. ","upper-roman":"-1.  | 0.  | I.  | XII.  | XXVII.  | 4000. ","lower-alpha":"-1.  | 0.  | a.  | l.  | aa.  | ewv. ","upper-latin":"-1.  | 0.  | A.  | L.  | AA.  | EWV. ","lower-greek":"-1.  | 0.  | α.  | μ.  | αγ.  | ζχπ. ","arabic-indic":"-١.  | ٠.  | ١.  | ١٢.  | ٢٧.  | ٤٠٠٠. ","persian":"-۱.  | ۰.  | ۱.  | ۱۲.  | ۲۷.  | ۴۰۰۰. ","bengali":"-১.  | ০.  | ১.  | ১২.  | ২৭.  | ৪০০০. ","khmer":"-១.  | ០.  | ១.  | ១២.  | ២៧.  | ៤០០០. ","cambodian":"-១.  | ០.  | ១.  | ១២.  | ២៧.  | ៤០០០. ","cjk-decimal":"-1、 | 〇、 | 一、 | 一二、 | 二七、 | 四〇〇〇、","devanagari":"-१.  | ०.  | १.  | १२.  | २७.  | ४०००. ","gujarati":"-૧.  | ૦.  | ૧.  | ૧૨.  | ૨૭.  | ૪૦૦૦. ","gurmukhi":"-੧.  | ੦.  | ੧.  | ੧੨.  | ੨੭.  | ੪੦੦੦. ","kannada":"-೧.  | ೦.  | ೧.  | ೧೨.  | ೨೭.  | ೪೦೦೦. ","lao":"-໑.  | ໐.  | ໑.  | ໑໒.  | ໒໗.  | ໔໐໐໐. ","malayalam":"-൧.  | ൦.  | ൧.  | ൧൨.  | ൨൭.  | ൪൦൦൦. ","mongolian":"-᠑.  | ᠐.  | ᠑.  | ᠑᠒.  | ᠒᠗.  | ᠔᠐᠐᠐. ","myanmar":"-၁.  | ၀.  | ၁.  | ၁၂.  | ၂၇.  | ၄၀၀၀. ","oriya":"-୧.  | ୦.  | ୧.  | ୧୨.  | ୨୭.  | ୪୦୦୦. ","tamil":"-௧.  | ௦.  | ௧.  | ௧௨.  | ௨௭.  | ௪௦௦௦. ","telugu":"-౧.  | ౦.  | ౧.  | ౧౨.  | ౨౭.  | ౪౦౦౦. ","thai":"-๑.  | ๐.  | ๑.  | ๑๒.  | ๒๗.  | ๔๐๐๐. ","tibetan":"-༡.  | ༠.  | ༡.  | ༡༢.  | ༢༧.  | ༤༠༠༠. ","hiragana":"-1、 | 0、 | あ、 | し、 | ひ、 | あもた、","katakana":"-1、 | 0、 | ア、 | シ、 | ヒ、 | アモタ、","hiragana-iroha":"-1、 | 0、 | い、 | を、 | お、 | いきほ、","katakana-iroha":"-1、 | 0、 | イ、 | ヲ、 | オ、 | イキホ、","cjk-earthly-branch":"-1、 | 〇、 | 子、 | 亥、 | 二七、 | 四〇〇〇、","cjk-heavenly-stem":"-1、 | 〇、 | 甲、 | 一二、 | 二七、 | 四〇〇〇、","hebrew":"-1.  | אפס.  | א.  | יב.  | כז.  | ד׳. ","armenian":"-1.  | 0.  | Ա.  | ԺԲ.  | ԻԷ.  | Տ. ","georgian":"-1.  | 0.  | ა.  | იბ.  | კზ.  | წ. ","lower-armenian":"-1.  | 0.  | ա.  | ժբ.  | իէ.  | տ. ","upper-armenian":"-1.  | 0.  | Ա.  | ԺԲ.  | ԻԷ.  | Տ. ","ethiopic-numeric":"-1/  | 0/  | ፩/  | ፲፪/  | ፳፯/  | ፵፻/ ","japanese-informal":"マイナス一、 | 〇、 | 一、 | 十二、 | 二十七、 | 四千、","korean-hangul-formal":"마이너스 일,  | 영,  | 일,  | 일십이,  | 이십칠,  | 사천, ","simp-chinese-informal":"负一、 | 零、 | 一、 | 十二、 | 二十七、 | 四千、"};
const VALUES = [-1, 0, 1, 12, 27, 4000];

test("every predefined counter style as Chrome writes it, in and out of its range", () => {
  for (const [type, row] of Object.entries(CHROME)) {
    const want = row.split(" | ");
    VALUES.forEach((v, i) => expect(type + " " + v + " " + markerText(type, v)).toBe(type + " " + v + " " + want[i]));
  }
  expect(markerText("no-such-style", 3)).toBe(null);
});

const markers = (body: string): string[] => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-cn-"));
  try {
    writeFileSync(join(dir, "page.html"), "<!doctype html><html><head><meta charset=utf-8></head><body>" + body + "</body></html>");
    const r: any = readPage(join(dir, "page.html"), { viewport: { width: 390, height: 844 }, states: false, ranges: false });
    const out: string[] = [];
    const walk = (n: any) => { if (!n || typeof n !== "object") return; if (n.tag === "::marker") out.push(n.children?.[0]?.text ?? n.symbol); for (const v of Object.values(n)) if (v && typeof v === "object") (Array.isArray(v) ? v.forEach(walk) : walk(v)); };
    walk(r.page.root);
    return out;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

test("the list item's ordinal: reversed, start, value, counter-increment; an author counter-reset does not move it", () => {
  expect(markers("<ol reversed><li>a</li><li>b</li><li>c</li></ol>")).toEqual(["3. ", "2. ", "1. "]);
  expect(markers('<ol reversed start="10"><li>a</li><li>b</li></ol>')).toEqual(["10. ", "9. "]);
  expect(markers('<ol style="counter-reset: list-item 5"><li>a</li><li>b</li></ol>')).toEqual(["1. ", "2. "]);
  expect(markers('<ol><li>a</li><li value="7">b</li><li>c</li></ol>')).toEqual(["1. ", "7. ", "8. "]);
  expect(markers('<ol><li style="counter-increment: list-item 3">a</li><li>b</li></ol>')).toEqual(["3. ", "4. "]);
  expect(markers('<ol start="-1" style="list-style-type: lower-roman"><li>a</li></ol>')).toEqual(["-1. "]);
});

test("generated counters update in tree order and nested resets leave the outer value intact", () => {
  const dir = mkdtempSync(join(tmpdir(), "h2f-generated-counter-"));
  try {
    const file = join(dir, "index.html");
    writeFileSync(file, `<!doctype html><style>
      body { counter-reset: Chapter 2 }
      p { counter-increment: Chapter }
      p::before { content: counters(Chapter, ".", decimal) }
      section { counter-reset: Chapter 10 }
      p::after { counter-increment: note; content: counter(note, lower-roman) }
      </style><p></p><section><p></p><p hidden></p><p></p></section><p></p>`);
    const page = readPage(file, { viewport: { width: 800, height: 600 }, states: false }).page;
    const texts: string[] = [];
    const walk = (n: any) => {
      if (n.pseudo?.before?.children.length) {
        expect(n.pseudo.before.style.content).toBe('counters(Chapter, ".")');
        texts.push(n.pseudo.before.children[0].text);
      }
      for (const child of n.children ?? []) if (child.tag) walk(child);
    };
    walk(page.root);
    expect(texts).toEqual(["3", "3.11", "3.12", "3.13"]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
