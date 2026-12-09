/** (M5) --sweep 320:1920:20 (from:to:step) or 320,375,390: the width sweep's widths */
export function sweepWidths(spec: string | undefined): number[] | undefined {
  if (!spec) return undefined;
  const m = /^(\d+):(\d+):(\d+)$/.exec(spec);
  if (m) {
    const [a, b, s] = [Number(m[1]), Number(m[2]), Number(m[3])];
    if (!(s > 0) || b < a) throw new Error("--sweep from:to:step");
    const out: number[] = [];
    for (let w = a; w <= b; w += s) out.push(w);
    return out;
  }
  const list = spec.split(",").map(Number);
  if (list.some((w) => !(w > 0))) throw new Error("--sweep from:to:step or a list of widths");
  return list;
}
