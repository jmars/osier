#!/usr/bin/env bash
# tools/midcval/fixture-check.sh — ASSERT the hand-written fixture pins.
#
# Every file in tools/midcval/fixtures/ carries ONE machine-readable line in its
# header:
#
#     # expect: PASS  R1 0 R2 0 R3 0 R5 0 R6 0
#     # expect: FAIL  R1 1 R2 0 R3 2 R5 0 R6 0
#     # expect: REFUSED
#
# and this script runs the validator on the file and compares BOTH halves: the
# verdict (the report's last line and its exit code, 0/1/2) and every `R<k>`
# count the directive names.  An `R<k>` the directive does NOT name is not
# compared — a pin names what it pins.
#
# WHY IT EXISTS (the width review's F5).  Before this, `rg` found no runner for
# these files: half of them carried an "Expected: …" paragraph that a change in
# the validator could contradict without any gate noticing, and six of them had
# drifted into saying "R2 1, FAIL 1" while PASSing.  A pin nothing asserts is
# documentation, not a pin.
#
# USAGE:  tools/midcval/fixture-check.sh [--bin BIN] [--quiet] [DIR]
#   BIN defaults to $MIDCVAL_BIN, else <repo>/lean/.lake/build/bin/midcval.
# EXIT:   0 every fixture matches its directive; 1 a mismatch; 2 harness
#         failure (no validator binary, no fixtures, a fixture with no
#         directive, or a malformed directive).

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BIN="${MIDCVAL_BIN:-$ROOT/lean/.lake/build/bin/midcval}"
QUIET=0
DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bin) BIN="${2:-}"; shift 2 ;;
    --quiet) QUIET=1; shift ;;
    -h|--help) sed -n '2,29p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "fixture-check: unknown argument '$1'" >&2; exit 2 ;;
    *) DIR="$1"; shift ;;
  esac
done
[ -n "$DIR" ] || DIR="$ROOT/tools/midcval/fixtures"
[ -x "$BIN" ] || { echo "fixture-check: no validator binary at $BIN (build it: cd lean && lake build midcval)" >&2; exit 2; }
[ -d "$DIR" ] || { echo "fixture-check: no fixtures directory at $DIR" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

n=0; npass=0; nfail=0; nbad=0; fail_lines=()
for f in "$DIR"/*.ssa; do
  [ -f "$f" ] || continue
  name="$(basename "$f" .ssa)"
  n=$((n+1))
  want="$(grep -m1 -E '^# expect:' "$f" | sed 's/^# expect: *//')"
  if [ -z "$want" ]; then
    fail_lines+=("NODIRECTIVE $name: no '# expect:' line in the header")
    nbad=$((nbad+1)); continue
  fi
  want_v="${want%% *}"
  case "$want_v" in PASS|FAIL|REFUSED) ;; *)
    fail_lines+=("BADIRECTIVE $name: '$want' does not start with PASS|FAIL|REFUSED")
    nbad=$((nbad+1)); continue ;;
  esac
  out="$WORK/$name.out"
  "$BIN" "$f" > "$out" 2>&1
  rc=$?
  grep -a -E '^R[0-9]+ [0-9]+$' "$out" > "$WORK/$name.counts" || true
  last="$(tail -n 1 "$out" | tr -d '\000\r')"
  got_v=""
  case "$rc:$last" in
    0:PASS) got_v=PASS ;;
    1:"FAIL "*) got_v=FAIL ;;
    2:REFUSED*) got_v=REFUSED ;;
  esac
  if [ -z "$got_v" ]; then
    fail_lines+=("MALFORMED $name: exit $rc, last line '$last'")
    nbad=$((nbad+1)); continue
  fi
  if [ "$got_v" != "$want_v" ]; then
    fail_lines+=("VERDICT $name: expected $want_v, got $got_v (exit $rc)")
    nfail=$((nfail+1)); continue
  fi
  bad=""
  key=""
  for tok in $want; do
    case "$tok" in
      R[0-9]*)
        if [ -n "$key" ]; then bad="$bad $key(novalue)"; fi
        key="$tok" ;;
      *)
        case "$tok" in ''|*[!0-9]*) continue ;; esac
        [ -n "$key" ] || continue
        got="$(sed -n "s/^${key} \([0-9]*\)$/\1/p" "$WORK/$name.counts")"
        if [ -z "$got" ]; then bad="$bad $key(absent)"
        elif [ "$got" != "$tok" ]; then bad="$bad $key=$got(want $tok)"; fi
        key="" ;;
    esac
  done
  [ -n "$key" ] && bad="$bad $key(novalue)"
  if [ -n "$bad" ]; then
    fail_lines+=("COUNTS $name: $bad")
    nfail=$((nfail+1)); continue
  fi
  npass=$((npass+1))
  [ "$QUIET" = "1" ] || echo "PASS $name"
done

if [ "$n" -eq 0 ]; then echo "fixture-check: no fixtures in $DIR" >&2; exit 2; fi
for l in "${fail_lines[@]}"; do echo "  $l"; done
echo "midcval-fixtures: $n checked, $npass PASS, $nfail FAIL, $nbad malformed"
[ $((nfail + nbad)) -eq 0 ]
