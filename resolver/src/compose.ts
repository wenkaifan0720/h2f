// FORMAT v2 composition of state entries: the layering the emitter applies, shared by the resolver (it writes a range's
// state entries as differences from this composition) and the rebuild check (it draws each state frame from it).
//
// Under a condition key an element takes: its base style and text; each range entry holding the width; then the state
// entries the key layers, in order, each followed by the same key's entry in those ranges; last, a range's entry for the
// condition's own key when the layering did not use that key (M4).
// The layering (FORMAT v2): the element's own entry for the key replaces it; otherwise the scheme first, then the owners
// outermost first, an owner's combined states entry (press, keyboard focus) in place of its single states; a chain
// entry, when the element has one, replaces the owners' layering.
export type Style = Record<string, string>;
export type Owner = { id: string; states: string[] };

const ownerKey = (o: Owner) => `${o.id}:${o.states.join(":")}`;
export const keyOf = (owners: Owner[], dark: boolean) => [dark ? "scheme:dark" : null, ...owners.map(ownerKey)].filter(Boolean).join(" ");

export function parseKey(key: string): { dark: boolean; owners: Owner[] } {
  const parts = key.split(" ");
  let dark = false;
  if (parts[0] === "scheme:dark") {
    dark = true;
    parts.shift();
  }
  const owners = parts.map((p) => {
    const i = p.indexOf(":");
    return { id: p.slice(0, i), states: p.slice(i + 1).match(/not\(:[a-z-]+\)|[a-z-]+/g) ?? [] };
  });
  return { dark, owners };
}

/** The keys of the entries an element layers under the condition, in order (only keys it has an entry for). */
export function layerKeys(states: Record<string, unknown> | undefined, key: string): string[] {
  const st = states ?? {};
  if (st[key]) return [key];
  const { dark, owners } = parseKey(key);
  const out: string[] = [];
  if (dark && st["scheme:dark"]) out.push("scheme:dark");
  if (!owners.length) return out;
  const chain = keyOf(owners, false);
  if (chain !== key && st[chain]) return [...out, chain];
  for (const o of owners) {
    const k = ownerKey(o);
    if (o.states.length > 1 && k !== key && st[k]) out.push(k);
    else for (const s of o.states) if (st[`${o.id}:${s}`]) out.push(`${o.id}:${s}`);
  }
  return out;
}

/** "unset" removes the longhand (the resolver's reading); keep it to write it as the CSS keyword (the rebuild's). */
export function overlay(cur: Style, diff: Style | undefined, keepUnset = false) {
  if (!diff) return;
  for (const [k, v] of Object.entries(diff)) {
    if (v === "unset" && !keepUnset) delete cur[k];
    else cur[k] = v;
  }
}

export const holds = (r: { min: number; max: number | null }, w: number) => w >= r.min && (r.max === null || w <= r.max);

/** An element's (or pseudo-element's) style and text at width w (null: the base width) under a condition key (null: at rest). */
export function composeAt(el: any, w: number | null, key: string | null, keepUnset = false): { style: Style; text?: Style } {
  const style: Style = { ...(el.style ?? {}) };
  let text: Style | undefined = el.text ? { ...el.text } : undefined;
  const rs: any[] = w === null ? [] : (el.ranges ?? []).filter((r: any) => holds(r, w));
  for (const r of rs) {
    overlay(style, r.style, keepUnset);
    if (r.text) {
      text = text ?? {};
      overlay(text, r.text, keepUnset);
    }
  }
  if (key === null) return { style, text };
  const add = (e: any) => {
    if (!e) return;
    overlay(style, e.style, keepUnset);
    if (e.text) {
      text = text ?? {};
      overlay(text, e.text, keepUnset);
    }
  };
  const keys = layerKeys(el.states, key);
  for (const k of keys) {
    add(el.states[k]);
    for (const r of rs) add(r.states?.[k]);
  }
  if (!keys.includes(key)) for (const r of rs) add(r.states?.[key]);
  return { style, text };
}
