"""(v2.1) The system faces macOS has, for page.json fonts: one line per face of every font file under the given folders.
postScriptName (what CDP CSS.getPlatformFontsForNode names), family, weight ("400", or "min max" for a variable wght
axis), style, file and index in a collection. Usage: python3 -I sysfaces.py <out.json> <dir>..."""
import json, os, sys
from fontTools.ttLib import TTFont, TTCollection

def faces(path):
    if path.lower().endswith(".ttc"):
        return list(enumerate(TTCollection(path, lazy=True).fonts))
    return [(0, TTFont(path, lazy=True, fontNumber=-1))]

def name(f, *ids):
    t = f["name"] if "name" in f else None
    if t is None:
        return ""
    for i in ids:
        n = t.getDebugName(i)
        if n:
            return n
    return ""

# (v2.2) --extract <collection> <index> <out>: one face of a collection as its own file
if len(sys.argv) > 1 and sys.argv[1] == "--extract":
    TTCollection(sys.argv[2]).fonts[int(sys.argv[3])].save(sys.argv[4])
    sys.exit(0)

out = []
for top in sys.argv[2:]:
    for d, _, files in os.walk(top):
        for fn in sorted(files):
            if not fn.lower().endswith((".ttf", ".otf", ".ttc")):
                continue
            p = os.path.join(d, fn)
            try:
                for idx, f in faces(p):
                    os2 = f["OS/2"] if "OS/2" in f else None
                    w = str(os2.usWeightClass) if os2 else "400"
                    if "fvar" in f:
                        for a in f["fvar"].axes:
                            if a.axisTag == "wght":
                                w = "%d %d" % (round(a.minValue), round(a.maxValue))
                    italic = bool(os2 and (os2.fsSelection & 0x201)) or bool("head" in f and f["head"].macStyle & 2)
                    # a bold face that says 400 (Courier-Bold): its flags win
                    bold = bool(os2 and (os2.fsSelection & 0x20)) or bool("head" in f and f["head"].macStyle & 1)
                    if bold and " " not in w and int(w) < 600:
                        w = "700"
                    out.append({"ps": name(f, 6), "family": name(f, 16, 1), "weight": w, "style": "italic" if italic else "normal", "file": p, "index": idx})
            except Exception as e:
                print("skip", p, e, file=sys.stderr)
json.dump(out, open(sys.argv[1], "w"), indent=0)
print(len(out))
