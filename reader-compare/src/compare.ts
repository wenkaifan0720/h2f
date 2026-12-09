import { validatePage } from "../../resolver/src/validate";
import { holds, keyOf, parseKey } from "../../resolver/src/compose";
import { pairFonts } from "./fonts";
import { css, family, localPath, type Roots } from "./normalize";

// The two inputs are JSON documents. Unknown FORMAT fields also pass through the leaf comparison.
type Obj = Record<string, any>;
type Path = (string | number)[];
type Group = { eligible: number; matched: number };
export type Counts = Record<string, Group>;
export type Features = Record<"family" | "condition" | "selector" | "combination" | "fields", Counts>;
const object = (x: unknown): x is Obj => x !== null && typeof x === "object" && !Array.isArray(x);
const keys = (a?: Obj, b?: Obj) => [...new Set([...Object.keys(a ?? {}), ...Object.keys(b ?? {})])].sort();
const own = (obj: Obj | undefined, key: string) => (obj && Object.hasOwn(obj, key) ? obj[key] : undefined);
const empty = () => Object.create(null);
export const emptyFeatures = (): Features => ({
  family: empty(),
  condition: empty(),
  selector: empty(),
  combination: empty(),
  fields: empty(),
});
export function addCount(table: Counts, name: string, eligible: number, matched: number) {
  const row = (table[name] ??= { eligible: 0, matched: 0 });
  row.eligible += eligible;
  row.matched += matched;
}

type Element = { node: Obj; id: string | null; path: string; key: string; index?: number };
type Location = { id: string | null; path: string };
type Match = { via: "id" | "path" | "unpaired" | "page"; candidate: Location | null; answer: Location | null };
type Condition = { name: string; kind: string; selector: string };
export type Difference = Match & {
  condition: string;
  property: string;
  candidateValue: unknown;
  answerValue: unknown;
};
export type Report = {
  equal: boolean;
  differences: Difference[];
  features: Features;
  elements: Match[];
  validation: { candidate: string[]; answer: string[] };
};

type Pair = { candidate?: Element; answer?: Element };

function element(node: Obj, parent: string, occurrence: number, index?: number): Element {
  if (!object(node) || typeof node.tag !== "string") throw Error("expected an element under " + parent);
  const pseudo = node.tag.startsWith("::");
  const key = pseudo ? node.tag : node.tag + "[" + occurrence + "]";
  return { node, key, path: parent + (pseudo ? "" : "/") + key, id: node.id ?? null, index };
}

function children(el?: Element): Element[] {
  const result: Element[] = [];
  const occurrences = new Map<string, number>();
  for (const [index, node] of (el?.node.children ?? []).entries()) {
    if (isRun(node)) continue;
    const n = (occurrences.get(node.tag) ?? 0) + 1;
    occurrences.set(node.tag, n);
    result.push(element(node, el!.path, n, index));
  }
  return result;
}

function pairTree(candidate: Obj, answer: Obj): Pair[] {
  const pairs: Pair[] = [];
  function visit(c?: Element, a?: Element) {
    pairs.push({ candidate: c, answer: a });
    const left = children(c),
      right = children(a);
    const byId = new Map(left.filter((e) => e.id).map((e) => [e.id, e]));
    const byKey = new Map(left.map((e) => [e.key, e]));
    const used = new Set<Element>();
    const paired = new Map<Element, Element>();
    // Preorder ids are only trustworthy where they identify the same source position.
    // Reserve tag paths before filling positional gaps: an inserted unlike sibling shifts all later ids.
    for (const e of right) {
      const byNumber = byId.get(e.id);
      const l = byNumber?.key === e.key ? byNumber : byKey.get(e.key);
      if (l) {
        paired.set(e, l);
        used.add(l);
      }
    }
    for (const [i, e] of right.entries()) {
      let l = paired.get(e);
      if (!l && left[i] && !used.has(left[i])) {
        l = left[i];
        used.add(l);
      }
      visit(l, e);
    }
    for (const l of left) if (!used.has(l)) visit(l);
    for (const k of keys(c?.node.pseudo, a?.node.pseudo)) {
      const cp = own(c?.node.pseudo, k),
        ap = own(a?.node.pseudo, k);
      visit(cp && element(cp, c!.path, 1), ap && element(ap, a!.path, 1));
    }
  }
  visit(element(candidate, "", 1), element(answer, "", 1));
  return pairs;
}
const isRun = (node: Obj) => object(node) && !("tag" in node) && typeof node.text === "string";
const describe = (el?: Element) => (el ? { id: el.id, path: el.path } : null);
const base = { name: "base", kind: "base", selector: "element" };

function stateCondition(parent: Condition, key: string): Condition {
  const { dark, owners } = parseKey(key);
  const states = owners.map((o) => o.states.join(":")).join(" ");
  const kind = [dark ? "dark" : "", states && "state " + states].filter(Boolean).join(" + ");
  return {
    selector: parent.selector,
    name: (parent.name === "base" ? "" : parent.name + " / ") + key,
    kind: (parent.kind === "base" ? "" : parent.kind + " + ") + kind,
  };
}

const pathText = (path: Path) =>
  path
    .map((part, i) => {
      if (typeof part === "number") return "[" + part + "]";
      if (!/^[\w-]+$/.test(part)) return "[" + JSON.stringify(part) + "]";
      return (i ? "." : "") + part;
    })
    .join("");
type Remap = (id: string) => string;
const identity: Remap = (id) => id;
const stateKey = (k: string, map: Remap) => {
  if (map === identity) return k;
  const { dark, owners } = parseKey(k);
  return keyOf(
    owners.map((o) => ({ ...o, id: map(o.id) })),
    dark,
  );
};
function rekey(obj: Obj | undefined, key: Remap): Obj {
  const result = empty();
  for (const [k, v] of Object.entries(obj ?? {})) {
    const name = key(k);
    if (Object.hasOwn(result, name)) throw Error("duplicate translated key " + name);
    result[name] = v;
  }
  return result;
}

export function compare(
  candidate: Obj,
  answer: Obj,
  roots: { candidate?: Roots; answer?: Roots; candidatePage?: string; answerPage?: string } = {},
): Report {
  const pairs = pairTree(candidate.root, answer.root);
  const translations = new Map<string, string>();
  const duplicates = new Set<string>();
  const answerIds = new Set<string>();
  for (const { candidate: c, answer: a } of pairs) {
    if (a?.id) {
      if (answerIds.has(a.id)) duplicates.add(a.id);
      answerIds.add(a.id);
    }
    if (!c?.id) continue;
    if (translations.has(c.id)) duplicates.add(c.id);
    translations.set(c.id, a?.id ?? "candidate/" + c.id);
  }
  const map: Remap = (id) => {
    if (duplicates.has(id)) return "duplicate/" + id;
    if (translations.has(id)) return translations.get(id)!;
    // A closer can refer to the owner's backdrop even without a styled pseudo-element.
    return id.replace(/^(e\d+)(?=::backdrop$)/, (owner) => translations.get(owner) ?? owner);
  };
  const animation = (name: string) => name.replace(/@(e\d+)(?=\s*(?:,|$))/g, (_, id) => "@" + map(id));
  const report: Report = {
    equal: false,
    differences: [],
    features: emptyFeatures(),
    elements: [],
    validation: { candidate: validatePage(candidate), answer: validatePage(answer) },
  };
  let match: Match = { via: "page", candidate: { id: null, path: "$page" }, answer: { id: null, path: "$page" } };

  function leaf(a: any, b: any, path: Path, cond: Condition, category: string, ca = a, cb = b) {
    const ok = ca === cb || (typeof ca === "number" && typeof cb === "number" && Math.abs(ca - cb) < 1e-6);
    addCount(report.features.fields, category, 1, Number(ok));
    if (category === "declaration") {
      const group = family(String(path.at(-1)));
      addCount(report.features.family, group, 1, Number(ok));
      addCount(report.features.combination, [group, cond.kind, cond.selector].join(" | "), 1, Number(ok));
      addCount(report.features.condition, cond.kind, 1, Number(ok));
      addCount(report.features.selector, cond.selector, 1, Number(ok));
    }
    if (!ok)
      report.differences.push({
        ...match,
        condition: cond.name,
        property: pathText(path),
        candidateValue: a === undefined ? { absent: true } : a,
        answerValue: b === undefined ? { absent: true } : b,
      });
  }

  function fields(a: any, b: any, path: Path, cond: Condition = base, category = "structure") {
    if (a === undefined && b === undefined) return;
    if ((object(a) || a === undefined) && (object(b) || b === undefined)) {
      const names = keys(a, b);
      if (!names.length && (a === undefined || b === undefined)) leaf(a, b, path, cond, category);
      for (const k of names) fields(own(a, k), own(b, k), [...path, k], cond, category);
    } else if ((Array.isArray(a) || a === undefined) && (Array.isArray(b) || b === undefined)) {
      const length = Math.max(a?.length ?? 0, b?.length ?? 0);
      if (!length && (a === undefined || b === undefined)) leaf(a, b, path, cond, category);
      for (let i = 0; i < length; i++) fields(a?.[i], b?.[i], [...path, i], cond, category);
    } else {
      let ca = a,
        cb = b;
      const k = path.at(-1)!;
      if (category === "declaration") {
        if (typeof a === "string") ca = css(String(k), k === "animation-name" ? animation(a) : a);
        if (typeof b === "string") cb = css(String(k), b);
      } else if (k === "source" || k === "darkSource") {
        if (a !== b && typeof a === "string") ca = localPath(a, roots.candidate ?? []);
        if (a !== b && typeof b === "string") cb = localPath(b, roots.answer ?? []);
      } else if (k === "frame" || category === "element reference") {
        if (typeof a === "string") ca = map(a);
      }
      leaf(a, b, path, cond, category, ca, cb);
    }
  }

  // A populated container is explained by its individual leaves. Preserve presence even
  // when an omitted FORMAT container is empty and consequently has no leaves to report.
  function emptyPresence(a: Obj | undefined, b: Obj | undefined, names: string[], cond: Condition, path: Path = []) {
    for (const k of names) {
      const av = own(a, k),
        bv = own(b, k);
      const present = av ?? bv;
      if (
        (av === undefined) !== (bv === undefined) &&
        present &&
        typeof present === "object" &&
        !Object.keys(present).length
      )
        leaf(av, bv, [...path, k], cond, "structure");
    }
  }

  function entry(a: Obj | undefined, b: Obj | undefined, cond: Condition, skip: Set<string>, path: Path = []) {
    for (const k of keys(a, b)) {
      if (skip.has(k)) continue;
      const av = own(a, k),
        bv = own(b, k);
      if (k === "parts") {
        emptyPresence(a, b, [k], cond, path);
        for (const part of keys(av, bv)) {
          entry(own(av, part), own(bv, part), { ...cond, selector: "::" + part }, none, [...path, k, part]);
        }
      } else if (k === "style" || k === "text") {
        emptyPresence(a, b, [k], cond, path);
        for (const prop of keys(av, bv)) fields(own(av, prop), own(bv, prop), [...path, k, prop], cond, "declaration");
      } else fields(av, bv, [...path, k], cond, k === "attrs" ? "attribute" : "structure");
    }
  }
  function states(a: Obj | undefined, b: Obj | undefined, parent: Condition) {
    const left = rekey(a, (k) => stateKey(k, map));
    for (const k of keys(left, b)) entry(own(left, k), own(b, k), stateCondition(parent, k), none);
  }
  const none = new Set<string>();
  const handled = new Set(["id", "pseudo", "children", "ranges", "states", "starting"]);
  const rangeHandled = new Set(["min", "max", "states"]);
  for (const { candidate: c, answer: a } of pairs) {
    match = {
      via: !a || !c ? "unpaired" : c.id && c.id === a.id && !duplicates.has(c.id) ? "id" : "path",
      candidate: describe(c),
      answer: describe(a),
    };
    report.elements.push(match);
    const left = c?.node,
      right = a?.node;
    const tag = right?.tag ?? left?.tag;
    const cond = { ...base, selector: tag.startsWith("::") ? tag : "element" };
    emptyPresence(left, right, ["children", "pseudo", "states", "ranges", "starting"], cond);
    entry(left, right, cond, handled);
    // Actual mixed child indices record where elements sit relative to text runs.
    fields(c?.index, a?.index, ["childIndex"], cond);
    const lc = left?.children ?? [],
      rc = right?.children ?? [];
    for (let i = 0; i < Math.max(lc.length, rc.length); i++) {
      fields(
        isRun(lc[i]) ? lc[i].text : undefined,
        isRun(rc[i]) ? rc[i].text : undefined,
        ["children", i, "text"],
        cond,
        "text",
      );
    }
    entry(left?.starting, right?.starting, { ...cond, name: "@starting-style", kind: "starting" }, none);
    states(left?.states, right?.states, cond);
    // Partition the union into inclusive integer-width intervals. Compare sparse contributions once,
    // preserving 'unset' and avoiding inherited copies of a single erroneous base declaration.
    const lrs = left?.ranges ?? [],
      rrs = right?.ranges ?? [];
    const starts = new Set<number>();
    for (const r of [...lrs, ...rrs]) {
      starts.add(r.min);
      if (r.max !== null) starts.add(r.max + 1);
    }
    const bounds = [...starts].sort((x, y) => x - y);
    for (const [i, min] of bounds.entries()) {
      const l = lrs.find((r: any) => holds(r, min)),
        r = rrs.find((r: any) => holds(r, min));
      if (!l && !r) continue;
      const width = {
        ...cond,
        name: "width " + min + ".." + (i + 1 < bounds.length ? bounds[i + 1] - 1 : "∞"),
        kind: "width",
      };
      entry(l, r, width, rangeHandled);
      states(l?.states, r?.states, width);
    }
  }

  match = { via: "page", candidate: { id: null, path: "$page" }, answer: { id: null, path: "$page" } };
  const special = new Set(["root", "fonts", "tokens", "keyframes", "stateIndex", "openers", "closers"]);
  emptyPresence(candidate, answer, ["fonts", "keyframes", "stateIndex", "openers", "closers"], base);
  for (const k of keys(candidate, answer))
    if (!special.has(k)) fields(own(candidate, k), own(answer, k), [k], base, k === "pictures" ? "picture" : "page");
  // Tokens have no type until substituted: keep their token strings literal.
  fields(candidate.tokens, answer.tokens, ["tokens"], base, "custom property");

  const fontPairs = pairFonts(candidate.fonts ?? [], answer.fonts ?? [], roots.candidatePage, roots.answerPage);
  for (const [i, { candidate: c, answer: a }] of fontPairs.entries()) {
    fields(c?.descriptors, a?.descriptors, ["fonts", i], base, "font");
    leaf(c?.content, a?.content, ["fonts", i, "file"], base, "font", c?.content.sha1, a?.content.sha1);
  }

  const frames = rekey(candidate.keyframes, animation);
  for (const name of keys(frames, answer.keyframes)) {
    const l = frames[name] ?? [],
      r = own(answer.keyframes, name) ?? [];
    for (let i = 0; i < Math.max(l.length, r.length); i++)
      entry(
        l[i],
        r[i],
        {
          name: "@keyframes " + name + " [" + i + ", offset " + (r[i]?.offset ?? l[i]?.offset) + "]",
          kind: "keyframe",
          selector: "@keyframes",
        },
        none,
        ["keyframes", name, i],
      );
  }
  for (const field of ["stateIndex", "openers", "closers"]) {
    const l = rekey(candidate[field], (k) => stateKey(k, map)),
      r = answer[field];
    for (const k of keys(l, r)) {
      let ca = own(l, k),
        cb = own(r, k);
      if (field === "stateIndex") {
        // Membership, unlike the document-order opener and closer lists, has no ordering.
        ca = ca?.slice().sort((x: string, y: string) => map(x).localeCompare(map(y)));
        cb = cb?.slice().sort((x: string, y: string) => x.localeCompare(y));
      }
      fields(ca, cb, [field, k], stateCondition(base, k), "element reference");
    }
  }
  report.equal = !report.differences.length;
  return report;
}
