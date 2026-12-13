import { describe, expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { fontInfo } from "../src/cmap.ts";

describe("OpenType fvar + avar + HVAR variable font ch advance", () => {
  test("computes opsz-adjusted zero advance matching Chrome when variable font is available", () => {
    const candidates = [
      "/Volumes/Extreme Pro/drip-data/h2f-loops/v2_rounds/r5_new_sources_audit/stage/fonts/DMSans.ttf",
      "/Volumes/Extreme Pro/drip-data/opus_designs/sora_audio/fonts/DMSans.ttf",
    ];
    const dmSans = candidates.find((p) => existsSync(p));
    if (!dmSans) return; // Optional local corpus font; skip cleanly in CI without it.

    const info = fontInfo(dmSans);
    expect(info).not.toBeNull();
    expect(info!.zero).toBeCloseTo(0.656, 4);
    expect(info!.zeroAt).toBeDefined();

    // At opsz=9 (default), 46ch @ 14px = 422.464px; at opsz=14 with avar+HVAR,
    // Chrome computes 440.332px (zero = 0.683746).
    const z9 = info!.zeroAt!({ opsz: 9, wght: 400 })!;
    const z14 = info!.zeroAt!({ opsz: 14, wght: 400 })!;
    expect(46 * 14 * z9).toBeCloseTo(422.464, 2);
    expect(46 * 14 * z14).toBeCloseTo(440.332, 2);
  });
});
