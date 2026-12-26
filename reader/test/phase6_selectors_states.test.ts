// Phase 6C-P0 reader tests: selector escaping, CSS whitespace boundaries,
// analysePart cache immutability, and combinator scanning outside literals.
import { describe, expect, test } from "bun:test";
import { readHtml } from "../src/build.ts";
import { compileList, compileTokens } from "../src/selectors.ts";
import { analysePart, analyseTokens, tokensHaveState } from "../src/states.ts";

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

    // Sibling combinator in another :is() branch must not bleed into a sibling-free branch.
    const branchIso = analysePart(":is(.a:hover, .b + .c) .target");
    expect(branchIso?.occ?.[0]?.hasSibling).toBe(false);
  });

  test("token-native analysis preserves host/specificity/state deltas for escaped digits, delimiters, quotes, backslashes, controls, nested functions, and namespaces", () => {
    const html = `<!doctype html><html><head><style>
      .\\31 23 { color: rgb(0, 0, 0); }
      .\\31 23:hover { color: rgb(255, 0, 0); }
      .a\\+b { color: rgb(0, 0, 0); }
      .a\\+b:hover { color: rgb(0, 128, 0); }
      [data-v="a\\"b\\\\c\\a d"] { color: rgb(0, 0, 0); }
      [data-v="a\\"b\\\\c\\a d"]:hover { color: rgb(0, 0, 255); }
      .card:has(> input:checked) .badge { color: rgb(128, 0, 128); }
      .btn:not(:disabled) { color: rgb(10, 20, 30); }
      *|*.nsbox:hover { color: rgb(200, 100, 0); }
    </style></head><body>
      <div id="d1" class="123">digit</div>
      <div id="d2" class="a+b">plus</div>
      <div id="d3" data-v="a&quot;b\\c&#10;d">quoted</div>
      <div class="card"><input id="chk" type="checkbox" /><span class="badge">B</span></div>
      <button id="b1" class="btn">OK</button>
      <div id="d4" class="nsbox">NS</div>
    </body></html>`;
    const { page } = readHtml(html, { viewport: { width: 400, height: 300 }, widths: [400] });
    const keys = Object.keys(page.stateIndex);
    // At least 4 distinct hover owners (d1, d2, d3, d4) + checked owner (chk).
    const hoverKeys = keys.filter((k) => k.endsWith(":hover"));
    expect(hoverKeys.length).toBeGreaterThanOrEqual(4);
    expect(keys.some((k) => k.endsWith(":checked"))).toBe(true);

    // Direct token-native analysis without string round-tripping preserves specificity and host tokens.
    const compiled = compileList("div:is(.a, .b:hover) > .c, .card:has(> input:checked) .badge, *|*.nsbox:hover");
    expect(compiled.dropped).toEqual([]);
    expect(compiled.ok.length).toBe(3);

    const a0 = analyseTokens(compiled.ok[0]!.tokens, compiled.ok[0]!.text);
    expect(a0?.occ?.length).toBe(1);
    expect(a0!.occ![0]!.self).toBe(false);
    expect(a0!.occ![0]!.inHas).toBe(false);
    expect(a0!.occ![0]!.hostGeneric).toBe(false);
    expect(compileTokens(a0!.occ![0]!.hostTokens)).not.toBeNull();

    const a1 = analyseTokens(compiled.ok[1]!.tokens, compiled.ok[1]!.text);
    expect(a1?.occ?.length).toBe(1);
    expect(a1!.occ![0]!.inHas).toBe(true);
    expect(a1!.occ![0]!.self).toBe(false);
    expect(a1!.occ![0]!.hostGeneric).toBe(false);

    const a2 = analyseTokens(compiled.ok[2]!.tokens, compiled.ok[2]!.text);
    expect(a2?.occ?.length).toBe(1);
    expect(a2!.occ![0]!.self).toBe(true);
    expect(a2!.occ![0]!.hostGeneric).toBe(false);
    const plainNs = compileList(".nsbox:hover");
    expect(compiled.ok[2]!.spec).toBe(plainNs.ok[0]!.spec);
    expect(compiled.ok[2]!.spec).toBe(2000); // (0, 2, 0): 1 class + 1 pseudo-class (base-1000 packed)

    // Attribute value literally containing ':hover' is NOT misclassified as a state selector.
    const literalAttr = compileList("[data-note=':hover']");
    expect(literalAttr.ok.length).toBe(1);
    expect(tokensHaveState(literalAttr.ok[0]!.tokens)).toBe(false);
  });
});
