#!/bin/sh
# C1 full run: every corpus page resolved (one Chrome), then drawn (one flutter test a batch), one heavy step at a
# time at nice 19 (resolve.ts and flutter_side.dart wait for 5 GB free on / and 25 % free memory). Scoring and the
# report: report.ts.
#   RESOLVE_ARGS="--viewport 800x600 --force" DRAW_ARGS="--force" [CORPORA="wptpaint"] sh run.sh <run dir>
# (the first run: RESOLVE_ARGS="--site <lane I>/wpt-site", the resolver's 390x844 base)
set -u
CF=$(cd "$(dirname "$0")" && pwd)
RUN=${1:?run dir}
FX="${H2F_FIXTURES:-scratch/fixtures/v2}"
DART="${H2F_DART:-dart}"
HARNESS="${H2F_HARNESS:-scratch/I/harness}"
mkdir -p "$RUN"
# temp on the SSD (lane I's folder): flutter's temp dirs, Dart's systemTemp, Chrome's profiles; cleared after each step
export TMPDIR="${H2F_TMPDIR:-/tmp/h2f-conformance/}"
mkdir -p "$TMPDIR"
clean() { rm -rf "${TMPDIR:?}"/* 2>/dev/null; }
date +"start %s" >> "$RUN/times.txt"
for c in ${CORPORA:-wpt taffy}; do
  nice -n 19 bun "$CF/resolve.ts" --corpus $c ${RESOLVE_ARGS:-} --log "$RUN/resolve.$c.jsonl" > "$RUN/resolve.$c.out" 2>&1
  clean
  date +"resolved-$c %s" >> "$RUN/times.txt"
done
for c in ${CORPORA:-wpt taffy}; do
  ( cd "$CF" && nice -n 19 "$DART" run bin/flutter_side.dart --dirs "$RUN/dirs.$c.txt" --harness "$HARNESS" --pictures "$FX/$(echo $c | sed s/wptpaint/wpt/)/_shared/pics" --log "$RUN/flutter.$c" --batch 200 ${DRAW_ARGS:-} ) > "$RUN/flutter.$c.out" 2>&1
  clean
  date +"drawn-$c %s" >> "$RUN/times.txt"
done
date +"end %s" >> "$RUN/times.txt"
