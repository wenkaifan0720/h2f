"""Re-emit the failing development pages, retaining the actual lowered constructors for attribution."""

import csv
import subprocess
from baseline import H2F, OUT, RUN, Path, load, save
from verify_reports import CODE, LOCAL, SDK


def main():
    static = {p["path"] for p in csv.DictReader((OUT / "scope-dev.csv").open()) if p["scope"] == "static"}
    off = {p["path"]: p["off"] for p in load(OUT / "report-only-dev.json")}
    entries = []
    for p in load(RUN / "report.json")["pages"]:
        if p["corpus"] != "wpt" or p["split"] != "dev" or p["path"] not in static:
            continue
        score = off.get(p["path"], p)
        if score["pass"] and score["mae"] < 2:
            continue
        fixture = (
            LOCAL / "off" / p["id"] if p["path"] in off else H2F / "fixtures/v2/wpt" / p["module"] / p["id"]
        ) / "page.json"
        entries.append(dict(module=p["module"], id=p["id"], fixture=str(fixture)))
    save(OUT / "lower-dev.json", entries)
    subprocess.run(
        [
            SDK / "dart",
            "--packages=" + str(CODE / "h2f/conformance/.dart_tool/package_config.json"),
            Path(__file__).with_name("lowering.dart"),
            OUT / "lower-dev.json",
            OUT / "emitted-dev",
        ],
        check=True,
    )


if __name__ == "__main__":
    main()
