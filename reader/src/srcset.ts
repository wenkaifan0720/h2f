// HTML responsive images at the resolver's device pixel ratio of one.
import { topLevelItems, type Style } from "./computed.ts";
import type { Natural } from "./images.ts";
import { mediaMatches, type Env } from "./media.ts";
import { attr, elementChildren, parentElement, tagOf, type Element } from "./parse.ts";

type Candidate = { url: string; density: number };

function sourceSize(sizes: string, env: Env, cs: Style): number {
  for (const item of topLevelItems(sizes)) {
    // The last component value is a CSS length, optionally preceded by a media condition.
    let start = 0, depth = 0;
    for (let i = 0; i < item.length; i++) {
      if (item[i] === "(") depth++;
      else if (item[i] === ")") depth--;
      else if (!depth && /\s/.test(item[i]!)) start = i + 1;
    }
    const value = item.slice(start).replace(/(\d)rem\b/gi, "$1em");
    const length = cs.lengthPx(value, 16);
    if (!/^(?:\d+(?:\.\d*)?|\.\d+)px$/.test(length)) continue;
    if (!start || mediaMatches(item.slice(0, start).trim(), env)) return parseFloat(length);
  }
  return env.width;
}

function choose(el: Element, env: Env, style: Style, fallback?: string | null): Candidate | null {
  const input = attr(el, "srcset");
  if (!input) return null;
  const candidates: Candidate[] = [];
  const size = sourceSize(attr(el, "sizes") ?? "", env, style);
  let widthBased = false;
  // URLs may themselves contain commas (notably data URLs). Only a trailing comma
  // or a comma after whitespace and descriptors terminates a candidate.
  const entries = /[^\t\n\f\r ,][^\t\n\f\r ]*/gy;
  let pos = 0;
  while (pos < input.length) {
    while (pos < input.length && /[\t\n\f\r ,]/.test(input[pos]!)) pos++;
    entries.lastIndex = pos;
    const match = entries.exec(input);
    if (!match) break;
    const url = match[0].replace(/,+$/, "");
    pos = entries.lastIndex;
    let descriptors = "";
    if (!match[0].endsWith(",")) {
      const comma = input.indexOf(",", pos);
      descriptors = input.slice(pos, comma === -1 ? undefined : comma).trim();
      pos = comma === -1 ? input.length : comma + 1;
    }
    let density = 1;
    if (descriptors) {
      const width = /^(\d+)w$/.exec(descriptors);
      const factor = /^((?:\d+|\d*\.\d+)(?:[eE][+-]?\d+)?)x$/.exec(descriptors);
      if (width && Number(width[1]) > 0) {
        density = Math.fround(Number(width[1]) / Math.fround(size));
        widthBased = true;
      } else if (factor) density = Math.fround(Number(factor[1]));
      else continue;
    }
    candidates.push({ url, density });
  }
  if (!candidates.length) return null;
  if (fallback && !widthBased && !candidates.some(c => c.density === 1)) candidates.push({ url: fallback, density: 1 });
  candidates.sort((a, b) => a.density - b.density);
  return candidates.find(c => c.density >= 1) ?? candidates[candidates.length - 1]!;
}

export function imageCandidate(img: Element, env: Env, style: Style): Candidate | null {
  const parent = parentElement(img);
  if (parent && tagOf(parent) === "picture") {
    for (const source of elementChildren(parent)) {
      if (source === img) break;
      if (tagOf(source) !== "source" || !mediaMatches(attr(source, "media") ?? "", env)) continue;
      const type = (attr(source, "type") ?? "").split(";")[0]!.trim();
      if (type && !/^image\/(?:png|jpeg|gif|webp|avif|svg\+xml|bmp|x-icon|vnd\.microsoft\.icon)$/i.test(type)) continue;
      const selected = choose(source, env, style);
      if (selected) return selected;
    }
  }
  return choose(img, env, style, attr(img, "src"));
}

export function densityAdjusted(raw: Natural, density: number): Natural {
  if (density === 1 || density === 0) return raw;
  const scale = Math.fround(1 / density);
  const pixels = (n: number | null) => n && Math.trunc(Math.fround(n * scale)) || null;
  const width = pixels(raw.width), height = pixels(raw.height);
  return { width, height, ratio: width && height ? Math.round(width / height * 1e4) / 1e4 : null };
}
