import { createHash } from "node:crypto";
import { closeSync, constants, fstatSync, openSync, readSync, realpathSync } from "node:fs";
import { dirname, isAbsolute, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// Fingerprint the opened file. Repeated comparisons in a proof or a batch can reuse its hash.
const cache = new Map<string, { fingerprint: string; sha1: string }>();
function fontDigest(file: string, pageFile?: string) {
  let path = file.startsWith("file://") ? fileURLToPath(file) : file;
  if (!isAbsolute(path)) {
    if (!pageFile) throw Error("a relative font needs its page.json location: " + file);
    path = resolve(dirname(pageFile), path);
  }
  const physical = realpathSync.native(path);
  if (!/\.(?:ttf|ttc|otf|woff2?)$/i.test(physical)) throw Error("expected a font file: " + physical);
  const fd = openSync(physical, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd, { bigint: true });
    if (!stat.isFile()) throw Error("expected a regular font file: " + physical);
    const fingerprint = [stat.dev, stat.ino, stat.size, stat.mtimeNs, stat.ctimeNs].join("/");
    const known = cache.get(physical);
    if (known?.fingerprint === fingerprint) return known.sha1;
    const hash = createHash("sha1"),
      buffer = Buffer.allocUnsafe(128 * 1024);
    let bytes: number;
    while ((bytes = readSync(fd, buffer, 0, buffer.length, null)) > 0) hash.update(buffer.subarray(0, bytes));
    const end = fstatSync(fd, { bigint: true });
    if (end.size !== stat.size || end.ctimeNs !== stat.ctimeNs || end.mtimeNs !== stat.mtimeNs)
      throw Error("font changed during comparison: " + physical);
    const sha1 = hash.digest("hex");
    cache.set(physical, { fingerprint, sha1 });
    return sha1;
  } finally {
    closeSync(fd);
  }
}

type Face = { descriptors: Record<string, unknown>; key: string; content: { file: string; sha1: string } };
function faces(list: Record<string, any>[], pageFile?: string): Face[] {
  return list.map((f) => {
    const descriptors: Record<string, unknown> = {
      family: f.family,
      weight: f.weight,
      style: f.style,
      stretch: f.stretch ?? "normal",
    };
    for (const name of ["range", "unicode-range", "unicodeRange"])
      if (Object.hasOwn(f, name)) descriptors[name] = f[name];
    return {
      descriptors,
      key: JSON.stringify(descriptors),
      content: { file: f.file, sha1: fontDigest(f.file, pageFile) },
    };
  });
}

export function pairFonts(
  left: Record<string, any>[],
  right: Record<string, any>[],
  leftPath?: string,
  rightPath?: string,
) {
  const candidates = new Set(faces(left, leftPath)),
    answers = faces(right, rightPath);
  const pairs = new Map<Face, Face>();
  // Reserve exact faces first, including duplicates. Then explain a content change
  // under the original descriptors, or a descriptor change on the same font bytes.
  for (const matches of [
    (a: Face, b: Face) => a.key === b.key && a.content.sha1 === b.content.sha1,
    (a: Face, b: Face) => a.key === b.key,
    (a: Face, b: Face) => a.content.sha1 === b.content.sha1,
    (a: Face, b: Face) => a.descriptors.family === b.descriptors.family,
  ]) {
    for (const answer of answers) {
      if (pairs.has(answer)) continue;
      for (const candidate of candidates)
        if (matches(candidate, answer)) {
          candidates.delete(candidate);
          pairs.set(answer, candidate);
          break;
        }
    }
  }
  const result: { candidate?: Face; answer?: Face }[] = answers.map((answer) => ({
    answer,
    candidate: pairs.get(answer),
  }));
  for (const candidate of candidates) result.push({ candidate });
  return result;
}
