"""Check the published tables against the frozen scorecard, then write the report."""

import csv
import hashlib
import subprocess
from collections import Counter
from baseline import OUT, LANE_DIR, RUN, Path, csv_out, load, save

GAPS = [
    ("Box alignment", "css/css-align", "Self, content, baseline and overflow alignment"),
    ("Tables", "css/css-tables", "Track sizing, spans, captions and collapsed borders"),
    ("Inline layout", "css/css-inline", "Line boxes, baselines and inline alignment"),
    ("CSS2 tables", "css/CSS2/tables", "Anonymous table boxes and table layout"),
    ("CSS2 floats", "css/CSS2/floats", "Float placement and interaction with following content"),
    ("CSS2 floats and clearance", "css/CSS2/floats-clear", "Clearance and float avoidance"),
    ("Writing modes", "css/css-writing-modes", "Inline and block axes, direction and orthogonal flow"),
    ("Containment", "css/css-contain", "Size, layout and paint containment"),
    ("Multiple columns", "css/css-multicol", "Column sizing, balancing and fragmentation"),
]


def table(headers, rows):
    return "\n".join("| " + " | ".join(map(str, r)) + " |" for r in [headers, ["---"] * len(headers), *rows])


def checks(dev, held, failures, targets):
    manifest = load(LANE_DIR / "corpora/wpt.json")
    scope = list(csv.DictReader((OUT / "scope-dev.csv").open()))
    development = {x["path"] for x in manifest["tests"] if x["split"] == "dev"}
    static = {x["path"] for x in scope if x["scope"] == "static"}
    assert development == {x["path"] for x in scope} and len(scope) == len(development)
    legacy = {
        p["path"]: p for p in load(RUN / "report.json")["pages"] if p["corpus"] == "wpt" and p["split"] == "dev"
    }
    refresh = load(OUT / "report-only-dev.json")
    assert all(p["control"] == p["archived"] for p in refresh)
    for p in refresh:
        legacy[p["path"]].update(p["off"])
    expected = {f for f in static if not legacy[f]["pass"] or legacy[f]["mae"] >= 2}
    assert {p["path"] for p in failures} == expected and len(expected) == len(failures)
    assert not list(OUT.glob(".private-ref-*"))
    for split, rows in [("dev", dev), ("heldout", held)]:
        total = rows[-1]
        assert total["module"] == "ALL" and len(rows) == 10
        for f in (
            "static",
            "total",
            "scored",
            "boxes",
            "pixel_pass",
            "both",
            "archived_pass",
            "script_dependent",
        ):
            assert total[f] == sum(r[f] for r in rows[:-1])
        assert total["total"] == sum(p["split"] == split for p in manifest["tests"])
        assert all(
            r["scored"] == r["static"] and r["static"] + r["script_dependent"] == r["total"] for r in rows
        )
    # Held-out reports have a fixed, aggregate-only schema.
    assert all(set(row) == set(dev[-1]) for row in held)
    sections = list(csv.DictReader((OUT / "section-targets.csv").open()))
    joint = sum(p["combined_fail"] for p in failures)
    assert sum(int(t["failed"]) for t in targets) == joint == sum(int(t["combined_failed"]) for t in sections)
    for t in targets:
        assert int(t["failed"]) == sum(int(t[k]) for k in ("resolver", "emitter", "css_box"))
    for p in failures:
        assert (
            p["stage"]
            and p["mechanism"]
            and p["rule"]
            and "#" in p["fault_section"]
            and "#" in p["wpt_section"]
        )
        assert (OUT / p["lowered"]).is_file()
    metrics = dict(
        selected=len(manifest["tests"]),
        static_development=len(static),
        static_heldout=held[-1]["static"],
        development_joint_fail=joint,
        development_strict_only=len(failures) - joint,
        development_rows=len(failures),
        rules=len(targets),
        section_rule_pairs=len(sections),
        matched_reporter_controls=len(refresh),
        private_directories_remaining=0,
        source_run_sha256=hashlib.sha256((RUN / "report.json").read_bytes()).hexdigest(),
        manifest_sha256=hashlib.sha256((LANE_DIR / "corpora/wpt.json").read_bytes()).hexdigest(),
    )
    print("Verified", metrics)
    return metrics


def main():
    dev = load(OUT / "baseline-dev-script-off.json")
    held = load(OUT / "baseline-heldout-script-off.json")
    failures = load(OUT / "failures-dev.json")
    targets = list(csv.DictReader((OUT / "targets.csv").open()))
    usage = load(OUT / "css-usage.json")
    metrics = checks(dev, held, failures, targets)
    save(OUT / "verification.json", metrics)
    csv_out(
        OUT / "failures-dev.csv",
        [
            {
                k: p[k]
                for k in (
                    "path",
                    "module",
                    "wpt_section",
                    "wpt_title",
                    "fault_rule",
                    "fault_section",
                    "stage",
                    "confidence",
                    "mechanism",
                    "combined_fail",
                    "boxes_fail",
                    "pixels_fail",
                    "strict_fail",
                    "mae",
                    "pixels_ok",
                    "lowered",
                )
            }
            for p in failures
        ],
    )
    a, b = dev[-1], held[-1]
    out = [
        "# Static WPT layout baseline",
        f"At 800 × 600, {a['both']:,} of {a['static']:,} static development pages ({100 * a['both'] / a['static']:.1f}%) pass both the box check and the owner’s pixel threshold. On held-out pages the result is {b['both']:,} of {b['static']:,} ({100 * b['both'] / b['static']:.1f}%). The first two development targets are white-space processing and absolute positioning. They account for {int(targets[0]['failed']) + int(targets[1]['failed'])} distinct joint failures.",
        "The starting point is c3n, the latest single run in lane I’s runs directory that includes all 7,197 WPT layout entries and pixel scores. Its Chrome-backed resolver precedes the new source reader. This measures the frozen pipeline against Chrome at the recorded viewport. The comparison uses each WPT source’s Chrome frame as its reference. WPT match-file conformance and the new source reader require separate validation.",
        "## Baseline",
        "All counts use static pages. **Boxes** requires every Chrome element scored by the guard to have all four edges within 2 CSS px. **Pixels** counts screenshots with RGB mean absolute error below 2 on the 0–255 scale. **Both** is the intersection and **strict** reproduces the older guard’s box-plus-pixel-region pass. **Pixels OK** is the historical per-page pixel-match fraction, averaged within the module. Pixel threshold and box scores are independent. The archived frames have matching dimensions, zero hook exclusions and no values rounded to exactly 2.0000.",
        "### Development",
    ]

    def baseline(rows):
        return table(
            [
                "Module",
                "Selected",
                "Script-dependent",
                "Static",
                "Both",
                "Boxes",
                "Pixels",
                "Strict",
                "Mean MAE",
                "Pixels OK",
            ],
            [
                [
                    r["module"],
                    r["total"],
                    r["script_dependent"],
                    r["static"],
                    r["both"],
                    r["boxes"],
                    r["pixel_pass"],
                    r["archived_pass"],
                    f"{r['mean_mae']:.3f}",
                    f"{r['mean_pixels_ok']:.4f}",
                ]
                for r in rows
            ],
        )

    out += [
        baseline(dev),
        "### Held-out",
        baseline(held),
        "## Static scope",
        "The manifest divides the pinned WPT revision by the first hex digit of SHA-1 over the corpus name and path. The unit is the manifest URL without query variants. The classifier reads executable scripts, capture-time event handlers and local script helpers. A script that builds nodes, changes styles, sets scroll or selection, or paints the captured state makes that test script-dependent. A forced layout read, an empty script, a query-only helper at the bare URL, and code that only reports a measurement retain the underlying static layout.",
        "For an unresolved script, headless Chromium compares two fresh contexts with author scripts enabled and disabled. It compares rendered layout bounds and screenshot bytes at the reference size, retaining the classification. In development, 3,321 pages had no active code at that URL, three forced a layout read and eleven only wrote a result. The 301 scripted setup cases are outside the baseline. The development decisions and the reason for each appear in [scope-dev.csv](scope-dev.csv).",
        "Reporting text can change the reference screenshot even when the tested layout is static. Both splits use new author-script-blocked references and Flutter redraws for their reporting-only pages. In development, all eleven unmodified controls reproduced the frozen box pass, strict pass, mean error and pixel-match fraction. Removing the diagnostic output changed two joint failures to passes. The equivalent held-out correction ran privately and retained module totals. The two raw baseline files preserve the historical figures before correction. [Development controls](report-only-dev.json)",
        "## Development failures",
        f"Every one of the {metrics['development_joint_fail']:,} joint failures has a row. The ledger also includes {metrics['development_strict_only']} pages that meet both current checks and fail the older region test. Four joint failures pass the historical guard. Each row records the WPT title and spec section, the suspected failing rule and stage, an observed box or painted region when the scorer supplies one, the saved declaration and the emitted Dart. A single primary assignment keeps the totals additive. [Readable ledger](failures-dev.csv) · [Full evidence](failures-dev.json)",
        "The attribution starts at the archived cause, then checks the WPT assertion and the constructors emitted for this page. An emitter diagnostic identifies a real unsupported path somewhere on the page. A candidate identifies the first stage to investigate. A widget in the same region, a wrong parent box, or a border next to a text residual can have several explanations. Only the hand-traced entries establish the identified mechanism or a specific missing prerequisite. The worklist counts affected pages. Measuring the gain from a fix requires rerendering them.",
    ]
    by_conf = Counter(p["confidence"] for p in failures)
    out += [table(["Evidence", "All development ledger rows"], sorted(by_conf.items(), key=lambda t: -t[1]))]
    out += [
        "### Checks against the source, saved record and emitted Dart",
        table(
            ["Development test", "What the check showed"],
            [
                [
                    "css-box/margin-trim/block-container-block-001",
                    "The saved container has margin-trim:block. The emitter still reserves 34 px before the child and 50 px after it. The next box starts at y=184 in Flutter and y=100 in Chrome.",
                ],
                [
                    "css-flexbox/flex-direction-row-vertical",
                    "The reader preserves vertical-lr. The generated row uses a horizontal FlexLine, moving the third child right. Chrome moves it down.",
                ],
                [
                    "css-text/white-space/pre-wrap-tab-001",
                    "Two literal tabs reach plain Text. Chrome fits two 20 px lines in 320 px. Flutter fits one line. The ref element also has a separate absolute-width error.",
                ],
                [
                    "css-text/hyphens/hyphens-auto-005",
                    "The body specifies English. The saved tree omits the content language. The word regulation stays on one line in Flutter, producing a 52 px box against 152 px in Chrome. Automatic hyphenation also needs a downstream dictionary.",
                ],
                [
                    "css-grid/grid-model/grid-floats-no-intrude-001",
                    "The float and grid have the correct 50 px horizontal separation. The absolute red box also occupies a lifted 100 px slot in FloatFlow. Both in-flow children move 100 px down.",
                ],
                [
                    "css-grid/abspos/grid-abspos-staticpos-align-items-end-large-border-padding",
                    "The emitter supplies top and left of −13 to a positioned TrackCell. Both renderers produce a 50 px square. Its origin is (31,31) in Flutter and (44,94) in Chrome.",
                ],
                [
                    "css-overflow/line-clamp/webkit-line-clamp-007",
                    "The parent keeps the four-line clamp in the record. The child Text receives five lines and no maxLines. It occupies 160 px instead of 128 px.",
                ],
                [
                    "css-grid/grid-definition/grid-auto-repeat-aspect-ratio-001",
                    "The wrong repeat count yields 60 × 60 where Chrome has 100 × 100. The later c3gr fixture passes after 783f4518 adds grid minimums to Tracks and edd86ea4 supplies the transferred minimum.",
                ],
                [
                    "CSS2/normal-flow/inlines-009",
                    "The valid image resolves to a picture. A different image deliberately returns 404 and has alt text. Its Flutter fallback measures 60 × 16 where Chrome measures 60 × 42.",
                ],
                [
                    "css-display/run-in/run-in-basic-001",
                    "Chrome records the declared run-in as a block. All boxes pass. A one-pixel-high residual is labeled text in the old score. This reference cannot establish run-in behavior.",
                ],
            ],
        ),
        "The emitted source and scored geometry are available for all rows. A page with an unavailable asset can test browser fallback behavior. For example, two empty img elements on the balanced-word-spacing test need no decoded file. The ledger keeps failed resource requests and broken-image counts so they can be checked against the intended case.",
        "## Ranked targets",
        "The weight is the fraction of screens with at least one matching property and value, averaged equally across the two source collections. Priority is affected joint-failure pages × (1 + weight). A rule absent from both collections keeps its WPT count. A rule specified in every screen of both collections has double that count. Each screen votes once per rule. Counts for the two collections and raw declaration hits are in [targets.csv](targets.csv). The [section-level table](section-targets.csv) breaks the same counts and weights down by the WPT test’s spec section and the diagnosed rule.",
        f"The CSS census covers {len(usage['pilot']['pages']):,} AI screens ({usage['pilot']['declarationCount']:,} declarations) and {len(usage['catalog']['pages']):,} catalog screens ({usage['catalog']['declarationCount']:,} declarations). The AI sample includes site pages and built concept screens. Source templates, overview galleries and known general-heldout URLs are excluded. The catalog uses the source screens under ios, excluding its held-out manifest. Each page contributes inline, embedded and locally linked CSS, including imported sheets once per page. All local links resolved. The 644 external Google Fonts links were skipped. [Property/value inventory and denominators](css-usage.json)",
        "The frequency measures authored declarations available on a screen. A shared stylesheet makes a declaration available on each screen linking it, even where its selector never matches. Inherited defaults, variable expansion and implicit table, inline or image behavior from HTML can therefore have very different runtime prevalence. Values such as vertical writing and subgrid had zero measured explicit use and still account for substantial WPT coverage.",
        table(
            [
                "Rule and spec section",
                "Joint failures",
                "AI screens",
                "Catalog screens",
                "Reader / emitter / css_box",
                "Priority",
            ],
            [
                [
                    f"[{t['name']}]({t['section']})",
                    t["failed"],
                    t["pilot_pages"],
                    t["catalog_pages"],
                    f"{t['resolver']} / {t['emitter']} / {t['css_box']}",
                    f"{float(t['priority']):.1f}",
                ]
                for t in targets
                if int(t["failed"])
            ],
        ),
        "Two frozen failures already pass a later, smaller development run. The grid auto-repeat case above passes c3gr. The contents-only root background drops from MAE 194.6806 to 0.0418 in c3cvw4 with all boxes passing. They remain in the frozen totals and carry the later result in their ledger entry. The isolated patch runs supply no equivalent full-corpus baseline.",
        "## Out of Flutter’s reach",
        "No static failure in this study establishes that Flutter cannot draw or lay out the target. Authoring a custom RenderBox permits a new layout protocol within its parent’s constraints, and a CustomPainter can draw the result. The implementation omissions above, absent source assets, and small renderer-specific glyph differences remain separate from any claim of impossibility. [Flutter RenderBox](https://api.flutter.dev/flutter/rendering/RenderBox-class.html) · [Flutter CustomPainter](https://api.flutter.dev/flutter/rendering/CustomPainter-class.html)",
        "The saved reference itself sometimes falls back. Among the joint failures, 119 pages declare grid-lanes and 43 declare run-in without that display value appearing anywhere in the saved display styles. These are coverage limitations on the asserted feature in this capture. The actual Chrome fallback frame still contributes to the static baseline. The ledger flags those declarations.",
        "## Layout modules missing from the checkout",
        "All nine directory paths below exist at the pinned Git revision and are absent from the sparse working directory. The file totals include references, resources and harness tests. They are an inventory of tracked files. Eligibility and split counts would require applying the selection rules after adding a path.",
    ]
    manifest = load(LANE_DIR / "corpora/wpt.json")
    root = Path(manifest["checkout"])
    sparse = []
    for mod, path, coverage in GAPS:
        files = subprocess.check_output(
            ["git", "-C", root, "ls-tree", "-r", "--name-only", "HEAD", path]
        ).splitlines()
        assert files and not (root / path).exists()
        sparse.append(dict(module=mod, path=path, tracked=len(files), coverage=coverage))
    save(OUT / "missing-modules.json", sparse)
    out += [
        table(
            ["Module", "WPT path", "Tracked files", "Coverage"],
            [[r["module"], r["path"], r["tracked"], r["coverage"]] for r in sparse],
        ),
        "The sparse checkout was left as found.",
        "## Reproduction",
        "Run these commands in the helper worktree. The historical scorer and reference inputs are read-only. The reference control extracts validation code to the helper’s SSD directory, uses Chrome and Flutter 3.47, and releases its temporary files. The held-out correction discards its temporary directory before emitting the aggregate result. Before a render run, check the M1 disk and memory requirements.",
        """```sh
export PLAYWRIGHT_ROOT=$PWD/resolver/package.json
export POSTCSS_ROOT=$PWD/reader/package.json
df -h /
memory_pressure
python3 h2f/conformance/layout_target/baseline.py dev
python3 h2f/conformance/layout_target/baseline.py heldout
node h2f/conformance/layout_target/usage.mjs
python3 h2f/conformance/layout_target/verify_reports.py
python3 h2f/conformance/layout_target/private_report_baseline.py
python3 h2f/conformance/layout_target/lowering.py
python3 h2f/conformance/layout_target/attribute.py
python3 h2f/conformance/layout_target/report.py
```""",
        f"WPT revision is `{manifest['commit']}`. Input scorecard is `I/runs/c3n/report.json`. File hashes and the exact coverage checks are in [verification.json](verification.json). The helper code lives under h2f/conformance/layout_target.",
    ]
    (OUT / "report.md").write_text("\n\n".join(out) + "\n")


if __name__ == "__main__":
    main()
