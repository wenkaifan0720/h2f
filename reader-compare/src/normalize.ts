import { realpathSync } from "node:fs";
import { posix } from "node:path";
import { fileURLToPath } from "node:url";

export type Roots = readonly string[];

/** Relocate declared machine roots while retaining the path inside each one. */
export function localPath(path: string, roots: Roots): string {
  if (path.startsWith("file://")) path = fileURLToPath(path);
  if (/^[a-z]+:\/\//i.test(path)) return path;
  const clean = posix.normalize(path.replaceAll("\\", "/"));
  const underRoot = (file: string) => {
    for (const root of roots) {
      const prefix = posix.normalize(root.replaceAll("\\", "/")).replace(/\/$/, "");
      if (file.startsWith(prefix + "/")) return "local:" + file.slice(prefix.length + 1);
    }
  };
  const mapped = underRoot(clean);
  if (mapped) return mapped;
  // A saved source can use a symlink such as /var while the job and its source root
  // use /private/var. Only resolve local files when a relocation root was supplied.
  if (roots.length && posix.isAbsolute(clean)) {
    try {
      const physical = underRoot(realpathSync.native(clean));
      if (physical) return physical;
    } catch {
      // A page saved on another machine can still be compared by its recorded path.
    }
  }
  // The same workspace is often reached through an SSD mount, a symlink or another home.
  const workspace = clean.match(/\/(w2f_local\/.*)$/);
  if (workspace) return "workspace:" + workspace[1];
  return clean.replace(/^\/(?:Users|home)\/[^/]+\//, "home:/").replace(/^\/private\/tmp\//, "/tmp/");
}

const decimal = (n: number) => (Number.isFinite(n) ? String(Number(n.toFixed(5))) : String(n));
const number = /[+-]?(?:\d*\.\d+|\d+)(?:e[+-]?\d+)?/i.source;
const component = new RegExp("^(" + number + ")(%|deg|grad|turn|rad)?$", "i");
const degrees: Record<string, number> = { rad: 180 / Math.PI, grad: 0.9, turn: 360, deg: 1 };

function channel(value: string, scale: number, percent = false): number {
  const m = component.exec(value);
  if (!m || (m[2] && m[2] !== "%") || (percent && !m[2])) return NaN;
  return Math.max(0, Math.min(scale, Number(m[1]) * (m[2] ? scale / 100 : 1)));
}

// CSSOM prints a byte alpha as the shortest matching percentage if possible, otherwise three decimals.
function alphaFromByte(byte: number) {
  const pct = Math.round((byte * 100) / 255);
  return Math.round((pct * 255) / 100) === byte ? pct / 100 : Number((byte / 255).toFixed(3));
}

function color(value: string): string {
  const func = /^(rgb|hsl)a?\(([^()]*)\)$/i.exec(value);
  let channels: number[];
  let alpha: number;
  if (func) {
    const parts = func[2].trim().split(/\s*,\s*|\s*\/\s*|\s+/);
    if (parts.length !== 3 && parts.length !== 4) return value;
    alpha = parts[3] === undefined ? 1 : channel(parts[3], 1);
    if (func[1].toLowerCase() === "rgb") channels = parts.slice(0, 3).map((c) => channel(c, 255));
    else {
      const hue = component.exec(parts[0]);
      if (!hue || hue[2] === "%") return value;
      const factor = degrees[hue[2]?.toLowerCase() ?? "deg"];
      const h = (((Number(hue[1]) * factor) % 360) + 360) % 360;
      const s = channel(parts[1], 1, true),
        l = channel(parts[2], 1, true);
      channels = [0, 8, 4].map((n) => {
        const k = (n + h / 30) % 12;
        return 255 * (l - s * Math.min(l, 1 - l) * Math.max(-1, Math.min(k - 3, 9 - k, 1)));
      });
    }
  } else {
    if (!/^(?:#[\da-f]+|[a-z]+)$/i.test(value)) return value;
    const rgba = Bun.color(value, "[rgba]");
    if (!Array.isArray(rgba)) return value.toLowerCase() === "currentcolor" ? "currentcolor" : value;
    channels = rgba.slice(0, 3);
    alpha = alphaFromByte(rgba[3]);
  }
  if (![...channels, alpha].every(Number.isFinite)) return value;
  return "rgba(" + [...channels, alpha].map(decimal).join(",") + ")";
}

const tokens = new RegExp(
  [
    // Preserve quoted strings, URLs, CSS escapes and custom identifiers as entire tokens.
    String.raw`"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'`,
    String.raw`url\((?:\\[\s\S]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^)\\])*\)`,
    String.raw`(?:rgb|hsl)a?\([^()]*\)`,
    String.raw`#[\w-]+`,
    number + "(?:[a-zA-Z]+|%)?",
    String.raw`(?:[a-z_\\-]|[^\x00-\x7f])(?:[\w-]|[^\x00-\x7f]|\\.)*`,
    String.raw`\s+|[\s\S]`,
  ].join("|"),
  "gi",
);
const dimension = new RegExp("^(" + number + ")([a-z]+|%)?$", "i");
const lengthProperty =
  /(?:width|height|size|radius|gap|spacing|indent|offset|basis|thickness|distance)$|^(?:margin|padding|inset|scroll-margin|scroll-padding|background-position|border-spacing|stroke-dasharray|grid-template|grid-auto-(?:rows|columns))(?:-|$)|^(?:top|right|bottom|left|letter-spacing|line-height|box-shadow|text-shadow|object-position|transform-origin|perspective-origin|translate|perspective)$/;

export function css(property: string, value: string): string {
  const colors = /(?:color|shadow|image)$|^(?:fill|stroke|background|filter|backdrop-filter)$/.test(property);
  const typedMath = /\b(?:calc|min|max|clamp)\(/i.test(value);
  const out: string[] = [];
  const functions: string[] = [];
  for (const m of value.matchAll(tokens)) {
    const token = m[0];
    if (token === "(") functions.push((out.at(-1) ?? "").toLowerCase());
    if (token === ")") functions.pop();
    // Normalize whitespace one token at a time; the contents of strings and URLs are literal.
    if (/^\s+$/.test(token)) {
      const next = value[m.index! + token.length];
      if (out.length && next && next !== "," && next !== ")" && !["(", ","].includes(out.at(-1)!)) out.push(" ");
      continue;
    }
    if (/^url\(/i.test(token)) {
      const ref = /^url\(\s*(["']?)(picture:[\w-]+|#[\w-]+)\1\s*\)$/i.exec(token);
      out.push(ref ? "url(" + ref[2] + ")" : token);
      continue;
    }
    // A paint worklet's name or element(#id) can spell a named/hex color.
    if (
      colors &&
      !functions.some((f) => f === "paint" || f === "element" || f === "-moz-element") &&
      /^(?:#|[a-z])/i.test(token) &&
      value[m.index! + token.length] !== "("
    ) {
      out.push(color(token));
      continue;
    }
    const n = dimension.exec(token);
    if (!n) out.push(token);
    else {
      const unit = n[2]?.toLowerCase() ?? "";
      const v = Number(n[1]);
      const length =
        lengthProperty.test(property) ||
        functions.some((f) => /^(?:translate[xyz3d]*|perspective|blur|drop-shadow)$/.test(f));
      if (/^(animation|transition)-(duration|delay)$/.test(property) && unit === "s")
        out.push(decimal(v * 1000) + "ms");
      else out.push(decimal(v) + (v === 0 && unit === "px" && length && !typedMath ? "" : unit));
    }
  }
  return out.join("");
}

export function family(property: string): string {
  if (property.startsWith("--")) return "custom property";
  if (/^(min-|max-)?(width|height|block-size|inline-size)$|^(box-sizing|aspect-ratio)$/.test(property)) return "sizing";
  if (/^(top|left|right|bottom|position|z-index|inset)(-|$)/.test(property)) return "position";
  if (/^(color|fill|stroke|stop-color|flood-color)$/.test(property)) return "color";
  if (/^(letter-spacing|word-spacing|line-height|white-space|text-|word-|direction|unicode-bidi)/.test(property))
    return "text";
  if (/^(align-|justify-|place-|gap$|row-gap$|column-gap$)/.test(property)) return "alignment";
  return property.replace(/^-(webkit|moz)-/, "").split("-")[0] || property;
}
