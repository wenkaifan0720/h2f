"""The largest off-pixel region of screenshot pairs, by the guard's rule (h2f/guard/regions.ts, the pixels_ok rule of
score.ts: T=16, regions of 25 px or more). A frame passes when its full-frame mean is under 2 and no region is
REGION_FAIL_PX or larger (owner, 12-01)."""
import json
from pathlib import Path
import subprocess

GUARD = Path(__file__).resolve().parents[2] / "guard"
REGION_FAIL_PX = 100


def largest_regions(jobs):
    """jobs: [(a, b, rects)] -> [largest_region_px], one bun process for the batch."""
    if not jobs:
        return []
    payload = [dict(a=str(a), b=str(b), exclude=[list(r) for r in rects]) for a, b, rects in jobs]
    run = subprocess.run(["bun", str(GUARD / "regions.ts")], input=json.dumps(payload), capture_output=True,
                         text=True, check=True, cwd=GUARD)
    out = json.loads(run.stdout)
    assert out["region_fail_px"] == REGION_FAIL_PX
    return [r["largest_region_px"] for r in out["results"]]


def passes(full_mean, largest):
    return full_mean < 2 and largest < REGION_FAIL_PX
