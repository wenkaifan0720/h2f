"""Run the reserved reference correction unattended. Persist module totals only."""

import os
import subprocess
import sys
import tempfile

from baseline import LANE_DIR, OUT, RUN, Path, Source, classify, load, save, summarize
import verify_reports


def private(cwd):
    verify_reports.LOCAL = cwd
    verify_reports.CODE = cwd / "code"
    manifest = load(LANE_DIR / "corpora/wpt.json")
    root = Path(manifest["checkout"])
    # Frozen aggregate is the result of the authorized blind classification. Apply
    # only the deltas for reporters, so no other held-out page needs rendering.
    totals = load(OUT / "baseline-heldout.json")
    original = {
        p["path"]: p
        for p in load(RUN / "report.json")["pages"]
        if p["split"] == "heldout" and p["corpus"] == "wpt"
    }
    reporters = []
    for t in manifest["tests"]:
        if t["split"] != "heldout" or not t.get("scripted"):
            continue
        f = root / t["path"]
        if (
            classify(Source(f.read_text(errors="replace")), f, root)[1]
            == "only writes a result about the existing layout"
        ):
            reporters.append(t)
    if len({r["id"] for r in reporters}) != len(reporters):
        raise ValueError("Ambiguous fixture ids")
    replacement = verify_reports.main(reporters, private=True) if reporters else {}
    for group in totals:
        subset = [t for t in reporters if group["module"] in ("ALL", t["module"])]
        group["reporters_redrawn"] = len(subset)
        if not subset:
            continue
        before = summarize([original[t["path"]] for t in subset])
        after = summarize([replacement[t["id"]] for t in subset])
        assert before["scored"] == after["scored"] == len(subset)
        for key in ("boxes", "pixel_pass", "both", "archived_pass"):
            group[key] += after[key] - before[key]
        for key in ("mean_mae", "mean_pixels_ok"):
            group[key] += (after[key] - before[key]) * len(subset) / group["scored"]
    save(OUT / "baseline-heldout-script-off.json", totals)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--private-child":
        private(Path(sys.argv[2]))
    else:
        # TemporaryDirectory is owner-only. Chrome/Flutter output, including any
        # exception carrying a source path, stays inside the child and is discarded.
        with tempfile.TemporaryDirectory(prefix=".private-ref-", dir=OUT) as tmp:
            result = subprocess.run(
                [sys.executable, __file__, "--private-child", tmp],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                env={**os.environ, "TMPDIR": tmp},
            )
        if result.returncode:
            raise SystemExit("Private reference correction failed. No per-page output retained.")
        print("Script-off held-out module totals written.")
