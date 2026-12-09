# h2f/conformance (lane I, C1)

Two outside corpora that come with their own HTML/CSS, taken through the h2f pipeline:

- the resolver (lane R): page.json, Chrome's boxes and shot;
- the emitter and the guard harness (lane E): Flutter's boxes and shot;
- the guard's score.

On top of that, a scorecard per corpus, split, module and feature group, and the failures grouped by the CSS feature responsible.

```sh
bun select.ts wpt                 # corpora/wpt.json: the WPT tests taken, the left-out counts by reason, the split
bun select.ts taffy               # corpora/taffy/ (pages, LICENSE-taffy, Ahem) and corpora/taffy.json
bun resolve.ts --corpus wpt|taffy --viewport 800x600 [--split dev] [--module css-grid] [--ids a,b] [--force]
dart run bin/flutter_side.dart --dirs <file> --harness <lane I harness> --pictures <dir> --log <dir> [--batch 200]
RESOLVE_ARGS="--viewport 800x600 --force" DRAW_ARGS="--force" sh run.sh <run dir>
                                  # resolve every page, then draw every page; one heavy step at a time
bun report.ts score  --run <run dir>   # score.ts per corpus/split/module (symlink views; no sheet pictures)
bun report.ts report --run <run dir> [--settings "<viewport>|<xhtml>"]
                                  # <run>/report.json and <run>/sheet.html (self-contained): scorecard, causes,
                                  # work lists for lane E and lane R, resolver signals
bun compare.ts <before run> <after run>  # page-by-page change: all WPT, XHTML tests, HTML tests, Taffy
bun compat.ts                     # corpora/compat.json: document.compatMode of every page (one Chrome, scripts off)
```

Paths:
- Corpora, site, harness and runs: `$H2F_CONFORMANCE_DIR` (default `scratch/I/`).
- Fixtures: `$H2F_FIXTURES/{wpt/<module>/<id>, taffy/<id>}/`.

## Selection (select.ts)

- **WPT** (checkout 711b2f791): every test file of css-box, css-display, css-flexbox, css-grid, css-overflow, css-position, css-sizing, css-text and CSS2 (linebox, normal-flow, visudet, visuren).
  - Taken: reftests (`<link rel=match|mismatch>`) and visual tests.
  - Left out, for the first reason that holds: manual, print/paged, testharness.js (check-layout-th.js too), reftest-wait, testdriver, subframe, animation/transition.
  - The rules are the w2f scorecard's `tools/wpt/select.py` (d0cf7b5be), with two changes:
    - its check-layout pages are testharness pages here;
    - :hover rules and other scripts are kept (scripted ones are flagged).
  - It took up to 300 a module with seed 20261113 (2,511 tests); here every eligible test is taken.
- **Taffy**: the 1,538 pages deleted from the w2f tree (`4bf98e164^:fixtures/taffy`), MIT, with their LICENSE and Ahem.
- **Split**: sha1("<corpus>:<path>"), first hex digit 0–7 dev, 8–f held-out (numbers only).

## Runs

- `runs/full` (the first run, the workaround): the resolver's 390×844 base laid out 800 wide, and the XHTML tests as their HTML copy (site.ts, `--site`). Its report is frozen in `report.frozen.json`. The v2 run then resolved the fixtures again in place, so a later `report` of runs/full would read v2's page.json.
- `runs/v2`: after lane R's 93db71940, `--viewport 800x600` and the checkout served directly, with .xht/.xhtml as application/xhtml+xml. site.ts is kept only to reproduce the first run.
- `runs/v3` (the scorecard): v2's settings after merging the h2f-r and h2f-e restore commits (2026-11-29). report.json, sheet.html, compare.merge.json (v2 → v3).
- The work lists rank causes by failing dev pages in standards mode (compat.ts); a cause seen only on quirks-mode pages goes last.
- Heavy steps run with TMPDIR on the SSD (`scratch/h2f/tmp/I/`, cleared after each step). They wait for 5 GB free on / and 25 % free memory.

## Known departures

- **Images.** A WPT `<img>` file stays an absolute file path in page.json. The emitter sizes it but does not draw it ("img src not a picture"; lane R's list).
- **Sparse checkout.** Some tests load fonts or images the checkout does not have (`/fonts/noto/…`, `/fonts/mplus-1p-regular.woff`, `/images/…`). Chrome then falls back on both sides; the report counts those pages ("corpus file not in sparse checkout").

## Flutter side

`bin/flutter_side.dart` is lane E's `tool/guard.dart` batch with its lane paths as arguments. It drives lane I's copy of `h2f/emitter/harness` (`test/guard_test.dart` verbatim), so registry, logs and errors stay in lane I. A page that does not compile is dropped and its batch runs again.

## Static layout target

`layout_target/` measures the 7,197 selected WPT layout tests against the frozen c3n run at 800 × 600.
`baseline.py` classifies script effects. An unresolved script gets a blind Chromium comparison with
scripts on and off. Reporting-only pages receive fresh script-blocked references and Flutter scores.
The held-out commands publish module totals and discard private render artifacts. Development attribution
joins each failed page to its WPT specification section, mismatched geometry or paint, saved styles and
emitted Dart. Priority uses declaration counts and screen incidence from the AI and catalog CSS sources.

The report, reproduction commands and data are in
`$H2F_CONFORMANCE_DIR/helpers/I-b/report.md`.
