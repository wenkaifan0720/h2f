// Phase 6C-P0 reader tests: selector escaping, CSS whitespace boundaries,
// analysePart cache immutability, and combinator scanning outside literals.
import { describe, expect, test } from "bun:test";
import { readHtml } from "../src/build.ts";
import { compileList } from "../src/selectors.ts";
import { analysePart } from "../src/states.ts";

describe("Phase 6C-P0 — selector serialization & state scanner soundness", () => {
  test("non-ASCII whitespace classes (.a\\a0 b:hover, .a\\2003 b:hover) preserve single class token and hover state", () => {
    for (const [esc, ch] of [
      ["\\a0 ", "\u00a0"],
      ["\\2003 ", "\u2003"],
    ] as const) {
      const { page } = readHtml(
        `<!doctype html><html><head><style>
          .a${esc}b { color: black; }
          .a${esc}b:hover { color: red; }
        </style></head><body>
          <div id="target" class="a${ch}b">Hi</div>
        </body></html>`,
        { viewport: { width: 400, height: 300 }, widths: [400] },
      );
      const keys = Object.keys(page.stateIndex);
      expect(keys.some((k) => k.endsWith(":hover"))).toBe(true);
    }
  });

  test("analysePart does not mutate cached base entry when analysing UA pseudo-element parts", () => {
    const plain1 = analysePart("input:hover");
    expect(plain1).not.toBeNull();
    expect(plain1!.pseudo).toBeNull();
    expect(plain1!.part).toBe("input:hover");

    const uaPart = analysePart("input::file-selector-button:hover");
    expect(uaPart).not.toBeNull();
    expect(uaPart!.pseudo).toBe("::file-selector-button");
    expect(uaPart!.part).toBe("input::file-selector-button:hover");

    const plain2 = analysePart("input:hover");
    expect(plain2).not.toBeNull();
    expect(plain2!.pseudo).toBeNull();
    expect(plain2!.part).toBe("input:hover");
    expect(plain2).not.toBe(uaPart);
  });

  test("escapeQuoted escapes CSS control characters and universal *| namespace survives serialization", () => {
    const attrSel = compileList("[data-v='a\\a b']:hover");
    expect(attrSel.dropped).toEqual([]);
    expect(attrSel.ok.length).toBe(1);
    expect(attrSel.ok[0]!.text).not.toContain("\n");
    expect(attrSel.ok[0]!.text).toContain("\\a ");

    const nsSel = compileList("*|*.foo:hover");
    expect(nsSel.dropped).toEqual([]);
    expect(nsSel.ok.length).toBe(1);
    expect(nsSel.ok[0]!.text).toContain("*|*");
  });

  test("hasSibling ignores + and ~ inside attribute values and escaped class names", () => {
    const escapedPlus = analysePart(".a\\+b:hover .child");
    expect(escapedPlus?.occ?.[0]?.hasSibling).toBe(false);

    const attrPlus = analysePart("div:hover [data-op='a+b']");
    expect(attrPlus?.occ?.[0]?.hasSibling).toBe(false);

    const realSib = analysePart("input:checked ~ .panel");
    expect(realSib?.occ?.[0]?.hasSibling).toBe(true);
  });
});
