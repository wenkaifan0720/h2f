/**
 * The font map: which file Chrome draws each family the catalog names in. It is drip's own rule
 * (packages/design_catalog/src/standins.ts at the corpus revision): the stand-ins for Apple's faces (native's Inter cuts
 * for SF Pro, Nunito for SF Pro Rounded, Newsreader for New York, JetBrains Mono for SF Mono; a PostScript name bound to
 * its own cut whatever weight is asked), less any family fonts.css defines (Inter), then fonts.css's committed faces.
 *
 *   bun src/fontmap.ts            writes fonts.json beside package.json
 */
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { CATALOG_FONTS, NATIVE_FONTS, RESOLVER_DIR } from "./paths.ts";

export type Face = { family: string; file: string; weight: string; style: string; stretch?: string };

const INTER_CUTS = [
  { weight: 300, range: "1 350" },
  { weight: 400, range: "351 450" },
  { weight: 500, range: "451 550" },
  { weight: 600, range: "551 650" },
  { weight: 700, range: "651 1000" },
];
const interFile = (w: number) => `NativeInter-${w}.ttf`;
const interCut = (w: number) => (w <= 300 ? 300 : w >= 700 ? 700 : Math.round(w / 100) * 100);
const SF_WEIGHTS: Array<[string, number]> = [
  ["Ultralight", 100], ["Thin", 200], ["Light", 300], ["Regular", 400], ["Medium", 500],
  ["Semibold", 600], ["Bold", 700], ["Heavy", 800], ["Black", 900],
];
const NEW_YORK_WEIGHTS = SF_WEIGHTS.filter(([n]) => ["Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"].includes(n));
const FAMILIES = { sans: ["SF Pro", "SF Pro Text", "SF Pro Display"], rounded: ["SF Pro Rounded"], serif: ["New York"], mono: ["SF Mono"] };

/** drip's standInRules(), file names only. */
function standInRules(): Array<{ family: string; file: string; weight: string }> {
  const rules: Array<{ family: string; file: string; weight: string }> = [];
  for (const family of [...FAMILIES.sans, "Inter"]) for (const cut of INTER_CUTS) rules.push({ family, file: interFile(cut.weight), weight: cut.range });
  for (const family of FAMILIES.rounded) rules.push({ family, file: "NativeRounded.ttf", weight: "200 1000" });
  for (const family of FAMILIES.serif) rules.push({ family, file: "NativeSerif.ttf", weight: "200 800" });
  for (const family of FAMILIES.mono) rules.push({ family, file: "NativeMono.ttf", weight: "1 1000" });
  for (const [name, weight] of SF_WEIGHTS) {
    for (const italic of ["", "Italic"]) rules.push({ family: `SFPro-${name}${italic}`, file: interFile(interCut(weight)), weight: "1 1000" });
    rules.push({ family: `SFProRounded-${name}`, file: "NativeRounded.ttf", weight: String(Math.max(200, weight)) });
  }
  rules.push({ family: "SFPro-ExpandedBold", file: interFile(700), weight: "1 1000" });
  for (const [name, weight] of NEW_YORK_WEIGHTS) {
    for (const italic of ["", "Italic"]) rules.push({ family: `NewYork-${name}${italic}`, file: "NativeSerif.ttf", weight: String(Math.min(800, weight)) });
  }
  for (const [name] of SF_WEIGHTS.filter(([, w]) => w >= 300 && w <= 800)) rules.push({ family: `SFMono-${name}`, file: "NativeMono.ttf", weight: "1 1000" });
  return rules;
}

/** fonts.css's @font-face rules. */
function committedFaces(): Face[] {
  const css = readFileSync(join(CATALOG_FONTS, "fonts.css"), "utf8");
  const faces: Face[] = [];
  for (const m of css.matchAll(/@font-face\{([^}]*)\}/g)) {
    const body = m[1]!;
    const family = /font-family:'([^']+)'/.exec(body)?.[1];
    const file = /file=([^')]+)/.exec(body)?.[1];
    const weight = /font-weight:([^;]+)/.exec(body)?.[1]?.trim() ?? "400";
    const style = /font-style:([^;]+)/.exec(body)?.[1]?.trim() ?? "normal";
    if (family && file) faces.push({ family, file: join(CATALOG_FONTS, file), weight, style });
  }
  return faces;
}

/** Every face a catalog page carries, in drip's order (pageFaces): the stand-ins, then the committed faces. */
export function buildFaces(): Face[] {
  const committed = committedFaces();
  const defined = new Set(committed.map((f) => f.family.toLowerCase()));
  const stand = standInRules()
    .filter((r) => !defined.has(r.family.toLowerCase()))
    .map((r) => ({ family: r.family, file: join(NATIVE_FONTS, r.file), weight: r.weight, style: "normal" }));
  return [...stand, ...committed];
}

/** Families the page defines (lower case), for the system-ui stand-in rule. */
export const definedFamilies = (faces: Face[]) => new Set(faces.map((f) => f.family.toLowerCase()));

export function loadFaces(): Face[] {
  return JSON.parse(readFileSync(join(RESOLVER_DIR, "fonts.json"), "utf8")).faces as Face[];
}

if (import.meta.main) {
  const faces = buildFaces();
  const out = {
    about:
      "h2f font map (lane R). drip's rule at the corpus revision (design_catalog/src/standins.ts pageFaces): Apple's faces drawn in native's stand-ins (NativeInter cuts for SF Pro/SF Pro Text/SF Pro Display and SFPro-<Weight>, NativeRounded = Nunito for SF Pro Rounded and SFProRounded-<Weight>, NativeSerif = Newsreader for New York, NativeMono = JetBrains Mono for SF Mono), less families fonts.css defines (Inter is fonts.css's variable Inter.ttf), then fonts.css. system-ui/-apple-system/BlinkMacSystemFont/ui-sans-serif get 'SF Pro' put before them in the page's font-family lists (drip's withStandIn), since Chromium drops an @font-face named system-ui.",
    faces,
  };
  writeFileSync(join(RESOLVER_DIR, "fonts.json"), JSON.stringify(out, null, 1) + "\n");
  console.log(`fonts.json: ${faces.length} faces`);
}
