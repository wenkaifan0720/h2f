import { createHash } from "node:crypto";
import { isDeepStrictEqual } from "node:util";
import { compare, type Difference } from "./compare";
import { css, family } from "./normalize";

type Page = Record<string, any>;
type Place = { id: string | null; path: string; depth: number | null };
type Bag = Place & { map: Record<string, string>; prefix: string; condition: string; kind: string };
type Target = { bag: Bag; prop: string; family: string };
const absent = { absent: true };
const changesPerPage = 20;
const partName = (name: string) => (/^[\w-]+$/.test(name) ? "." + name : "[" + JSON.stringify(name) + "]");

function randomFor(seed: number, id: string) {
  // Page-local stream: the result is independent of batch ordering and machine paths.
  let state = createHash("sha256")
    .update(String(seed) + "\n" + id)
    .digest()
    .readUInt32LE();
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let x = Math.imul(state ^ (state >>> 15), state | 1);
    x ^= x + Math.imul(x ^ (x >>> 7), x | 61);
    return ((x ^ (x >>> 14)) >>> 0) / 4294967296;
  };
}

function shuffle<T>(xs: T[], random: () => number) {
  for (let i = xs.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1));
    [xs[i], xs[j]] = [xs[j], xs[i]];
  }
  return xs;
}

// Derive the expected address directly from the FORMAT tree before each comparator call.
function inventory(page: Page) {
  const bags: Bag[] = [];
  const elements: { node: Page; place: Place }[] = [];
  function entry(block: Page, place: Place, condition: string, kind: string, prefix = "") {
    for (const name of ["style", "text"])
      if (block[name] && typeof block[name] === "object")
        bags.push({ ...place, map: block[name], condition, kind, prefix: prefix + name });
    for (const [name, part] of Object.entries(block.parts ?? {}))
      entry(part as Page, place, condition, kind, prefix + "parts" + partName(name) + ".");
  }
  function states(block: Page, place: Place, width?: string) {
    for (const [key, state] of Object.entries(block.states ?? {})) {
      const kind = key === "scheme:dark" ? "dark" : key.startsWith("scheme:dark ") ? "dark-state" : "state";
      entry(state as Page, place, width ? width + " / " + key : key, width ? "width-" + kind : kind);
    }
  }
  function visit(node: Page, path: string, depth: number) {
    const place = { id: node.id, path, depth };
    if (!node.tag.startsWith("::")) elements.push({ node, place });
    entry(node, place, "base", "base");
    if (node.starting) entry(node.starting, place, "@starting-style", "starting");
    states(node, place);
    for (const range of node.ranges) {
      const width = "width " + range.min + ".." + (range.max ?? "∞");
      entry(range, place, width, "width");
      states(range, place, width);
    }
    const occurrences = new Map<string, number>();
    for (const child of node.children ?? [])
      if (child.tag) {
        const n = (occurrences.get(child.tag) ?? 0) + 1;
        occurrences.set(child.tag, n);
        visit(child, path + "/" + child.tag + "[" + n + "]", depth + 1);
      }
    for (const pseudo of Object.values(node.pseudo ?? {}) as Page[]) visit(pseudo, path + pseudo.tag, depth + 1);
  }
  visit(page.root, "/" + page.root.tag + "[1]", 0);
  for (const [name, frames] of Object.entries(page.keyframes ?? {}) as [string, Page[]][]) {
    frames.forEach((frame, i) =>
      entry(
        frame,
        { id: null, path: "$page", depth: null },
        "@keyframes " + name + " [" + i + ", offset " + frame.offset + "]",
        "keyframe",
        "keyframes" + partName(name) + "[" + i + "].",
      ),
    );
  }
  const targets: Target[] = bags.flatMap((bag) =>
    Object.keys(bag.map)
      .sort()
      .map((prop) => ({ bag, prop, family: family(prop) })),
  );
  return { bags, targets, elements };
}

type Operation = "change" | "remove" | "add";
function trial(
  check: typeof compare,
  copy: Page,
  answer: Page,
  { bag, prop, family }: Target,
  operation: Operation,
  value?: string,
) {
  const present = Object.hasOwn(bag.map, prop),
    old = bag.map[prop];
  if (operation === "add" ? present : !present) throw Error("mutation precondition failed for " + prop);
  const location = { id: bag.id, path: bag.path };
  const expected: Difference = {
    via: bag.id === null ? "page" : "id",
    answer: location,
    candidate: location,
    condition: bag.condition,
    property: bag.prefix + partName(prop),
    answerValue: present ? old : absent,
    candidateValue: operation === "remove" ? absent : value,
  };
  try {
    if (operation === "remove") delete bag.map[prop];
    else bag.map[prop] = value!;
    const { differences } = check(copy, answer);
    const ok = differences.length === 1 && isDeepStrictEqual(differences[0], expected);
    return { operation, kind: bag.kind, family, depth: bag.depth, ok, expected, differences };
  } finally {
    if (present) bag.map[prop] = old;
    else delete bag.map[prop];
  }
}

// Favor values already found on the page for the same property. CSS-wide keywords also
// make an observable changed declaration for unfamiliar families with only one spelling.
const alternatives: Record<string, string[]> = {
  display: ["block", "inline", "flex"],
  opacity: ["0.25", "0.75"],
  visibility: ["visible", "hidden"],
  color: ["#123456", "#abcdef"],
  position: ["relative", "absolute"],
  "box-sizing": ["border-box", "content-box"],
  "scrollbar-width": ["thin", "none"],
  "writing-mode": ["vertical-rl", "horizontal-tb"],
  hyphens: ["auto", "none"],
  direction: ["rtl", "ltr"],
  "unicode-bidi": ["isolate", "normal"],
  "line-break": ["strict", "loose"],
  "object-fit": ["cover", "fill"],
  cursor: ["pointer", "help"],
  transform: ["scale(2)", "scale(3)"],
  filter: ["blur(2px)", "blur(3px)"],
  "backdrop-filter": ["blur(2px)", "blur(3px)"],
  "text-shadow": ["0px 1px black", "0px 2px blue"],
  "overflow-wrap": ["anywhere", "break-word"],
  "-webkit-locale": ['"fr"', '"ja"'],
  "view-transition-name": ["none", "proof-card"],
  "stroke-linecap": ["square", "round"],
  "stroke-linejoin": ["round", "bevel"],
  "clip-path": ["none", "inset(5px)"],
  "font-synthesis": ["none", "weight style"],
  "list-style-type": ["disc", "square"],
  "font-optical-sizing": ["auto", "none"],
  "text-transform": ["uppercase", "lowercase"],
  "font-variant-caps": ["small-caps", "normal"],
  "text-wrap-style": ["balance", "pretty"],
  "justify-content": ["center", "end"],
  "background-origin": ["border-box", "content-box"],
  "letter-spacing": ["2px", "3px"],
  "font-style": ["italic", "normal"],
  "white-space": ["nowrap", "pre"],
  "flex-direction": ["row", "column"],
  "overflow-clip-margin": ["2px", "3px"],
  "align-self": ["start", "end"],
  "outline-style": ["solid", "dashed"],
  "vertical-align": ["middle", "bottom"],
  "box-shadow": ["0px 1px black", "0px 2px blue"],
  "white-space-collapse": ["preserve", "collapse"],
  "pointer-events": ["auto", "none"],
  "font-family": ["serif", "monospace"],
};
function replacement(t: Target, pool: Map<string, Set<string>>, random: () => number) {
  const old = t.bag.map[t.prop],
    normal = css(t.prop, old);
  const observed = [...(pool.get(t.prop) ?? [])].filter((v) => v !== "unset" && css(t.prop, v) !== normal);
  if (observed.length) return observed[Math.floor(random() * observed.length)];
  const unit = /^-?(?:\d*\.)?\d+(px|%|ms|s|deg)?$/.exec(old);
  const candidates = [
    ...(alternatives[t.prop] ?? []),
    ...(/color$|^(?:fill|stroke)$/.test(t.prop) ? alternatives.color : []),
    ...(/^border-.*-style$/.test(t.prop) ? ["solid", "dashed"] : []),
    ...(unit ? ["1", "2"].map((n) => n + (unit[1] ?? "")) : []),
    "initial",
    "inherit",
  ];
  return candidates.find((v) => css(t.prop, v) !== normal)!;
}

// Use a read-only augmented baseline only for condition kinds absent from the saved answer.
function missingConditionTrials(check: typeof compare, answer: Page, missing: string[], random: () => number) {
  if (!missing.length) return [];
  const baseline = structuredClone(answer);
  const nodes = shuffle(inventory(baseline).elements, random).sort((a, b) => b.place.depth! - a.place.depth!);
  const n = nodes[Math.floor(random() * Math.max(1, Math.ceil(nodes.length / 4)))].node;
  for (const kind of missing) {
    if (kind === "keyframe") {
      let name = "reader-proof";
      while (Object.hasOwn(baseline.keyframes, name)) name += "-x";
      baseline.keyframes[name] = [
        { offset: 0, style: { opacity: "0.25" } },
        { offset: 1, style: { opacity: "0.75" } },
      ];
      n.style["animation-name"] = name;
    } else if (kind === "width") {
      const range = n.ranges[0] ?? { min: baseline.viewport.width + 1, max: null, style: {} };
      if (!n.ranges.length) n.ranges.push(range);
      (range.style ??= {}).opacity = "0.25";
    } else {
      const key = kind === "dark" ? "scheme:dark" : n.id + ":hover";
      ((n.states[key] ??= {}).style ??= {}).opacity = "0.25";
      const index: string[] = (baseline.stateIndex[key] ??= []);
      if (!index.includes(n.id)) index.push(n.id);
    }
  }
  const copy = structuredClone(baseline);
  const targets = shuffle(inventory(copy).targets, random);
  return missing.map((kind) => {
    const t = targets.find((t) => t.bag.kind === kind && t.prop === "opacity")!;
    return trial(check, copy, baseline, t, "change", "0.625");
  });
}

export function runMutations(copy: Page, answer: Page, seed: number, pageKey: string, check: typeof compare = compare) {
  const random = randomFor(seed, pageKey);
  const { targets, bags, elements } = inventory(copy);
  if (!targets.length) throw Error("no saved declaration to change or remove");
  shuffle(targets, random);
  const pool = new Map<string, Set<string>>();
  for (const { bag, prop } of targets) {
    if (!pool.has(prop)) pool.set(prop, new Set());
    pool.get(prop)!.add(bag.map[prop]);
  }
  const availableKinds = [...new Set(targets.map((t) => t.bag.kind))].sort();
  const availableFamilies = [...new Set(targets.map((t) => t.family))].sort();
  const availableConditions = [...new Set(targets.map((t) => t.bag.condition))].sort();
  const deepest = elements.reduce((max, e) => Math.max(max, e.place.depth!), 0);
  const kinds = new Set<string>(),
    families = new Set<string>(),
    nodes = new Set<string>(),
    conditions = new Set<string>();
  const used = new Set<Target>();
  function choose(options: Target[]) {
    let best = options[0],
      bestScore = -1;
    for (const t of options) {
      const b = t.bag;
      const score =
        128 * Number(!kinds.has(b.kind)) +
        64 * Number(b.depth !== 0 || deepest === 0) +
        32 * Number(!families.has(t.family)) +
        16 * Number((b.depth ?? deepest) >= Math.ceil(deepest / 2)) +
        8 * Number(!nodes.has(b.path)) +
        4 * Number(!conditions.has(b.condition)) +
        2 * Number(!used.has(t));
      if (score > bestScore) {
        best = t;
        bestScore = score;
      }
    }
    kinds.add(best.bag.kind);
    families.add(best.family);
    nodes.add(best.bag.path);
    conditions.add(best.bag.condition);
    used.add(best);
    return best;
  }
  function change(t: Target) {
    return trial(check, copy, answer, t, "change", replacement(t, pool, random));
  }
  const mutations = [];
  for (let i = 0; i < changesPerPage; i++) {
    let remaining = targets.filter((t) => !used.has(t));
    if (!remaining.length) remaining = shuffle([...targets], random);
    mutations.push(change(choose(remaining)));
  }
  mutations.push(trial(check, copy, answer, choose(targets), "remove"));
  // Only add a genuine, absent longhand to an existing style map.
  const additions: Target[] = [];
  for (const bag of bags.filter((b) => b.prefix.endsWith("style"))) {
    for (const prop of [
      "opacity",
      "outline-offset",
      "text-indent",
      "letter-spacing",
      "margin-left",
      "row-gap",
      "perspective",
      "stroke-width",
      "word-spacing",
      "column-rule-width",
    ]) {
      if (!Object.hasOwn(bag.map, prop)) additions.push({ bag, prop, family: family(prop) });
    }
  }
  if (!additions.length) throw Error("no absent longhand available for addition");
  const add = choose(shuffle(additions, random));
  mutations.push(trial(check, copy, answer, add, "add", add.prop === "opacity" ? "0.625" : "13px"));
  // The page can contain more families than the twenty randomized slots.
  const uncovered = availableFamilies.filter((f) => !families.has(f));
  const familyChecks = uncovered.map((f) => change(choose(targets.filter((t) => t.family === f))));
  // Some answers have more distinct range bounds and state owner keys than random slots.
  const conditionChecks = availableConditions
    .filter((c) => !conditions.has(c))
    .map((c) => change(choose(targets.filter((t) => t.bag.condition === c))));
  const missing = ["width", "state", "dark", "keyframe"].filter((k) => !availableKinds.includes(k));
  const conditionControls = missingConditionTrials(check, answer, missing, random);
  return {
    seed,
    pageKey,
    availableKinds,
    availableConditions,
    availableFamilies,
    deepest,
    mutations,
    familyChecks,
    conditionChecks,
    conditionControls,
  };
}
