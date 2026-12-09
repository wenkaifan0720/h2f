"""Join WPT assertions, archived score evidence, saved declarations and actual dev lowering."""

import csv
import gzip
import re
from collections import Counter, defaultdict
from urllib.parse import urlsplit

from baseline import H2F, LANE_DIR, OUT, RUN, Source, Path, csv_out, load, save, summarize
from rules import RULES, matches, E, L, R

# The C3 scorecard's cause is a signal, not a per-page proof. Broad symptoms are
# routed using WPT's assertion and the reference and widget on the discrepant box.
SIGNALS = [
    ("writing-mode", "vertical"),
    ("text-orientation", "orientation"),
    ("direction: rtl", "bidi"),
    ("grid track subgrid", "subgrid"),
    ("grid line name", "lines"),
    ("table", "table"),
    ("position: sticky", "sticky"),
    ("position: fixed", "fixed"),
    ("float / clear", "float"),
    ("line-clamp", "clamp"),
    ("margin-trim", "trim"),
    ("containment", "contain"),
    ("display: contents", "contents"),
    ("ruby", "ruby"),
    ("list-item", "marker"),
    ("aspect-ratio", "ratio"),
    ("control width", "control"),
    ("form control", "control"),
    ("img src not a picture", "image-asset"),
    ("replaced element", "replaced"),
    ("intrinsic size", "intrinsic"),
    ("calc()", "math"),
    ("% size outside flex", "percentage"),
    ("% padding", "edges"),
    ("% margin", "edges"),
    ("overflow:", "overflow"),
    ("text: white-space", "space"),
    ("text: word-break", "break"),
    ("text: text-align", "justify"),
    ("text: letter-spacing", "spacing"),
    ("text: text-indent", "indent"),
    ("text: text-transform", "transform"),
    ("text: tab-size", "tab"),
    ("vertical-align", "vertical-align"),
    ("absolute box", "abs"),
    ("absolute positioning", "abs"),
    ("relative offsets", "relative"),
    ("inline-block", "atomic"),
    ("inline-level box", "inline"),
    ("inline element", "inline"),
    ("grid layout", "grid"),
    ("flex layout", "flex"),
    ("multi-column", "multi"),
    ("border-style", "border"),
    ("background-size", "background"),
    ("position in px", "background"),
]
# Finer specification targets for failures for which the archive named only a symptom.
CONTEXT = [
    (r"margin-trim", "trim"),
    (r"collapsing.margin|margin.collaps", "collapse"),
    (r"subgrid", "subgrid"),
    (r"writing.mode|orthogonal", "vertical"),
    (r"line-clamp|block-ellipsis", "clamp"),
    (r"tab-size|pre-wrap-tab", "tab"),
    (r"white-space|white.space|break-spaces|segment.break", "space"),
    (r"word.break|line.break|overflow.wrap|hyphen", "break"),
    (r"text-indent|hanging.punct", "indent"),
    (r"text.transform", "transform"),
    (r"text-align|justif", "justify"),
    (r"letter.spacing|word.spacing", "spacing"),
    (r"line.height|font.size|baseline", "text"),
    (r"vertical.align", "vertical-align"),
    (r"aspect.ratio", "ratio"),
    (r"contain.intrinsic|containment", "contain"),
    (r"content.size|min-content|max-content|fit-content|stretch-fit", "intrinsic"),
    (r"min.width|min.height|max.width|max.height|propdef-height|propdef-width", "minmax"),
    (r"fixed.pos|position.fixed", "fixed"),
    (r"sticky", "sticky"),
    (r"absolute|abspos|abs-non-replaced", "abs"),
    (r"relative.pos|rel-pos", "relative"),
    (r"inline.block|inline.flex|inline.grid", "atomic"),
    (r"float|clearance", "float"),
    (r"display.contents", "contents"),
    (r"table", "table"),
    (r"(?:multi|fragment).column", "multi"),
    (r"overflow|scroll", "overflow"),
    (r"grid.lanes|masonry", "lanes"),
    (r"grid", "grid"),
    (r"flex", "flex"),
    (r"stacking|z-index|painting-order", "stack"),
    (r"align|baseline", "align"),
    (r"inline", "inline"),
]
FAMILY = {
    "text": "text",
    "border": "border",
    "image": "replaced",
    "svg": "replaced",
    "background": "background",
    "shadow": "shadow",
    "opacity": "opacity",
    "filter": "opacity",
}

# These are individual, manually inspected counterexamples to common automatic assignments.
CHECKS = {
    "css/css-text/hyphens/hyphens-auto-005.html": (
        "hyphens",
        R,
        "The body supplies English and the child requests automatic hyphenation. The saved tree has no language field. Flutter measures one 52px-high box where Chrome wraps regulation into a 152px-high box. A reader contract decision and a downstream dictionary are both needed.",
    ),
    "css/css-text/text-transform/text-transform-tailoring-005.html": (
        "transform",
        R,
        "The Greek test declares lang=el and uppercases text with a tonos. The reader omits that language, and emitted Dart uses a language-neutral uppercase mapping. Boxes pass while the largest text difference falls inside the Greek test element.",
    ),
    "css/CSS2/normal-flow/inlines-009.xht": (
        "replaced",
        E,
        "The valid PNG is recorded as a picture. The last image deliberately points to 404 and supplies alternate text. Chrome gives this e16 box 60 by 42px; the generated placeholder measures 60 by 16px. Its missing asset warning cannot explain the successful image.",
    ),
    "css/css-overflow/overflow-img-scroll-non-replaced.html": (
        "overflow",
        E,
        "The source deliberately uses about:invalid and a long alt string. The empty image source in the record is consistent with failed decoding. The fallback text box and scrollable overflow are the target.",
    ),
    "css/css-sizing/abspos-stretch-indefinite-cb.html": (
        "intrinsic",
        E,
        "The source uses an img without src. The test sizes the out-of-flow box with stretch in an indefinite containing block. No image asset is expected.",
    ),
    "css/css-sizing/abspos-stretch-replaced-percentage-child.html": (
        "intrinsic",
        E,
        "The source supplies an empty img and a percentage child. The containing-block height for a stretching out-of-flow element drives this case. There is no input image to bind.",
    ),
    "css/css-text/white-space/text-wrap-balance-word-spacing-001.html": (
        "space",
        E,
        "The two img elements have no src and are used for their inline boxes. The test balances lines with word spacing. The image warning supplies no evidence of a reader fault.",
    ),
    "css/css-grid/grid-lanes/track-sizing/auto-repeat/row-auto-repeat-025.html": (
        "replaced",
        E,
        "All six images name the same absent relative PNG and give width and height attributes. The baseline measures the broken-image fallback. Geometry on e3 differs. Grid-lanes is inactive in this browser.",
    ),
    "css/css-overflow/text-overflow-010.html": (
        "ellipsis",
        E,
        "The red reference image URL is absent on disk. The static test also requires hiding inline boxes for the ellipsis. The recorded image-binding gap alone cannot attribute the upstream error on the paragraph.",
    ),
    "css/css-box/margin-trim/block-container-block-001.html": (
        "trim",
        E,
        "e3 retains margin-trim:block. Its generated FlexCell still reserves 34px before and 50px after the child. e5 starts at y=184 instead of 100.",
    ),
    "css/css-flexbox/flex-direction-row-vertical.html": (
        "vertical",
        E,
        "e3 retains vertical-lr, but e4's generated FlexLine uses its default horizontal direction. Its third child e7 moves right to x=40 instead of down to y=72.23.",
    ),
    "css/css-text/white-space/pre-wrap-tab-001.html": (
        "tab",
        E,
        "e7 retains pre-wrap and tab-size:8. Its plain Text receives two literal tabs with no CSS tab-stop handling. Chrome wraps to 40px, Flutter occupies 20px. The absolute reference element also has a separate width mismatch.",
    ),
    "css/css-overflow/line-clamp/webkit-line-clamp-007.html": (
        "clamp",
        E,
        "The four-line clamp survives on e2. The generated child Text contains five lines and has no maxLines argument. e2 is 160px high instead of 128px.",
    ),
    "css/css-grid/abspos/grid-abspos-staticpos-align-items-end-large-border-padding.html": (
        "abs",
        E,
        "e2 retains end alignment, asymmetric borders and padding. The generated positioned TrackCell sets left and top to -13. e3 is at (31,31) instead of (44,94), with the correct 50px size.",
    ),
    "css/css-grid/grid-model/grid-floats-no-intrude-001.html": (
        "abs",
        E,
        "The float and grid have the correct 50px horizontal separation. The absolute red e4 appears both as a Positioned child and a lifted 100px FloatSlot. Both in-flow children start 100px too low. Counting this as a float intrusion would direct work to the wrong rule.",
    ),
    "css/css-grid/grid-definition/grid-auto-repeat-aspect-ratio-001.html": (
        "grid",
        L,
        "The repeat count misses the grid minimum derived through its aspect ratio. The later c3gr run passed after Tracks accepted minimum sizes (783f4518) and the emitter supplied the transferred minimum (edd86ea4). Both stages participate.",
    ),
    "css/css-text/word-break/auto-phrase/word-break-auto-phrase-009.html": (
        "text",
        E,
        "The test and the normal-wrap control both measure 150px instead of 198px. Both lower to the same native Text for Japanese glyphs. auto-phrase is absent in lowering, but that omission alone cannot account for the identical error on the control.",
    ),
    "css/css-display/run-in/run-in-basic-001.xht": (
        "text",
        E,
        "Chrome serializes the run-in as display:block. The saved boxes pass, and e2 lowers to bold Text. The largest region is one pixel high. Glyph or border paint remains a candidate; this frame cannot validate run-in layout.",
    ),
}

CSSBOX = {
    "flex": {"FlexLine"},
    "grid": {"Tracks"},
    "float": {"FloatFlow"},
    "space": {"InlineFlow", "LineBox"},
    "text": {"InlineFlow", "LineBox"},
    "break": {"InlineFlow"},
    "spacing": {"InlineFlow", "LineBox"},
    "tab": {"InlineFlow"},
}
TAG = re.compile(
    r"""\b([A-Z][\w.]*)\(|(?P<key>\bkey:\s*Key\('([^']+)'\))|(?P<string>'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*")|(?P<open>\()|(?P<close>\))"""
)


def keyed(code):
    stack, found = [], defaultdict(list)
    for m in TAG.finditer(code):
        if m.group("key") and stack:
            found[m[3]].append(stack[-1])
        elif m[1] or m.group("open"):
            stack.append((m[1] or "", m.start()))
        elif m.group("close") and stack:
            stack.pop()
    return found


def context(text):
    for pattern, key in CONTEXT:
        if re.search(pattern, text, re.I):
            return key
    return "block"


def diagnose(p, source, detail, els, parents, code, keyed_boxes):
    cause = p.get("cause", "") or ""
    ab = " ".join([source.title, source.assertion, *source.help, p["path"]])
    inactive = []
    author_css = " ".join(source.css + source.inline)
    display = {e.get("style", {}).get("display") for e in els.values()}
    for value in ("grid-lanes", "run-in", "masonry"):
        if re.search(r"display\s*:\s*(?:inline-)?" + value + r"\b", author_css, re.I) and not any(
            value in (x or "") for x in display
        ):
            inactive.append(value)
    w = detail["widths"]["800"]
    worst = detail.get("worst", [])
    region = next(iter(w.get("regions", [])), {})
    if p["path"] in CHECKS:
        key, stage, explanation = CHECKS[p["path"]]
        certain = p["path"] in {
            "css/css-box/margin-trim/block-container-block-001.html",
            "css/css-flexbox/flex-direction-row-vertical.html",
            "css/css-text/white-space/pre-wrap-tab-001.html",
            "css/css-overflow/line-clamp/webkit-line-clamp-007.html",
            "css/css-grid/abspos/grid-abspos-staticpos-align-items-end-large-border-padding.html",
            "css/css-grid/grid-model/grid-floats-no-intrude-001.html",
            "css/css-grid/grid-definition/grid-auto-repeat-aspect-ratio-001.html",
            "css/css-text/hyphens/hyphens-auto-005.html",
            "css/css-text/text-transform/text-transform-tailoring-005.html",
            "css/CSS2/normal-flow/inlines-009.xht",
        }
        return key, stage, "hand-traced" if certain else "hand-checked candidate", explanation, inactive
    if (
        not p["pass_boxes"]
        and "/hyphens-auto" in p["path"]
        and "hyphens" in author_css
        and "auto" in author_css
    ):
        return (
            "hyphens",
            R,
            "first missing input",
            "The automatic hyphenation case needs a content language and a dictionary. The frozen page contract omits the language field.",
            inactive,
        )
    gap = cause.startswith("emitter gap:")
    reason = "emitter diagnostic" if gap else "score and lowering candidate"
    if p.get("notInPage"):
        key = context(ab)
        return key, R, "missing record", "Chrome drew an element absent from the saved element tree.", inactive
    if p["pass_boxes"]:
        # A border on an ancestor of a text residual is not evidence that border paint failed.
        key = FAMILY.get(region.get("family"))
        if key is None:
            key = "text" if not region and not p.get("cause") else context(ab)
        if region.get("family") == "border" and "outline" in cause:
            key = "outline"
        if region.get("family") == "text" and "text-decoration" in cause:
            key = "decoration"
        if region.get("family") == "background" and "border-radius" in cause:
            key = "radius"
        if not region:
            reason = "mean-only pixel difference"
    else:
        key = next((key for substring, key in SIGNALS if substring in cause), None)
        if key is None:
            key = context(ab)
            reason = "assertion and box candidate"
    if key == "lanes" and "grid-lanes" in inactive:
        key = "block"
    # Prefer a precise target when the ancestor heuristic merely reported a generic layout.
    if "margin-trim" in ab and not p["pass_boxes"]:
        key = "trim"
    if key == "space" and "pre-wrap-tab" in ab:
        key = "tab"
    stage = RULES[key].stage
    evidence = RULES[key].mechanism
    if key in CSSBOX and not gap:
        node = (
            region.get("id")
            if p["pass_boxes"]
            else next((x["id"] for x in worst if x["tag"] not in ("html", "body")), None)
        )
        node = node or (worst[0]["id"] if worst else None)
        active = set()
        # Include constructors inside wrappers of the affected key and its immediate parent.
        # Stop the slice at the next keyed element. Constructors outside this fragment do not identify its stage.
        for _ in range(2):
            if not node:
                break
            for widget, pos in keyed_boxes.get(node, []):
                fragment = re.split(r"key:\s*Key\('e", code[pos:], maxsplit=2)
                active.update(re.findall(r"\b([A-Z]\w+)\(", "".join(fragment[:2])))
                active.add(widget)
            node = parents.get(node)
        widgets = sorted(active & CSSBOX[key])
        if widgets:
            stage = L
            evidence += " The emitted region uses " + ", ".join(widgets) + "."
        else:
            stage = E
            evidence += " The sampled key and parent do not show the corresponding css_box primitive."
    if p["pass_boxes"]:
        evidence += (
            " The geometry passes. The largest recorded pixel region is "
            + str(region.get("family", "below the region filter"))
            + "."
        )
    if gap:
        evidence += " The frozen emitter reported " + cause.removeprefix("emitter gap: ") + "."
    if key == "image-asset":
        reason = "resource binding candidate"
        evidence += " The original gap is emitted at image lowering; asset normalization and emitter handling meet here."
    return key, stage, reason, evidence, inactive


def intended_section(path, title, assertion):
    """Supply a test-target section for a target whose author linked a bug or a whole spec."""
    if "/grid-lanes/" in path:
        if "/subgrid/" in path:
            return "https://drafts.csswg.org/css-grid-3/#subgrids"
        return (
            "https://drafts.csswg.org/css-grid-3/#track-sizing"
            if "sizing" in path or "auto-repeat" in path
            else "https://drafts.csswg.org/css-grid-3/#grid-lanes-placement"
        )
    if "/subgrid/" in path:
        return RULES["subgrid"].section
    for pattern, key in [
        (r"zindex|paint-order", "stack"),
        (r"text-overflow", "ellipsis"),
        (r"semi-replaced-stretch", "abs"),
        (r"percentage-(?:heights?|sizes?)", "percentage"),
        (r"replaced-element|<img>|checkbox", "replaced"),
        (r"auto.?space|shaping", "spacing"),
        (r"trailing-space|object-replacement|segment-break", "space"),
        (r"(?:min|max)-content|fit-content", "intrinsic"),
    ]:
        if re.search(pattern, path, re.I):
            return RULES[key].section
    return RULES[context(" ".join((title, assertion, path)))].section


def classify_pages():
    static = {p["path"] for p in csv.DictReader((OUT / "scope-dev.csv").open()) if p["scope"] == "static"}
    manifest = load(LANE_DIR / "corpora/wpt.json")
    checkout = Path(manifest["checkout"])
    corrected = {p["path"]: p for p in load(OUT / "report-only-dev.json")}
    reports = OUT / "report-only-validation"
    off = {p["id"]: p for p in load(reports / "off-score/report.json")["pages"]}
    cache, records, groups = {}, [], defaultdict(list)
    for p in load(RUN / "report.json")["pages"]:
        if p["corpus"] != "wpt" or p["split"] != "dev" or p["path"] not in static:
            continue
        mod, id = p["module"], p["id"]
        is_off = p["path"] in corrected
        if is_off:
            assert corrected[p["path"]]["archived"] == corrected[p["path"]]["control"]
            p.update(corrected[p["path"]]["off"])
        groups[mod].append(p)
        joint = p["pass_boxes"] and p["mae"] < 2
        if p["pass"] and joint:
            continue
        if mod not in cache:
            cache[mod] = {q["id"]: q for q in load(RUN / "score" / ("wpt-dev-" + mod) / "report.json")["pages"]}
        detail = off[id] if is_off else cache[mod][id]
        assert detail["mae"] == p["mae"]
        w = detail["widths"]["800"]
        assert w["pixels"]["excluded"] == 0 and w["pixels"]["extra"] == 0
        file = checkout / p["path"]
        source = Source(file.read_text(errors="replace"))
        fixture = (reports / "off" / id if is_off else H2F / "fixtures/v2/wpt" / mod / id) / "page.json"
        pj = load(fixture)
        els, parents = {}, {}

        def walk(e, par=None):
            if not e.get("id"):
                return
            els[e["id"]] = e
            parents[e["id"]] = par
            for child in [*e.get("children", []), *e.get("pseudo", {}).values()]:
                walk(child, e["id"])

        walk(pj["root"])
        dart = OUT / "emitted-dev" / mod / (id + ".dart.gz")
        code = gzip.open(dart, "rt").read()
        bykey = keyed(code)
        key, stage, confidence, evidence, inactive = diagnose(p, source, detail, els, parents, code, bykey)
        rule = RULES[key]
        worst = detail.get("worst", [])
        witness = next((x for x in worst if x["tag"] not in ("html", "body")), worst[0] if worst else {})
        reg = next(iter(w.get("regions", [])), {})
        eid = witness.get("id", reg.get("id"))
        spec = next(
            (
                u
                for u in source.help
                if urlsplit(u).fragment
                and urlsplit(u).hostname
                in {"www.w3.org", "drafts.csswg.org", "html.spec.whatwg.org", "quirks.spec.whatwg.org"}
            ),
            None,
        )
        # Prefer a matching declaration on the witness or its containing boxes.
        # Mark a page-level match separately so a distant ancestor cannot look causal.
        nearby = []
        node = eid
        while node:
            nearby.append(node)
            node = parents.get(node)
        hits = []
        for node in [*nearby, *(n for n in els if n not in nearby)]:
            style = {**els[node].get("text", {}), **els[node].get("style", {})}
            properties = {k: v for k, v in style.items() if isinstance(v, str) and matches(key, k, v)}
            if properties:
                hits.append(
                    dict(
                        id=node,
                        tag=els[node]["tag"],
                        where="box or ancestor" if node in nearby else "elsewhere on page",
                        declarations=properties,
                        widgets=list(dict.fromkeys(k for k, _ in bykey.get(node, []) if k)),
                    )
                )
                if len(hits) == 3:
                    break
        if hits:
            h = hits[0]
            prop, value = next(iter(h["declarations"].items()))
            evidence += f" {h['id']} ({h['where']}) carries {prop}={value}."
            if h["widgets"]:
                evidence += " Its emitted key is on " + ", ".join(h["widgets"]) + "."
        if confidence not in ("hand-traced", "hand-checked candidate") and hits:
            if key == "trim":
                confidence = "saved declaration and omitted lowering"
                evidence += " The frozen margin lowerer has no margin-trim branch."
            elif key == "subgrid" and "grid track subgrid" in (p.get("cause") or ""):
                confidence = "saved declaration and emitter diagnostic"
                evidence += " The frozen track-list parser returns null on the unsupported track token."
        if witness:
            delta = ", ".join(str(round(v, 2)) for v in witness["edges"])
            evidence += f" {witness['id']} ({witness['tag']}) has left, top, right and bottom edge differences [{delta}] px."
        elif reg:
            evidence += f" The region at ({reg['x']}, {reg['y']}) contains {reg['px']} off pixels."
        records.append(
            dict(
                path=p["path"],
                module=mod,
                id=id,
                rule=key,
                fault_rule=rule.name,
                fault_section=rule.section,
                stage=stage,
                confidence=confidence,
                mechanism=evidence,
                combined_fail=not joint,
                pixels_fail=p["mae"] >= 2,
                boxes_fail=not p["pass_boxes"],
                strict_fail=not p["pass"],
                mae=p["mae"],
                pixels_ok=p["pixels_ok"],
                wpt_title=" ".join(source.title.split()),
                wpt_assert=" ".join(source.assertion.split()),
                wpt_links=source.help,
                wpt_section=spec or intended_section(p["path"], source.title, source.assertion),
                section_source="WPT help" if spec else "mapped from test",
                inactive_display=inactive,
                archived_cause=p.get("cause"),
                reference="report script blocked" if is_off else "c3n",
                resource_requests_missing=p.get("notFound", []),
                broken_images=p.get("brokenImages", 0),
                missing=w["missing"]["chrome_only"],
                box_witness=witness,
                pixel_witness=reg,
                matching_declarations=hits,
                widget=[k for k, _ in bykey.get(eid, [])],
                resolved_style=els.get(eid, {}).get("style", {}),
                resolved_text=els.get(eid, {}).get("text", {}),
                lowered=str(dart.relative_to(OUT)),
            )
        )
    latest = {}
    for name in ("c3cvw4", "c3gr", "c3clw", "c3ofw"):
        for page in load(LANE_DIR / "runs" / name / "report.json")["pages"]:
            if page["corpus"] == "wpt" and page["split"] == "dev" and page["path"] in static:
                latest[page["path"]] = dict(
                    run=name,
                    both=page["pass_boxes"] and page["mae"] < 2,
                    boxes=page["pass_boxes"],
                    mae=page["mae"],
                )
    for p in records:
        p["later_check"] = latest.get(p["path"])
    out = []
    archive = {x["module"]: x for x in load(OUT / "baseline-dev.json")}
    for mod, rows in list(sorted(groups.items())) + [("ALL", sum(groups.values(), []))]:
        out.append(
            {**archive[mod], **summarize(rows), "reporters_redrawn": sum(p["path"] in corrected for p in rows)}
        )
    save(OUT / "baseline-dev-script-off.json", out)
    save(OUT / "failures-dev.json", records)
    return records


def rank(records):
    inventory = load(OUT / "css-usage.json")
    rows = []
    for key, count in Counter(p["rule"] for p in records).items():
        rule = RULES[key]
        group = [p for p in records if p["rule"] == key]
        failures = sum(p["combined_fail"] for p in group)
        row = dict(
            rule=key,
            name=rule.name,
            section=rule.section,
            failed=failures,
            boxes_fail=sum(p["boxes_fail"] for p in group),
            pixel_fail=sum(p["pixels_fail"] for p in group),
            strict_only=count - failures,
            later_pass=sum(
                bool(p["combined_fail"] and p["later_check"] and p["later_check"]["both"]) for p in group
            ),
            resolver=sum(p["combined_fail"] and p["stage"] == R for p in group),
            emitter=sum(p["combined_fail"] and p["stage"] == E for p in group),
            css_box=sum(p["combined_fail"] and p["stage"] == L for p in group),
        )
        fractions = []
        for src, inv in inventory.items():
            mask = decl = 0
            for pair in inv["pairs"]:
                if matches(key, pair["prop"], pair["value"]):
                    mask |= int(pair["pages"], 16)
                    decl += pair["declarations"]
            row[src + "_pages"] = mask.bit_count()
            row[src + "_declarations"] = decl
            fractions.append(mask.bit_count() / len(inv["pages"]))
        weight = sum(fractions) / 2
        row.update(prevalence=round(weight, 6), priority=round(failures * (1 + weight), 4))
        rows.append(row)
    rows.sort(key=lambda p: (-p["priority"], -p["failed"], p["rule"]))
    csv_out(OUT / "targets.csv", rows)
    # Sections link back to the WPT assertion. Order by the affected population
    # weighted by the same declaration-based diagnostic exposure on each page.
    exposure = {r["rule"]: r["prevalence"] for r in rows}
    sections = {}
    for p in records:
        section = p["wpt_section"].replace("http://", "https://")
        key = (section, p["rule"])
        stats = sections.setdefault(
            key,
            dict(
                section=section,
                rule=p["rule"],
                target=RULES[p["rule"]].name,
                combined_failed=0,
                strict_only=0,
                exposure=exposure[p["rule"]],
                weighted=0,
            ),
        )
        if p["combined_fail"]:
            stats["combined_failed"] += 1
            stats["weighted"] = round(stats["combined_failed"] * (1 + stats["exposure"]), 4)
        else:
            stats["strict_only"] += 1
    csv_out(
        OUT / "section-targets.csv",
        sorted(sections.values(), key=lambda r: (-r["weighted"], r["section"], r["rule"])),
    )
    return rows


if __name__ == "__main__":
    rows = classify_pages()
    targets = rank(rows)
    print(
        len(rows),
        "attributed;",
        sum(p["combined_fail"] for p in rows),
        "joint failures;",
        len(targets),
        "rule families",
    )
