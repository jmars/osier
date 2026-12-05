#!/usr/bin/env bash
# qbe-check.sh — A SHIM. The rows' engine is tools/test-runner/runner.js.
#
# WHAT THIS FILE IS NOW. Every row this script used to own (the `run`,
# `run_mid`, `run_midsref`, `run_midshape`, `run_midgc`, `run_argv`, `run_err`
# … registrations at its foot) lives in tools/test-runner/qbe-check.rows.json,
# GENERATED from those registration lines by
# tools/test-runner/convert-qbe-check.js and EXECUTED by the one runner — the
# same engine that runs the corpus baseline and the gate's rows. This shim
# keeps the CLI and the exit contract so a caller does not move:
#
#   tools/qbe/qbe-check.sh                  # the rows
#   tools/qbe/qbe-check.sh --freeze[=DIR]   # RETIRED (see below), exit 2
#
# Exit (unchanged): 0 every row passed; 1 a row FAILed; 2 environment (no
# vendored qbe, no cc, no compiler.js, a bad argument).
#
# The goldens under tools/qbe/golden/ are READ, unchanged: they are the rows'
# expectations, and the rows file names each one.
#
# WHY THE ROWS MOVED AND THE PHASES DID NOT. The rows are what a registry can
# express (a unit, its expectation, a golden), and with them came the thing
# this script never had: COMPILE ONCE, ASSERT MANY — one cached artifact per
# unit instead of one `qbe-mk.sh` per row, so a warm run is seconds and a row's
# second (churn) arm is the same binary run twice.
#
# WHERE THE REST OF THE OLD SCRIPT STILL RUNS:
#   * `tools/qbe/qbe-check-legacy.sh` — the FROZEN pre-shim script. It is the
#     SOURCE qbe-check.rows.json is generated from (convert-qbe-check.js parses
#     its `run*` call sites) and it still RUNS everything this shim does not:
#     the root-stores/`.s` structural greps, the cross-target `qbe -t` smoke
#     compiles, the ratio perf and leak gates, the tcall and word-arm probes,
#     the vendor testsuite row, `selfhost-compile`, its `--freeze` mode, and
#     the 4 registrations the rows file cannot express. Those are probes with
#     their own drivers and no row can carry them, so they kept the old engine.
#     DO NOT READ A GREEN HERE AS COVERING THEM.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUNNER="$ROOT/tools/test-runner/runner.js"
ROWS="$ROOT/tools/test-runner/qbe-check.rows.json"

MODE=check
FREEZE_DIR=""
case "${1:-}" in
  "")           ;;
  --freeze)     MODE=freeze ;;
  --freeze=*)   MODE=freeze; FREEZE_DIR="${1#--freeze=}" ;;
  *) echo "qbe-check: unknown argument '$1' (usage: qbe-check.sh [--freeze[=DIR]])" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { echo "qbe-check: at most one argument (usage: qbe-check.sh [--freeze[=DIR]])" >&2; exit 2; }

if [ "$MODE" = freeze ]; then
  echo "qbe-check: --freeze is RETIRED WITH THE PRE-SHIM SCRIPT. A golden is recorded by the run that" >&2
  echo "            produced it; the runner only ASSERTs against one, so the writer is not here." >&2
  echo "            The writer is kept, unchanged, in tools/qbe/qbe-check-legacy.sh:" >&2
  echo "              tools/qbe/qbe-check-legacy.sh --freeze${FREEZE_DIR:+=$FREEZE_DIR}" >&2
  exit 2
fi

# The pre-shim script's own environment refusals, in its own words — a missing
# build product is exit 2, never fifty cryptic row failures.
[ -x "$ROOT/vendor/qbe/qbe" ] || {
  echo "qbe-check: vendored qbe missing at $ROOT/vendor/qbe/qbe (run: tools/qbe-build.sh)" >&2
  exit 2
}
command -v cc >/dev/null 2>&1 || { echo "qbe-check: cc not found" >&2; exit 2; }
[ -f "$ROOT/osier-compiler/compiler.js" ] || {
  echo "qbe-check: osier-compiler/compiler.js missing (run: osier-compiler/build.sh)" >&2
  exit 2
}
[ -f "$ROWS" ] || {
  echo "qbe-check: the rows file $ROWS is missing (generate it: node tools/test-runner/convert-qbe-check.js)" >&2
  exit 2
}

# ONE KNOB, the project's rule (nproc/4, min 2): QBE_CHECK_JOBS overrides it,
# as ELM_GATE_J does for the gate.
JOBS="${QBE_CHECK_JOBS:-$(( $(nproc) / 4 ))}"
[ "$JOBS" -ge 2 ] || JOBS=2

echo "qbe-check: engine = tools/test-runner/runner.js (rows: tools/test-runner/qbe-check.rows.json);" >&2
echo "            the pre-shim script's NON-ROW phases do not run here (see this file's header)." >&2

OUT="$(mktemp "${TMPDIR:-/tmp}/qbe-check-run.XXXXXX")" || { echo "qbe-check: mktemp failed" >&2; exit 2; }
trap 'rm -f "$OUT"' EXIT
node "$RUNNER" --rows "$ROWS" --jobs "$JOBS" --trace-sample 0 2>&1 | tee "$OUT"
rc=${PIPESTATUS[0]}

# The runner's summary line, in this script's own vocabulary, so a reader who
# knows the old transcript is not lost.
line="$(grep '^PASS=' "$OUT" | tail -1)"
pass="$(printf '%s\n' "$line" | sed -n 's/^PASS=\([0-9]*\).*/\1/p')"
fail_n="$(printf '%s\n' "$line" | sed -n 's/^.*FAIL=\([0-9]*\).*/\1/p')"
if [ -n "$pass" ]; then
  echo "qbe-check: ${pass} row(s) passed, ${fail_n:-0} failed — engine: tools/test-runner/runner.js"
else
  echo "qbe-check: the runner printed no summary line (exit $rc)" >&2
fi
exit "$rc"
