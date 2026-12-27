import { expect, test } from "bun:test";
import { composeAt, layerKeys } from "./src/compose.ts";
import { composeAt as readerCompose } from "../reader/src/build.ts";

const dark = "scheme:dark", hover = "e2:hover", active = "e2:active", press = "e2:hover:active";
const key = `${dark} ${press}`, darkHover = `${dark} ${hover}`, darkActive = `${dark} ${active}`;
for (const [extra, expected] of [
  [[], [dark, press]],
  [[darkHover], [dark, darkHover, active]],
  [[darkActive], [dark, hover, darkActive]],
  [[darkHover, darkActive], [dark, darkHover, darkActive]],
  [[darkHover, darkActive, key], [key]],
] as const) {
  test(`reader and resolver agree on dark press with [${extra}]`, () => {
    const entry = (k: string) => ({ style: { color: k }, text: { [k]: "yes" } });
    const states = Object.fromEntries([dark, hover, active, press, ...extra].map((k) => [k, entry(k)]));
    const ranges = [{ min: 600, max: null, states: { [expected.at(-1)!]: entry("wide") } }];
    expect(layerKeys(states, key)).toEqual([...expected]);
    for (const width of [390, 800]) {
      const el = { states, ranges };
      const { style, text } = readerCompose(el, width, key);
      expect(composeAt(el, width, key)).toEqual({ style, text });
      expect(Object.keys(text!)).toEqual([...expected, ...(width === 800 ? ["wide"] : [])]);
      expect(style.color).toBe(width === 800 ? "wide" : expected.at(-1)!);
    }
  });
}
