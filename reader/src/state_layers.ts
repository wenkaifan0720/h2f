// The reader and browser resolver serialize the same FORMAT state deltas.
// A dark atom displaces the light combination, unless a dark combination wins outright.
/** The entries an element layers under a condition key, in order (FORMAT v2 composition, compose.ts layerKeys). */
export function layerKeys(states: Record<string, unknown> | undefined, key: string): string[] {
  const st = states ?? {};
  if (st[key]) return [key];
  const parts = key.split(" ");
  let darkK = false;
  if (parts[0] === "scheme:dark") { darkK = true; parts.shift(); }
  const mediaParts: string[] = [];
  while (parts.length && parts[0]!.startsWith("media:")) mediaParts.push(parts.shift()!);
  const owners = parts.map((p) => { const i = p.indexOf(":"); return { id: p.slice(0, i), states: p.slice(i + 1).match(/not\(:[a-z-]+\)|[a-z-]+/g) ?? [] }; });
  const out: string[] = [];
  if (darkK && st["scheme:dark"]) out.push("scheme:dark");
  for (const mp of mediaParts) {
    if (darkK && st[`scheme:dark ${mp}`]) out.push(`scheme:dark ${mp}`);
    else if (st[mp]) out.push(mp);
  }
  if (!owners.length) return out;
  const hasDarkPart = darkK && owners.some((o) => {
    const k = `${o.id}:${o.states.join(":")}`;
    return !!st[`scheme:dark ${k}`] || o.states.some((s) => !!st[`scheme:dark ${o.id}:${s}`]);
  });
  const chain = parts.join(" ");
  if (chain !== key && st[chain] && !hasDarkPart) return [...out, chain];
  for (const o of owners) {
    const k = `${o.id}:${o.states.join(":")}`;
    if (darkK && st[`scheme:dark ${k}`]) {
      out.push(`scheme:dark ${k}`);
    } else if (o.states.length > 1 && k !== key && st[k] && !(darkK && o.states.some((s) => !!st[`scheme:dark ${o.id}:${s}`]))) {
      out.push(k);
    } else {
      for (const s of o.states) {
        const ak = `${o.id}:${s}`;
        if (darkK && st[`scheme:dark ${ak}`]) out.push(`scheme:dark ${ak}`);
        else if (st[ak]) out.push(ak);
      }
    }
  }
  return out;
}
