#!/usr/bin/env bash
# gate.sh — the pilot's ONE gate: the acceptance test, asserted.
#
#   tools/midcval/souffle/gate.sh
#
# The pilot ships only if a Datalog analysis flags the StoreW blindness on the
# PRE-FIX emit — a pilot that cannot catch the known defect does not ship.  So
# the gate is a two-sided assertion, and it is the same analysis on both sides:
#
#   CURRENT  -> PASS, zero rows          (the contract holds on the emit today)
#   PRE-FIX  -> FAIL, >=1 row            (the blindness is named)
#
# The committed pair (`fixtures/`) always runs.  When the two corpus emit dirs
# are given, the SAME two assertions run at corpus scale:
#
#   CORPUS_CUR=<dir of .ssa from the current tree>       must PASS
#   CORPUS_PRE=<dir of .ssa from a 3d75abd^ tree>        must FAIL
#
# (both emitted with `QBE_WORDWIDTH=32 … tools/midcval/run-corpus.sh
# --emit-only --no-baseline`: the pass is blind only at the 4-byte word, so a
# 8-byte emit cannot fail this check on either side).
#
# Exit 0 = the gate passes, 2 = it does not (with the side that disagreed).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CHECK="$HERE/check.sh"

run() { MAX_ROWS="${MAX_ROWS:-3}" "$CHECK" "$@" 2>/dev/null; }

fail=0
say() { echo "$*"; }

assert_pass() {
  local label="$1"; shift
  local out; out="$(run "$@")"; local rc=$?
  local n; n="$(printf '%s\n' "$out" | awk '$1=="R1" && NF==2 {print $2}')"
  if [ "$rc" -eq 0 ] && [ "${n:-x}" = "0" ]; then
    say "OK    $label: PASS (0 rows)"
  else
    say "BAD   $label: expected PASS 0 rows, got rc=$rc rows=${n:-?}"
    printf '%s\n' "$out" | sed 's/^/        /' | head -12
    fail=1
  fi
}

assert_fail() {
  local label="$1"; shift
  local out; out="$(run "$@")"; local rc=$?
  local n; n="$(printf '%s\n' "$out" | awk '$1=="R1" && NF==2 {print $2}')"
  if [ "$rc" -eq 1 ] && [ -n "${n:-}" ] && [ "$n" -gt 0 ]; then
    say "OK    $label: FAIL $n row(s) — the blindness is named"
  else
    say "BAD   $label: expected FAIL with >=1 row, got rc=$rc rows=${n:-?}"
    printf '%s\n' "$out" | sed 's/^/        /' | head -12
    fail=1
  fi
}

say "== the committed acceptance pair"
assert_fail "pre-fix fixture"  "$HERE/fixtures/storew-blind-w32-prefix.ssa"
assert_pass "current fixture"  "$HERE/fixtures/storew-blind-w32-current.ssa"

if [ -n "${CORPUS_CUR:-}" ]; then
  say "== the current corpus emit ($CORPUS_CUR)"
  assert_pass "current corpus" "$CORPUS_CUR"
fi
if [ -n "${CORPUS_PRE:-}" ]; then
  say "== the pre-fix corpus emit ($CORPUS_PRE)"
  assert_fail "pre-fix corpus" "$CORPUS_PRE"
fi

if [ "$fail" -ne 0 ]; then
  say "GATE FAIL"
  exit 2
fi
say "GATE PASS"
