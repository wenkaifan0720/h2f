"""Read the frozen c3n scorecard. Run heldout mode unattended.
The heldout mode writes aggregate numbers only. Never load a heldout fixture.
"""

import argparse
import csv
import hashlib
import subprocess
import os
import json
import re
from collections import defaultdict
from html.parser import HTMLParser
from pathlib import Path

SSD = Path(os.environ.get("H2F_SCRATCH", "scratch"))
H2F = SSD / "h2f"
LANE_DIR = H2F / "I"
OUT = H2F / "helpers/I-b"
RUN = LANE_DIR / "runs/c3n"


def load(path):
    return json.loads(path.read_bytes())


def save(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def csv_out(path, rows):
    with path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=rows[0])
        writer.writeheader()
        writer.writerows(rows)


class Source(HTMLParser):
    """Collect author scripts, CSS and WPT's own description and spec references."""

    def __init__(self, markup):
        super().__init__(convert_charrefs=True)
        self.scripts, self.handlers, self.css, self.inline, self.sheets = [], [], [], [], []
        self.help, self.title, self.assertion, self.base = [], "", "", ""
        self.open_text = ""
        self.template = 0
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        if tag == "template":
            self.template += 1
        if self.template:
            return
        a = {k: v or "" for k, v in attrs}
        if tag == "script":
            kind = a.get("type", "").lower().split(";")[0].strip()
            if not kind or kind == "module" or re.search(r"(java|ecma)script", kind):
                self.scripts.append([a.get("src", a.get("href", a.get("xlink:href", ""))), ""])
                self.open_text = "script"
        elif tag == "style":
            self.css.append("")
            self.open_text = "style"
        elif tag == "title":
            self.open_text = "title"
        elif tag == "link" and "href" in a:
            rel = a.get("rel", "").lower().split()
            if "help" in rel:
                self.help.append(a["href"])
            if "stylesheet" in rel:
                self.sheets.append(a["href"])
        elif tag == "meta" and a.get("name", "").lower() == "assert":
            self.assertion = a.get("content", "")
        elif tag == "base" and not self.base:
            self.base = a.get("href", "")
        if "style" in a:
            self.inline.append(a["style"])
        self.handlers.extend((k, v) for k, v in attrs if k.startswith("on") and v)

    def handle_endtag(self, tag):
        if tag == "template" and self.template:
            self.template -= 1
        if tag == self.open_text:
            self.open_text = ""

    def handle_data(self, data):
        if self.open_text == "script":
            self.scripts[-1][1] += data
        elif self.open_text == "style":
            self.css[-1] += data
        elif self.open_text == "title":
            self.title += data


# These two WPT support files have no effect on the manifest's query-free URLs.
VARIANTS = {
    "css/css-text/text-spacing-trim/support/variant-class.js",
    "css/css-text/text-spacing-trim/support/variant-feature.js",
}

MUTATIONS = [
    (
        "changes presentation or an attribute",
        r"\.(?:style\b|classList\b|className\s*=|setAttribute\w*\(|removeAttribute\w*\(|src\s*=|width\s*=|height\s*=|id\s*=|hidden\s*=|dir\s*=|lang\s*=|sheet\.insertRule)",
    ),
    (
        "changes the document or its text",
        r"\.(?:appendChild|removeChild|insertBefore|createElement\w*|attachShadow|remove|append|prepend|replaceChild|insertData|deleteData|replaceData|write(?:ln)?)\s*\(|\.(?:innerHTML|textContent|innerText|nodeValue)\s*\+?=",
    ),
    (
        "sets scroll, selection or focus",
        r"\.(?:scroll(?:Top|Left)\s*=|scroll(?:To|By|IntoView)?\(|focus\(|select\(|setBaseAndExtent\(|selectAllChildren\()|\bscrollTo\(",
    ),
    (
        "changes CSS rules or stylesheets",
        r"\.(?:insertRule|deleteRule|replaceSync|setProperty|removeProperty|addRule|removeRule)\s*\(|\.adoptedStyleSheets\s*=",
    ),
    (
        "changes the document or its text",
        r"\.(?:after|before|replaceWith|replaceChildren|insertAdjacent(?:HTML|Element|Text)|appendData|splitText|replaceWholeText|toggleAttribute|normalize)\s*\(|\.(?:data|value|checked|open|outerHTML|wholeText|srcObject|selectedIndex)\s*=(?!=)",
    ),
    (
        "changes text selection or find highlighting",
        r"\.(?:execCommand|selectNodeContents|removeAllRanges|setPosition|setBaseAndExtent|find|setCustomValidity)\s*\(",
    ),
    (
        "changes form or media appearance",
        r"\.(?:size|rows|cols|disabled|selected|type|multiple|scrollX|scrollY|currentTime|autofocus|indeterminate|text|innerHTML|textContent|innerText|data)\s*(?:[+-]=|=(?!=))",
    ),
    (
        "changes stylesheet or drawing state",
        r"\.(?:attributeStyleMap|styleSheet|baseVal|classList|highlights|fonts)\.(?:set|add|remove|delete|clear|appendItem)|\.(?:execCommand|insertRow|insertCell|createTHead|createTBody|showPicker|setStart|setEnd|startViewTransition)\s*\(",
    ),
    (
        "changes visual state",
        r"\.(?:show|blur|click|togglePopover|setSelectionRange|addRange|collapseToEnd|extend|play|pause|setAttributeNS)\s*\(|\.location\.hash\s*=|\.designMode\s*=",
    ),
    ("paints or samples motion", r"\.(?:animate\(|getContext\(|setCurrentTime\(|showModal\(|showPopover\()"),
]


def classify(source, path, checkout):
    chunks = []
    # Pointer/keyboard-only interaction does not run before the base screenshot.
    for event, code in source.handlers:
        if re.match(r"on(load|resize|error|pageshow|focus|scroll|toggle|animation|transition)", event):
            chunks.append(code)
    for src, body in source.scripts:
        if src:
            p = (checkout if src.startswith("/") else path.parent) / src.lstrip("/")
            if p.is_relative_to(checkout) and p.relative_to(checkout).as_posix() in VARIANTS:
                continue
            if not p.is_file() or not p.resolve().is_relative_to(checkout.resolve()):
                return "review", "unresolved external script"
            chunks.append(p.read_text(errors="replace"))
        else:
            chunks.append(body)
    code = re.sub(r"/\*.*?\*/|(?m:^\s*//[^\n]*)|<!\[CDATA\[|\]\]>", "", "\n".join(chunks), flags=re.S).strip()
    if not code.strip("; \r\n\t"):
        return "static", "no active script at this URL"
    if re.fullmatch(
        r"(?:\s*document\.(?:body|documentElement)\.offset(?:Width|Height|Left|Top)\s*;?\s*)+", code
    ):
        return "static", "forced layout read only"
    # Remove only the writes into the diagnostic output; other writes still count.
    reports = code
    if "Unexpected getComputedStyle" in code and "expectedResults" in code:
        reports = re.sub(
            r"(?:document\.body|report)\.appendChild\(document\.(?:createTextNode\(err\)|createElement\(['\"]br['\"]\))\);?",
            "",
            reports,
        )
    if 'getElementById("log").innerHTML +=' in code and "getComputedStyle" in code:
        reports = re.sub(r"""document\.getElementById\("log"\)\.innerHTML\s*\+=.*?;""", "", reports, flags=re.S)
    for reason, pattern in MUTATIONS:
        if re.search(pattern, reports):
            return "script-dependent", reason
    if re.fullmatch(r"(?:\s*(?:window\.)?console\.(?:log|info|warn|assert|error)\([^;]*?\)\s*;?)+\s*", reports):
        return "static", "console report only"
    # A sequence of geometry reads, including a local variable holding an element.
    read = r"(?:var |let |const )?\w+\s*=\s*(?:document\.(?:getElementById|querySelector)\([^;]+?\)|document\.(?:body|documentElement))"
    geometry = r"(?:void\s+)?[\w.]+\.(?:offset(?:Width|Height|Left|Top)|client(?:Width|Height)|scroll(?:Width|Height)|getBoundingClientRect\(\))"
    if re.fullmatch(rf"(?:(?:{read}|{geometry})\s*;?\s*)+", reports):
        return "static", "read-only geometry probe"
    if reports != code:
        return "static", "only writes a result about the existing layout"
    return "review", "no classified side effect"


def summarize(rows):
    scored = [p for p in rows if p.get("mae") is not None]
    return dict(
        static=len(rows),
        scored=len(scored),
        boxes=sum(p["pass_boxes"] for p in scored),
        pixel_pass=sum(p["mae"] < 2 for p in scored),
        both=sum(p["pass_boxes"] and p["mae"] < 2 for p in scored),
        archived_pass=sum(p["pass"] for p in scored),
        mean_mae=sum(p["mae"] for p in scored) / len(scored) if scored else None,
        mean_pixels_ok=sum(p["pixels_ok"] for p in scored) / len(scored) if scored else None,
    )


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("split", choices=["dev", "heldout"])
    cli.add_argument("--out", type=Path, default=OUT)
    args = cli.parse_args()
    manifest = load(LANE_DIR / "corpora/wpt.json")
    checkout = Path(manifest["checkout"])
    selected = [p for p in manifest["tests"] if p["split"] == args.split]
    scores = {
        p["path"]: p
        for p in load(RUN / "report.json")["pages"]
        if p["corpus"] == "wpt" and p["split"] == args.split
    }
    assert len(selected) == len(scores)
    grouped, decisions = defaultdict(list), []
    unknown = []
    for row in selected:
        path = row["path"]
        assert (int(hashlib.sha1(("wpt:" + path).encode()).hexdigest()[0], 16) < 8) == (args.split == "dev")
        file = checkout / path
        source = Source(file.read_text(errors="replace"))
        scope, reason = classify(source, file, checkout)
        if scope == "review":
            check = Path(__file__).with_name("script_effect.mjs")
            env = os.environ.copy()
            tmp = args.out / "blind-tmp"
            tmp.mkdir(parents=True, exist_ok=True)
            env["TMPDIR"] = str(tmp)
            probe = subprocess.run(
                ["node", str(check)],
                input=json.dumps({"root": str(checkout), "relative": path}),
                text=True,
                capture_output=True,
                env=env,
            )
            scope = probe.stdout.strip()
            if probe.returncode or scope not in ("static", "script-dependent"):
                unknown.append(path)
            else:
                reason = "blind scripts-on/off boxes and pixels"
                print("unclassified script settled by blind rendering:", scope)
        if scope == "static":
            grouped[row["module"]].append(scores[path])
        decisions.append(dict(path=path, module=row["module"], scope=scope, reason=reason))
    if unknown:
        raise SystemExit(
            f"{len(unknown)} unclassified: "
            + (str(unknown) if args.split == "dev" else "blind rendering did not complete")
        )
    args.out.mkdir(parents=True, exist_ok=True)
    stats = []
    for module in sorted({t["module"] for t in selected}):
        all_count = sum(t["module"] == module for t in selected)
        stats.append(
            dict(
                module=module,
                total=all_count,
                script_dependent=all_count - len(grouped[module]),
                **summarize(grouped[module]),
            )
        )
    all_static = sum(grouped.values(), [])
    stats.append(
        dict(
            module="ALL",
            total=len(selected),
            script_dependent=len(selected) - len(all_static),
            **summarize(all_static),
        )
    )
    if args.split == "dev":
        csv_out(args.out / "scope-dev.csv", decisions)
    save(args.out / ("baseline-" + args.split + ".json"), stats)
    print(args.split, stats[-1])


if __name__ == "__main__":
    main()
