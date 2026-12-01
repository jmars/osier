#!/usr/bin/env bash
# check.sh — the Datalog (Soufflé) phase of `midcval`: the U-P3 slot-coverage
# contract over emitted `.ssa` (see `safepoint.dl` for the contract itself).
#
#   tools/midcval/souffle/check.sh <file.ssa | dir-of-ssa> [...]
#
# For every artifact: `midcval --facts <tmp>` writes the relation set
# (`instr`, `slot_write`, `call_may_collect`, `heap_derived`, `live_bump` —
# `lean/Midcval/Facts.lean`), then `souffle -F <tmp> -D <out>` evaluates
# `safepoint.dl`, and the rows are printed in the SAME report contract the Lean
# validator prints, so the existing harness reads both unchanged:
#
#   R1 <defun> @<block> [<pc>]: slot <k> outside the live prefix (<l>) [<tag>]
#   R1 <count>
#   PASS | FAIL <n> | REFUSED <reason>
#
# Exit: 0 PASS, 1 at least one row, 2 REFUSED or a harness failure (no
# validator, no souffle, a report the caller cannot read) — never a corpus
# verdict.  A NON-IL artifact (the gate's compile_error `err …` payloads) is
# tallied and never handed to the phase, exactly as `run-corpus.sh` does for
# the Lean validator.
#
# WHY IT IS AN OPTIONAL STAGE, NOT A GATE DEPENDENCY: this is a pilot.  It runs
# in seconds per artifact and reports; nothing in `run-elm-gate.sh` calls it.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
DL="$ROOT/tools/midcval/souffle/safepoint.dl"
JOBS="${SOUFFLE_JOBS:-4}"
KEEP="${SOUFFLE_KEEP_DIR:-}"

die() { echo "souffle/check.sh: $*" >&2; exit 2; }

# ---- the dropper: `midcval --facts` ----
VAL="${MIDCVAL_BIN:-}"
if [ -z "$VAL" ]; then
  if [ -x "$ROOT/lean/.lake/build/bin/midcval" ]; then
    VAL="$ROOT/lean/.lake/build/bin/midcval"
  else
    die "no midcval: build it first (cd lean && lake build midcval) or set MIDCVAL_BIN"
  fi
fi
[ -x "$VAL" ] || die "MIDCVAL_BIN is not executable: $VAL"

# ---- the engine ----
SOUFFLE="${SOUFFLE_BIN:-}"
if [ -z "$SOUFFLE" ]; then
  if command -v souffle >/dev/null 2>&1; then
    SOUFFLE="$(command -v souffle)"
  elif [ -x /opt/souffle/bin/souffle ]; then
    SOUFFLE=/opt/souffle/bin/souffle
  else
    die "no souffle: install it (see tools/midcval/souffle/README.md) or set SOUFFLE_BIN"
  fi
fi
[ -x "$SOUFFLE" ] || die "SOUFFLE_BIN is not executable: $SOUFFLE"
# The published Linux build wants the distro's narrow-ncurses sonames; the
# README's install step lands them beside the binary.
SOUFFLE_LIB="${SOUFFLE_LIB:-/opt/souffle/lib}"
[ -d "$SOUFFLE_LIB" ] && export LD_LIBRARY_PATH="$SOUFFLE_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

[ -f "$DL" ] || die "no analysis: $DL"

# ---- the artifacts ----
ARTS=()
for a in "$@"; do
  if [ -d "$a" ]; then
    while IFS= read -r f; do ARTS+=("$f"); done < <(ls "$a"/*.ssa 2>/dev/null | sort)
  elif [ -f "$a" ]; then
    ARTS+=("$a")
  else
    die "no such file or directory: $a"
  fi
done
[ "${#ARTS[@]}" -gt 0 ] || die "no .ssa artifacts given"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/souffle-check.XXXXXX")" || die "cannot mktemp"
trap 'rm -rf "$SCRATCH"' EXIT
[ -n "$KEEP" ] && { mkdir -p "$KEEP" || die "cannot create $KEEP"; }

# One artifact.  Writes rows to <scratch>/rows/<i>.rows and the verdict to
# <scratch>/verdict/<i>; the parent collects, so a parallel worker never races.
one() {
  local i="$1" f="$2"
  local w="$SCRATCH/w$i"
  mkdir -p "$w/facts" "$w/out"
  if [ "$(head -c 4 "$f" 2>/dev/null)" = "err " ]; then
    echo "NON-IL" > "$SCRATCH/verdict/$i"
    return 0
  fi
  if ! "$VAL" --facts "$w/facts" "$f" > "$w/facts.log" 2>&1; then
    echo "REFUSED $(grep -m1 '^REFUSED' "$w/facts.log" || tail -1 "$w/facts.log")" > "$SCRATCH/verdict/$i"
    return 0
  fi
  if ! "$SOUFFLE" -j"$JOBS" -F "$w/facts" -D "$w/out" "$DL" > "$w/souffle.log" 2>&1; then
    echo "HARNESS souffle failed on $f (see $w/souffle.log)" > "$SCRATCH/verdict/$i"
    return 0
  fi
  [ -n "$KEEP" ] && cp "$w/out/report.csv" "$KEEP/$(basename "$f" .ssa).report.csv"
  {
    while IFS=$'\t' read -r defun block pc slot lvl tag; do
      printf '%s\t%s\t%s\t%s\t%s\n' "$defun" "$block" "$pc" "$slot" "$lvl|$tag"
    done < <(sort -t$'\t' -k1,1 -k2,2 -k3,3n -k4,4n "$w/out/report.csv" 2>/dev/null)
  } > "$SCRATCH/rows/$i.rows"
  echo "OK" > "$SCRATCH/verdict/$i"
}

mkdir -p "$SCRATCH/rows" "$SCRATCH/verdict"
pids=()
for i in "${!ARTS[@]}"; do
  one "$i" "${ARTS[$i]}" &
  pids+=($!)
  while [ "$(jobs -rp | wc -l)" -ge "${CHECK_JOBS:-8}" ]; do wait -n 2>/dev/null || break; done
done
wait

# ---- collect ----
n_ok=0; n_nonil=0; n_ref=0; n_harness=0; rows=0
: > "$SCRATCH/all.rows"
for i in "${!ARTS[@]}"; do
  v="$(cat "$SCRATCH/verdict/$i" 2>/dev/null || echo "HARNESS no verdict for ${ARTS[$i]}")"
  case "$v" in
    OK) n_ok=$((n_ok + 1))
        if [ -s "$SCRATCH/rows/$i.rows" ]; then
          cat "$SCRATCH/rows/$i.rows" >> "$SCRATCH/all.rows"
        fi ;;
    NON-IL) n_nonil=$((n_nonil + 1)) ;;
    REFUSED*) n_ref=$((n_ref + 1)); echo "${v#REFUSED }" >&2 ;;
    *) n_harness=$((n_harness + 1)); echo "$v" >&2 ;;
  esac
done

if [ "$n_harness" -gt 0 ]; then
  echo "HARNESS: $n_harness artifact(s) could not be checked — not a corpus verdict" >&2
  echo "REFUSED harness failure"
  exit 2
fi
if [ "$n_ref" -gt 0 ]; then
  echo "REFUSED $n_ref artifact(s) the validator declines to judge"
  exit 2
fi

sort -t$'\t' -k1,1 -k2,2 -k3,3n -k4,4n "$SCRATCH/all.rows" > "$SCRATCH/sorted.rows"
CAP="${MAX_ROWS:-0}"
shown=0
while IFS=$'\t' read -r defun block pc slot lt; do
  lvl="${lt%%|*}"; tag="${lt#*|}"
  if [ "$CAP" -gt 0 ] && [ "$shown" -ge "$CAP" ]; then break; fi
  echo "R1 $defun @$block [$pc]: slot $slot outside the live prefix ($lvl) [$tag]"
  shown=$((shown + 1))
done < "$SCRATCH/sorted.rows"
rows=$(wc -l < "$SCRATCH/sorted.rows" | tr -d ' ')
if [ "$CAP" -gt 0 ] && [ "$rows" -gt "$CAP" ]; then
  echo "  (first $CAP of $rows rows printed; MAX_ROWS=$CAP)"
fi
echo "R1 $rows"
echo "  artifacts: $n_ok checked, $n_nonil non-IL"
if [ "$rows" -eq 0 ]; then
  echo "PASS"
  exit 0
fi
echo "FAIL $rows"
exit 1
