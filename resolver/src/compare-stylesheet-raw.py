"""Compare archived and script-free DEVELOPMENT fixtures. Run under the full-run lock.

python3 compare-stylesheet-raw.py general|states <fixtures> <work>
"""
import argparse
from html.parser import HTMLParser
from difflib import SequenceMatcher
import json
import math
from pathlib import Path
import re

import numpy as np
from PIL import Image

from regions import REGION_FAIL_PX, largest_regions, passes


def read(path):
    return json.loads(path.read_bytes())


def children(node):
    return [c for c in node.get("children", []) if "id" in c]


def signature(node):
    return (node["tag"], node.get("name"), *(node["attrs"].get(attr)
            for attr in ("class", "href", "name", "type", "role", "aria-label")))


def pairs(old, new):
    """Match within the same parent. Match identical sibling signatures in order."""
    result = {}

    def visit(a, b):
        result[a["id"]] = b["id"]
        for name in a.get("pseudo", {}).keys() & b.get("pseudo", {}).keys():
            visit(a["pseudo"][name], b["pseudo"][name])
        ac, bc = children(a), children(b)
        matcher = SequenceMatcher(None, list(map(signature, ac)), list(map(signature, bc)), autojunk=False)
        for action, a0, a1, b0, b1 in matcher.get_opcodes():
            if action == "equal" or (action == "replace" and
                    [n["tag"] for n in ac[a0:a1]] == [n["tag"] for n in bc[b0:b1]]):
                for x, y in zip(ac[a0:a1], bc[b0:b1]):
                    visit(x, y)

    visit(old, new)
    return result


def masks(node, inside=False, through=False):
    hooked = node.get("hook", {}).get("tag", node["tag"]) in {"status-bar", "home-indicator", "tab-bar", "icon"}
    principal = (hooked and not inside) or through
    contents = principal and node["style"].get("display") == "contents"
    if principal:
        yield node["id"]
    if contents:
        yield from (x["id"] for x in node.get("pseudo", {}).values())
    for child in children(node):
        yield from masks(child, inside or hooked, contents)


def geometry(old, new, ids):
    matched = {a: b for a, b in ids.items() if a in old and b in new}
    moved = []
    for a, b in matched.items():
        x, y, w, h = old[a]
        xx, yy, ww, hh = new[b]
        diff = round(max(abs(x-xx), abs(y-yy), abs(x+w-xx-ww), abs(y+h-yy-hh)), 4)
        if diff:
            moved.append((diff, a, b))
    return dict(common=len(matched), changed=len(moved), over2=sum(d > 2 for d, _, _ in moved),
                worst=max(moved, default=(0, None, None)), old_only=len(old)-len(matched), new_only=len(new)-len(matched))


def png_mean(a, b, rects):
    if a.read_bytes() == b.read_bytes() and not rects:
        return dict(masked_mean=0., full_mean=0., excluded=0, changed_px=0)

    def values(path):
        with Image.open(path) as im:
            v = np.array(im.convert("RGBA"), dtype=np.int32)
        return (255-v[:, :, :3]) * v[:, :, 3:4]

    delta = np.abs(values(a) - values(b))
    h, w, _ = delta.shape
    keep = np.ones((h, w), dtype=bool)
    for x, y, width, height in rects:
        keep[max(0, math.floor(y)):max(0, math.ceil(y+height)),
             max(0, math.floor(x)):max(0, math.ceil(x+width))] = False
    return dict(masked_mean=float(delta[keep].mean() / 255), full_mean=float(delta.mean() / 255), excluded=int((~keep).sum()),
                changed_px=int((np.any(delta, axis=2) & keep).sum()))


class SourceActions(HTMLParser):
    def __init__(self):
        super().__init__()
        self.scripts = []
        self.opens = []
        self.overlays = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "script":
            self.scripts.append(attrs.get("src") or "inline")
        if attrs.get("data-open"):
            self.opens.append(attrs["data-open"])
        if "data-overlay" in attrs and attrs.get("id"):
            self.overlays.add(attrs["id"])


def compare(old, new):
    before, after = [read(d/"page.json") for d in (old, new)]
    jo, jn = [read(d/"oracle.json") for d in (old, new)]
    ids = pairs(before["root"], after["root"])
    hooks = list(masks(after["root"]))
    assert jo["widths"] == jn["widths"]

    def translate(key):
        return re.sub(r'(?<!\w)e\d+(?!\w)', lambda m: ids.get(m[0], "UNMATCHED"), key)

    def file_key(key):
        return key.replace(":", "_").replace(" ", "+")

    def frames(manifest):
        yield ""
        yield from manifest["states"]
        for m in manifest["motion"]:
            for t in (0, 25, 50, 75, 100):
                yield f"{m['key']}@t{t}"

    new_frames = set(frames(jn))
    matched = {k: translate(k) for k in frames(jo) if translate(k) in new_frames}
    old_only = [k for k in frames(jo) if k not in matched]
    new_only = sorted(new_frames - set(matched.values()))
    # The resolver hard-links identical outputs inside a page. Cache repeated frame comparisons.
    geom_cache, rgb_cache, rows, row_keys = {}, {}, [], []
    for ko, kn in matched.items():
        for w in jn["widths"]:
            of = str(w) + ("@" + file_key(ko) if ko else "")
            nf = str(w) + ("@" + file_key(kn) if kn else "")
            ob, nb = old/f"boxes.chrome.{of}.json", new/f"boxes.chrome.{nf}.json"
            os, ns = old/f"shot.chrome.{of}.png", new/f"shot.chrome.{nf}.png"
            bkey = (ob.stat().st_ino, nb.stat().st_ino)
            if bkey not in geom_cache:
                nbox = read(nb)["boxes"]
                rects = tuple(tuple(nbox[i]) for i in hooks if i in nbox and min(nbox[i][2:]) > 0)
                geom_cache[bkey] = geometry(read(ob)["boxes"], nbox, ids), rects
            boxes, rects = geom_cache[bkey]
            ikey = (os.stat().st_ino, ns.stat().st_ino, rects)
            if ikey not in rgb_cache:
                rgb_cache[ikey] = png_mean(os, ns, rects)
            rows.append(dict(width=w, archived=ko, static=kn, **boxes, **rgb_cache[ikey]))
            row_keys.append((ikey, os, ns, rects))
    # the pass (owner, 12-01): the full-frame mean under 2 and no off-pixel region (the guard's rule) of REGION_FAIL_PX
    # or more; each distinct pair measured once
    todo = {}
    for ikey, os, ns, rects in row_keys:
        if ikey not in todo and rgb_cache[ikey]["changed_px"] + rgb_cache[ikey]["excluded"] and os.read_bytes() != ns.read_bytes():
            todo[ikey] = (ns, os, rects)
    largest = dict(zip(todo, largest_regions(list(todo.values()))))
    for r, (ikey, *_rest) in zip(rows, row_keys):
        r["largest_region_px"] = largest.get(ikey, 0)
        r["pass_mean"] = r["full_mean"] < 2
        r["passes"] = passes(r["full_mean"], r["largest_region_px"])
    sweep = {}
    if (new/"boxes.chrome.sweep.json").exists():
        a,b = [read(d/"boxes.chrome.sweep.json")["boxes"] for d in (old,new)]
        assert a.keys() == b.keys()
        sweep = {w: geometry(a[w], b[w], ids) for w in b}
    def faces(page):
        return {(f["family"], f["weight"], f["style"], f.get("stretch"), str(Path(f["file"]).resolve(strict=True)))
                for f in page["fonts"]}

    actions = SourceActions()
    actions.feed(Path(after["source"]).read_text())
    return dict(old_only=old_only, new_only=new_only, frames=rows, sweep=sweep,
                same_font_files=faces(before) == faces(after), archived_source_bytes=before.get("sourceBytes"),
                static_source_bytes=after.get("sourceBytes"), scripts=actions.scripts, linked_overlays=sorted(set(actions.opens) & actions.overlays),
                source=after["source"], old_states=len(jo["states"]), new_states=len(jn["states"]),
                old_motions=len(jo["motion"]), new_motions=len(jn["motion"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("split", choices=("general", "states"))
    parser.add_argument("fixtures", type=Path)
    parser.add_argument("work", type=Path)
    args = parser.parse_args()
    split, f, work = args.split, args.fixtures, args.work
    archive = (f/"v2" if split == "general" else f)/split
    published = f/"v2"/(split+"-raw")
    results = {}
    table = ["# " + split.capitalize() + " development reference comparison", "",
             "Base screenshots use the RGB mean on the 0–255 scale over white. Both images use the script-free placeholder mask. "
             "Boxes match by tag and sibling signatures within each parent, including matching pseudo-elements. "
             "A moved box differs by more than 2 CSS pixels on any edge.", "",
             "| Page | Width | Common boxes | Moved | Archive only | Static only | Masked pixels | Masked mean |",
             "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for line in (f/(split+".txt")).read_text().splitlines():
        page = line.split("\t")[0] if split == "states" else line.removesuffix("/index.html").removesuffix(".html").replace("/", "__")
        data = compare(archive/page, published/page)
        results[page] = data
        for r in data["frames"]:
            if r["static"]:
                continue
            table.append(f"| {page} | {r['width']} | {r['common']} | {r['over2']} | {r['old_only']} | "
                         f"{r['new_only']} | {r['excluded']} | {r['masked_mean']:.6f} |")
    table += ["", "## State and motion changes", "",
              "Archived keys below have no corresponding script-free frame after matching the owners. "
              "Each motion lists one key for all five time samples. The JSON retains individual sample keys and all comparable frames."]
    for page, data in results.items():
        removed = list(dict.fromkeys(x.split("@t")[0] for x in data["old_only"]))
        added = list(dict.fromkeys(x.split("@t")[0] for x in data["new_only"]))
        if removed or added:
            table += ["", "### " + page, ""]
            if removed:
                table.append("Archive only " + ", ".join(f"`{k}`" for k in removed) + ".")
            if added:
                table.append("Script-free only " + ", ".join(f"`{k}`" for k in added) + ".")
    if split == "general":
        table += ["", "## Script-controlled overlays", "",
                  "These controls use the shared app.js click handler to reveal an authored hidden overlay. "
                  "Its initial load only attaches click and Escape handlers. Each target below has a matching trigger on the same page.", ""]
        table += [f"- `{p}` opens " + ", ".join(f"`{k}`" for k in d["linked_overlays"]) + "."
                  for p, d in results.items() if d["linked_overlays"]]
    (work/(split+"-comparison.md")).write_text("\n".join(table)+"\n")
    (work/(split+"-comparison.json")).write_text(json.dumps(results, separators=(",", ":"))+"\n")
    frames = [r for p in results.values() for r in p["frames"]]
    print(f"{split}: {len(results)} pages, {len(frames)} comparable frame pairs; {sum(r['passes'] for r in frames)} pass, "
          f"{sum(r['pass_mean'] and not r['passes'] for r in frames)} pass the mean but have a region of {REGION_FAIL_PX} px or more")


if __name__ == "__main__":
    main()
