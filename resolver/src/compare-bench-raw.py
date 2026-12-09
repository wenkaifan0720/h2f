"""Compare the development fixtures and the served-document scripts-off control.

python3 compare-bench-raw.py <fixtures> <work>
python3 compare-bench-raw.py --catalog <fixtures> <work> <corpus>
"""
from collections import Counter
import json
import math
from pathlib import Path
import sys

import numpy as np
from PIL import Image

from regions import REGION_FAIL_PX, largest_regions, passes

HOOKS = {"icon", "status-bar", "home-indicator", "tab-bar"}
WIDTHS = (375, 390, 430)


def tree(root, collapse):
    nodes = {}
    hook_ids = []

    def visit(node, path, under_hook=False, through_contents=False):
        hook = node.get("hook", {}).get("tag", node["tag"])
        placeholder = hook in HOOKS
        mask_box = (placeholder and not under_hook) or through_contents
        if mask_box:
            hook_ids.append(node["id"])
        nodes[path] = (hook if placeholder else node["tag"], node)
        children = [c for c in node.get("children", []) if "id" in c]
        if collapse:
            # The old bare catalog host omitted tab-bar entirely (no app tabs).
            children = [c for c in children if not (c["tag"] == "tab-bar" and c["style"].get("display") == "none")]
        if not (collapse and placeholder):
            for i, child in enumerate(children):
                visit(child, f"{path}/{i}", under_hook or placeholder, mask_box and node["style"].get("display") == "contents")

    visit(root, "0")
    return nodes, hook_ids


def picture(path):
    with Image.open(path) as im:
        rgba = np.asarray(im.convert("RGBA"), dtype=np.int32)
    return (255 - rgba[:, :, :3]) * rgba[:, :, 3:4]


def compare(left, right, collapse):
    a_root = json.loads((left / "page.json").read_text())["root"]
    b_root = json.loads((right / "page.json").read_text())["root"]
    a, _ = tree(a_root, collapse)
    b, _ = tree(b_root, collapse)
    # The left (scripts-off) reference defines one fixed mask on the two images.
    a_hooks = tree(a_root, False)[1]
    if a.keys() != b.keys() or any(a[k][0] != b[k][0] for k in a):
        raise ValueError(f"unmatched source trees for {left.name} and {right.name}")
    styles = []
    for path, (_, before) in a.items():
        after = b[path][1]
        props = {}
        for prop in sorted(before["style"].keys() | after["style"].keys()):
            values = [n["style"].get(prop) for n in (before, after)]
            if values[0] != values[1]:
                props[prop] = values
        if props:
            label = before.get("name") or " ".join(c["text"].strip() for c in before.get("children", []) if isinstance(c.get("text"), str))[:65]
            styles.append(dict(path=path, label=label, left_id=before["id"], served_id=after["id"], props=props))
    frames = {}
    jobs = []
    for w in WIDTHS:
        ab, bb = [json.loads((d / f"boxes.chrome.{w}.json").read_text())["boxes"] for d in (left, right)]
        moved, missing, common = [], [], 0
        for path in a:
            na, nb = a[path][1], b[path][1]
            aa, ba = ab.get(na["id"]), bb.get(nb["id"])
            if aa is None or ba is None:
                if aa != ba:
                    missing.append(path)
                continue
            common += 1
            delta = [ba[0]-aa[0], ba[1]-aa[1], ba[0]+ba[2]-aa[0]-aa[2], ba[1]+ba[3]-aa[1]-aa[3]]
            err = round(max(map(abs, delta)), 4)
            if err:
                moved.append(dict(path=path, served_id=nb["id"], name=nb.get("name"), left=aa, served=ba, max_edge_px=err))
        diff = np.abs(picture(left / f"shot.chrome.{w}.png") - picture(right / f"shot.chrome.{w}.png"))
        if diff.shape != (844, w, 3):
            raise ValueError("unexpected capture size")
        keep = np.ones(diff.shape[:2], dtype=bool)
        for i in a_hooks:
            if i not in ab:
                continue
            x, y, bw, bh = ab[i]
            if bw <= 0 or bh <= 0:
                continue
            keep[max(0, math.floor(y)):max(0, math.ceil(y+bh)), max(0, math.floor(x)):max(0, math.ceil(x+bw))] = False
        changed = np.any(diff != 0, axis=2)
        rects = [ab[i] for i in a_hooks if i in ab and ab[i][2] > 0 and ab[i][3] > 0]
        jobs.append((right / f"shot.chrome.{w}.png", left / f"shot.chrome.{w}.png", rects))
        frames[w] = dict(boxes_common=common, missing=missing, boxes_changed=len(moved),
                         boxes_over_2=sum(item["max_edge_px"] > 2 for item in moved), moved=moved,
                         pixels_changed=int(changed.sum()), full_mae=float(diff.mean()/255),
                         excluded_px=int((~keep).sum()), kept_pixels_changed=int(changed[keep].sum()),
                         masked_mae=float(diff[keep].mean()/255))
    # the pass (owner, 12-01): the full-frame mean under 2 and no off-pixel region of REGION_FAIL_PX or more
    for w, largest in zip(WIDTHS, largest_regions(jobs)):
        f = frames[w]
        f.update(largest_region_px=largest, pass_mean=f["full_mae"] < 2, passes=passes(f["full_mae"], largest))
    return dict(widths=frames, styles=styles)



def shell_sizes(raw, control):
    """Check fixed placeholder geometry against the original shell with its scripts off."""
    a, _ = tree(json.loads((raw / "page.json").read_text())["root"], True)
    b, _ = tree(json.loads((control / "page.json").read_text())["root"], True)
    measured = Counter()
    differences = []
    for w in WIDTHS:
        ab, bb = [json.loads((d / f"boxes.chrome.{w}.json").read_text())["boxes"] for d in (raw, control)]
        for path, (tag, node) in a.items():
            if tag not in HOOKS:
                continue
            if path not in b or b[path][0] != tag:
                raise ValueError("unmatched shell placeholder")
            x, y = ab.get(node["id"]), bb.get(b[path][1]["id"])
            if x is None and y is None:
                continue
            measured[tag] += 1
            if x is None or y is None or x[2:] != y[2:]:
                differences.append(dict(width=w, path=path, tag=tag, raw=x, shell=y))
    return dict(checked=dict(measured), differences=differences)

def main(fixtures, work):
    rows = []
    bench_pass = [0, 0]  # frames passing; frames the mean alone passes that a region fails
    mutation_rows = []
    detail = {}
    for rel in (fixtures / "bench.txt").read_text().splitlines():
        id = rel.removesuffix(".html").replace("/", "__")
        served = fixtures / "v2/bench" / id
        raw = compare(fixtures / "v2/bench-raw" / id, served, True)
        control = compare(work / "served-scripts-off" / id, served, False)
        geometry = shell_sizes(fixtures / "v2/bench-raw" / id, work / "served-scripts-off" / id)
        detail[id] = dict(raw_to_served=raw, scripts_off_to_served=control, placeholder_sizes=geometry)
        mutations = json.loads((work / "served-scripts-off" / id / "preview-mutations.json").read_text())
        detail[id]["preview_inline_mutations"] = mutations
        changes = Counter(prop for s in mutations for prop in s["props"])
        mutation_rows.append(f"\n### {id}\n")
        if not mutations:
            mutation_rows.append("The preview made no inline style changes.")
        for change in mutations:
            label = " ".join((change["label"] or "").split())[:65]
            node = f"part {change['part']}" if change["part"] else f"DOM element {change['index']}"
            values = ", ".join(f"`{k}` from `{old or '(absent)'}` to `{new or '(absent)'}`" for k, (old, new) in change["props"].items())
            mutation_rows.append(f"- {node} {label} — {values}")
        props = ", ".join(f"{k} ×{v}" for k, v in changes.most_common()) or "none"
        def triplet(data, k, fmt):
            return " / ".join(format(data["widths"][w][k], fmt) for w in WIDTHS)
        frames = list(raw["widths"].values())
        bench_pass[0] += sum(f["passes"] for f in frames)
        bench_pass[1] += sum(f["pass_mean"] and not f["passes"] for f in frames)
        rows.append(f"| {id} | {triplet(raw, 'boxes_over_2', 'd')} | {triplet(raw, 'full_mae', '.3f')} | {triplet(raw, 'largest_region_px', 'd')} | {' / '.join('pass' if f['passes'] else 'fail' for f in frames)} | {triplet(raw, 'masked_mae', '.3f')} | {triplet(control, 'boxes_over_2', 'd')} | {triplet(control, 'full_mae', '.3f')} | {props} |")
    (work / "bench-comparison.json").write_text(json.dumps(detail, indent=1) + "\n")
    (work / "bench-comparison.md").write_text("""# Development bench references

Each triplet gives 375 / 390 / 430 px. Box counts use a difference greater than 2 px on any edge. MAE uses RGB levels on the 0–255 scale over white.

The first three columns compare the raw document with the archived served reference. Elements match by their path in the source tree with each placeholder treated as a single element. The masked mean excludes the script-free reference hook boxes at the same coordinates on both images.

The last three columns compare the same expanded, font-mapped served HTML with scripts disabled before navigation against the archived settled preview. They include all chrome descendants. The final column counts inline CSS changes directly observed after running the original preview at its design width, compared with an inert parse of its own input. The companion JSON lists both values, element IDs, every shifted box and exact pixel counts at each width.

| Screen | Raw boxes >2 | Raw full MAE | Raw largest region px | Raw pass | Raw masked MAE | Preview script boxes >2 | Preview script MAE | Inline changes at 390 |
|---|---:|---:|---:|---|---:|---:|---:|---|
""" + "\n".join(rows) + "\n\n## Inline style changes at 390 px\n" + "\n".join(mutation_rows) + "\n")
    checked = sum(sum(page["placeholder_sizes"]["checked"].values()) for page in detail.values())
    mismatches = sum(len(page["placeholder_sizes"]["differences"]) for page in detail.values())
    print(f"{len(rows)} development screens, {len(rows)*3} widths per comparison; {mismatches}/{checked} placeholder sizes differ; "
          f"raw against served: {bench_pass[0]} pairs pass, {bench_pass[1]} pass the mean but have a region of {REGION_FAIL_PX} px or more")


def catalog_comparison(fixtures, work, corpus):
    archive = {}
    rows = []
    moved = pixels = passing = page_pass = masked_passing = masked_page_pass = region_fail = 0
    for entry in (corpus / "dev.txt").read_text().splitlines():
        ident = entry.removesuffix(".html").replace("/", "__")
        res = compare(fixtures / "v2/catalog-raw" / ident, fixtures / "v2/dev" / ident, True)
        archive[ident] = res
        frames = list(res["widths"].values())
        moved += sum(f["boxes_over_2"] > 0 for f in frames)
        pixels += sum(f["pixels_changed"] > 0 for f in frames)
        # the pass, as in h2f/guard/score.ts (owner, 12-01): the full-frame mean under 2 and no off-pixel region of
        # REGION_FAIL_PX or more; the masked mean beside it
        passing += sum(f["passes"] for f in frames)
        page_pass += all(f["passes"] for f in frames)
        region_fail += sum(f["pass_mean"] and not f["passes"] for f in frames)
        masked_passing += sum(f["masked_mae"] < 2 for f in frames)
        masked_page_pass += all(f["masked_mae"] < 2 for f in frames)
        def values(k, fmt):
            return " / ".join(format(f[k], fmt) for f in frames)
        rows.append(f"| {ident} | {values('boxes_changed', 'd')} | {values('boxes_over_2', 'd')} | {values('pixels_changed', 'd')} | {values('full_mae', '.4f')} | {values('largest_region_px', 'd')} | {values('masked_mae', '.4f')} |")
    summary = f"{len(archive)} development pages and {len(rows)*3} pairs. {moved} pairs have a box edge more than 2 px apart. {pixels} pairs differ in RGB. {passing} pairs pass (full-frame mean below 2 and no off-pixel region of {REGION_FAIL_PX} px or more), and every width passes on {page_pass} pages. {region_fail} pairs pass the mean but have a region of {REGION_FAIL_PX} px or more (masked mean below 2: {masked_passing} pairs, {masked_page_pass} pages)."
    (work / "catalog-comparison.json").write_text(json.dumps(archive, indent=1) + "\n")
    (work / "catalog-comparison.md").write_text("# Catalog raw against expanded Chrome references\n\n" + summary + """

Each triplet gives 375 / 390 / 430 px. Boxes match by path in the authored tree. A placeholder counts as one element. A disabled tab bar occupies no space. The fixed script-free reference mask applies to both images. The accompanying JSON includes every changed box, absolute pixel counts, excluded area and both means.

| Screen | Boxes changed | Boxes >2 px | Changed pixels | Full MAE | Largest region px | Masked MAE |
|---|---:|---:|---:|---:|---:|---:|
""" + "\n".join(rows) + "\n")
    print(summary)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--catalog"]:
        catalog_comparison(*map(Path, sys.argv[2:]))
    else:
        main(*map(Path, sys.argv[1:]))
