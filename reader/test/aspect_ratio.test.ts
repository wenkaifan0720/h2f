import { describe, expect, test } from "bun:test";
import { mediaMatches } from "../src/media.ts";

describe("aspect-ratio media queries", () => {
  test("range syntax evaluates width / height ratio, not raw height", () => {
    expect(mediaMatches("(aspect-ratio > 1)", { width: 390, height: 844 })).toBe(false);
    expect(mediaMatches("(aspect-ratio < 1)", { width: 390, height: 844 })).toBe(true);
    expect(mediaMatches("(aspect-ratio > 1)", { width: 844, height: 390 })).toBe(true);
    expect(mediaMatches("(aspect-ratio >= 16/9)", { width: 1920, height: 1080 })).toBe(true);
    expect(mediaMatches("(aspect-ratio >= 16/9)", { width: 1024, height: 768 })).toBe(false);
    expect(mediaMatches("(1/2 <= aspect-ratio <= 2/1)", { width: 390, height: 844 })).toBe(false);
    expect(mediaMatches("(1/2 <= aspect-ratio <= 2/1)", { width: 800, height: 600 })).toBe(true);
  });

  test("min/max-aspect-ratio colon syntax evaluates ratio", () => {
    expect(mediaMatches("(min-aspect-ratio: 1/1)", { width: 390, height: 844 })).toBe(false);
    expect(mediaMatches("(max-aspect-ratio: 1/1)", { width: 390, height: 844 })).toBe(true);
    expect(mediaMatches("(min-aspect-ratio: 16/9)", { width: 1920, height: 1080 })).toBe(true);
  });
});
