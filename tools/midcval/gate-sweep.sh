#!/usr/bin/env bash
# tools/midcval/gate-sweep.sh — the midcval PHASE: run the Lean frame-contract
# validator over EVERY emitted .ssa artifact of a gate run, at the artifact's
# own word width, and judge each one against a FROZEN per-artifact baseline.
#
# WHY A BASELINE AND NOT "PASS=0 VIOLATIONS".  The validator is sound (fail-closed
# on a shape it does not model) but its ORIGIN/FLOW analyses still
# over-approximate, so the shipping emit carries known findings whose classes are
# triaged in the unit's report (handoff-midcval-width-result) and in
# tools/midcval/README.md §"Known findings".  A phase that demanded zero would be
# red on every run and would be switched off within a week.  So the phase is a
# REGRESSION gate, exactly like the corpus baseline it sits beside
# (tools/osier-corpus-baseline.ssa.sha256):
#
#   * an artifact the baseline has no entry for           -> FAIL (re-freeze)
#   * an artifact whose REFUSED/PASS/FAIL verdict differs   -> FAIL
#   * an artifact whose per-invariant count INCREASED       -> FAIL
#   * a count DECREASE is fine (and is how the baseline empties as the analysis
#     units land)
#   * a validator whose last line and exit code disagree    -> FAIL (MALFORMED)
#
# The baseline moves exactly when the corpus baseline moves — when the emit
# moved — and is re-frozen with `--freeze` in the unit that moved it, with the
# attribution in that unit's report.  THE BASELINE IS NOT A RETIREMENT: every row
# it holds is named in the unit's triage table, and a row whose class is cleared
# must disappear from the file in the unit that clears it.
#
# THE ARTIFACT'S WIDTH IS SNIFFED BY THE VALIDATOR ITSELF (Midcval/Main.lean
# `sniffLayout`: the emit's own `type :val = align 8 { l | w }` declaration,
# cross-checked against the slot store op the text carries).  This script passes
# NO width, by design: a caller that could pass the wrong width is a caller that
# will.
#
# THE FIXTURE PINS ARE ASSERTED IN THE SAME PHASE (the width review's F5):
# `tools/midcval/fixture-check.sh` runs every hand-written fixture against the
# `# expect:` directive in its own header, so the per-check pins (R2's escape
# rows, R5's geometry, R3's unchecked-escape arm, …) are part of the gate rather
# than documentation.  `--no-fixtures` opts out; a missing fixtures directory is
# a harness failure, because a pin that silently does not run is exactly the
# hole this closes.
#
# EXIT: 0 = every artifact at or below its baseline (and on its baseline
# VERDICT) AND every fixture at its pin AND the flip probe fired; 1 = a
# regression, a REFUSED, a verdict flip, a malformed report, a missing baseline
# entry, or a fixture off its pin; 2 = harness failure (no validator binary, no
# artifacts, no fixtures directory, bad arguments).
#
# THE VERDICT RULE, AND THE PROBE THAT ASSERTS IT.  A row whose verdict differs
# from the baseline FAILs.  THE DIRECTION THAT MATTERS is baseline FAIL -> now
# PASS, which is the stale-freeze shape a count comparison CANNOT see (counts
# only fail by increasing, so a row that QUIETED passes every count check).
# UNTIL W500 THIS HEADER CLAIMED THE RULE AND THE CODE DID NOT DO IT — the
# branch below refused only REFUSED, and MEASURED: a baseline row claiming PASS
# for an artifact the validator FAILs exited 0.  The rule is now exercised on
# EVERY run by a self-probe (the run's first IL artifact against a one-row
# baseline claiming the OPPOSITE verdict; exit 1 and a `FLIP` line required;
# `GATE_SWEEP_NO_PROBE=1` is its recursion guard), because a rule no clean run
# can exercise is a rule that is tested here or nowhere — the same discipline
# `fixture-check.sh` applies to the fixtures' own `# expect:` pins.
#
# NOT RUN: container gates, the seed (tools/bootstrap/compiler.ssa — untracked).

set -u

ART=""; LIST=""; BASE="$(dirname "${BASH_SOURCE[0]}")/gate-baseline.tsv"; JOBS=4; FREEZE=0
FIXTURES=1
BIN="${MIDCVAL_BIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lean/.lake/build/bin/midcval}"

while [ $# -gt 0 ]; do
  case "$1" in
    --artifacts) ART="${2:-}"; shift 2 ;;
    --list)      LIST="${2:-}"; shift 2 ;;
    --baseline)  BASE="${2:-}"; shift 2 ;;
    --bin)       BIN="${2:-}"; shift 2 ;;
    --jobs|-j)   JOBS="${2:-}"; shift 2 ;;
    --freeze)    FREEZE=1; shift ;;
    --no-fixtures) FIXTURES=0; shift ;;
    -h|--help)   sed -n '2,48p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "gate-sweep: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

if [ -n "$LIST" ]; then
  [ -f "$LIST" ] || { echo "gate-sweep: --list $LIST does not exist" >&2; exit 2; }
elif [ -n "$ART" ] && [ -d "$ART" ]; then
  :
else
  echo "gate-sweep: --artifacts <dir> (or --list <file>) is required" >&2; exit 2
fi
[ -x "$BIN" ] || { echo "gate-sweep: no validator binary at $BIN (build it: cd lean && lake build midcval)" >&2; exit 2; }
case "$JOBS" in ''|*[!0-9]*) echo "gate-sweep: --jobs needs a number" >&2; exit 2 ;; esac
[ "$JOBS" -ge 1 ] || JOBS=1

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

shopt -s nullglob
if [ -n "$LIST" ]; then
  artifacts=()
  # DEDUPE: the gate registers some groups more than once (its batch appends
  # every compile for a group to the SAME output file), so its list can name one
  # artifact twice.  Checking it twice would double-count it in the totals — and
  # with a job pool it would run two validators writing one output path.
  while IFS= read -r p; do [ -n "$p" ] && [ -f "$p" ] && artifacts+=("$p"); done < <(sort -u "$LIST")
else
  artifacts=("$ART"/*.ssa)
fi
[ "${#artifacts[@]}" -gt 0 ] || { echo "gate-sweep: no .ssa artifacts to check" >&2; exit 2; }

# One artifact: skip a compile_error payload (not IL — the gate's `err` rows
# emit the compiler's message, and a validator handed one REFUSES it by
# contract), otherwise run the validator and record its verdict + counts.
one() {
  local f="$1" name out rc last
  name="$(basename "$f" .ssa)"
  if [ "$(head -c 4 "$f")" = "err " ]; then
    printf 'NONIL\n' > "$WORK/$name.status"
    return 0
  fi
  out="$WORK/$name.out"
  "$BIN" "$f" > "$out" 2>&1
  rc=$?
  last="$(tail -n 1 "$out" 2>/dev/null | tr -d '\000')"
  {
    printf 'IL %s\n' "$rc"
    tail -n 1 "$out" | tr -d '\000\r' | sed 's/^/last /'
    grep -a -E '^R[0-9]+ [0-9]+$' "$out" || true
  } > "$WORK/$name.status"
}
export -f one 2>/dev/null || true
export WORK BIN

t0=$(date +%s)
running=0
for f in "${artifacts[@]}"; do
  ( one "$f" ) &
  running=$((running + 1))
  if [ "$running" -ge "$JOBS" ]; then wait -n || true; running=$((running - 1)); fi
done
wait
t1=$(date +%s)

n_il=0; n_nonil=0; n_pass=0; n_fail=0; n_malformed=0
probe_f=""
tot_r1=0; tot_r2=0; tot_r3=0; tot_r5=0; tot_r6=0
fail_lines=()

for f in "${artifacts[@]}"; do
  name="$(basename "$f" .ssa)"
  st="$WORK/$name.status"
  [ -f "$st" ] || { fail_lines+=("FAIL $name: the validator produced no status"); n_fail=$((n_fail+1)); continue; }
  if [ "$(head -n 1 "$st")" = "NONIL" ]; then n_nonil=$((n_nonil+1)); continue; fi
  n_il=$((n_il+1))
  if [ -z "${probe_f:-}" ]; then probe_f="$f"; fi
  rc="$(head -n 1 "$st" | cut -d' ' -f2)"
  last="$(sed -n '2p' "$st" | sed 's/^last //')"
  r1="$(sed -n 's/^R1 \([0-9]*\)$/\1/p' "$st")"; r1="${r1:-0}"
  r2="$(sed -n 's/^R2 \([0-9]*\)$/\1/p' "$st")"; r2="${r2:-0}"
  r3="$(sed -n 's/^R3 \([0-9]*\)$/\1/p' "$st")"; r3="${r3:-0}"
  r5="$(sed -n 's/^R5 \([0-9]*\)$/\1/p' "$st")"; r5="${r5:-0}"
  r6="$(sed -n 's/^R6 \([0-9]*\)$/\1/p' "$st")"; r6="${r6:-0}"
  tot_r1=$((tot_r1+r1)); tot_r2=$((tot_r2+r2)); tot_r3=$((tot_r3+r3))
  tot_r5=$((tot_r5+r5)); tot_r6=$((tot_r6+r6))

  # the exit code must agree with the last line (the report contract)
  ok_shape=0
  case "$rc:$last" in
    0:PASS) ok_shape=1 ;;
    1:"FAIL "*) ok_shape=1 ;;
    2:REFUSED*) ok_shape=1 ;;
  esac
  if [ "$ok_shape" -eq 0 ]; then
    fail_lines+=("MALFORMED $name: exit $rc, last line '$last'")
    n_malformed=$((n_malformed+1)); continue
  fi
  if [ "$FREEZE" -eq 1 ]; then
    printf '%s\t%s %s %s %s %s\t%s\n' "$name" "$r1" "$r2" "$r3" "$r5" "$r6" "${last%% *}" >> "$WORK/frozen.tsv"
    continue
  fi
  entry="$(awk -v n="$name" -F'\t' '$1==n{print; exit}' "$BASE" 2>/dev/null)"
  if [ -z "$entry" ]; then
    fail_lines+=("NEW $name: no baseline entry (re-freeze with --freeze in the unit that added it; counts R1 $r1 R2 $r2 R3 $r3 R5 $r5 R6 $r6)")
    n_fail=$((n_fail+1)); continue
  fi
  now_v="${last%% *}"
  # A REFUSAL IS ALWAYS A FAILURE, whatever the baseline says: the validator
  # refuses a shape it does not model (fail CLOSED), which means this artifact's
  # frame contracts were NOT checked.  A gate that passed it would be claiming a
  # verification it did not do.
  if [ "$now_v" = "REFUSED" ]; then
    fail_lines+=("REFUSED $name: $(sed -n '2p' "$st" | sed 's/^last //')")
    n_fail=$((n_fail+1)); continue
  fi
  want="$(printf '%s' "$entry" | cut -f2)"; want_v="$(printf '%s' "$entry" | cut -f3)"
  # A VERDICT THAT DIFFERS FROM THE BASELINE IS A FAILURE (the header's
  # contract, and it was NOT implemented until W500 — the branch below only
  # refused REFUSED, so a baseline row going PASS was silently accepted).
  # THE DIRECTION THAT MATTERS: baseline FAIL, now PASS.  A count check cannot
  # see it — counts only ever fail by INCREASING, so a row that QUIETED passes
  # every count comparison — and "the freeze no longer describes the emit" is
  # exactly the shape of a stale baseline (a rule was retired, or an artifact
  # was replaced under the freeze).  Re-freeze with --freeze IN THE UNIT THAT
  # MOVED IT, with the attribution in that unit's report; never here.
  if [ "$now_v" != "$want_v" ]; then
    fail_lines+=("FLIP $name: baseline says $want_v, this run says $now_v (counts R1 $r1 R2 $r2 R3 $r3 R5 $r5 R6 $r6)")
    n_fail=$((n_fail+1)); continue
  fi
  read -r b1 b2 b3 b5 b6 <<< "$want"
  b1="${b1:-0}"; b2="${b2:-0}"; b3="${b3:-0}"; b5="${b5:-0}"; b6="${b6:-0}"
  bad=""
  if [ "$b1" -lt "$r1" ]; then bad="$bad R1 $r1>$b1"; fi
  if [ "$b2" -lt "$r2" ]; then bad="$bad R2 $r2>$b2"; fi
  if [ "$b3" -lt "$r3" ]; then bad="$bad R3 $r3>$b3"; fi
  if [ "$b5" -lt "$r5" ]; then bad="$bad R5 $r5>$b5"; fi
  if [ "$b6" -lt "$r6" ]; then bad="$bad R6 $r6>$b6"; fi
  if [ -n "$bad" ]; then
    fail_lines+=("FAIL $name:$bad")
    while IFS= read -r l; do fail_lines+=("    $name: $l"); done < <(grep -a -E '^(R[0-9]+|REFUSED)' "$WORK/$name.out" 2>/dev/null || true)
    n_fail=$((n_fail+1)); continue
  fi
  n_pass=$((n_pass+1))
done

if [ "$FREEZE" -eq 1 ]; then
  sort -f "$WORK/frozen.tsv" > "$BASE"
  echo "midcval-sweep: FROZEN $BASE — $(wc -l < "$BASE") entries, ${n_il} IL artifacts, ${n_nonil} non-IL, jobs ${JOBS}, $((t1-t0)) s"
  echo "  totals R1 ${tot_r1} R2 ${tot_r2} R3 ${tot_r3} R5 ${tot_r5} R6 ${tot_r6}"
  n_pass=$((n_pass+${n_fail}+${n_malformed}))
  exit 0
fi

# THE FIXTURE PINS (F5): every hand-written fixture against the `# expect:` line
# in its own header.  Its mismatches join this run's failure list, so ONE verdict
# covers the artifacts and the pins.
fx_summary=""
if [ "$FIXTURES" = "1" ]; then
  FXD="$(dirname "${BASH_SOURCE[0]}")/fixtures"
  if [ ! -d "$FXD" ]; then
    echo "gate-sweep: no fixtures directory at $FXD (the pins would not be asserted; --no-fixtures opts out)" >&2
    exit 2
  fi
  bash "$(dirname "${BASH_SOURCE[0]}")/fixture-check.sh" --bin "$BIN" --quiet "$FXD" \
      > "$WORK/fixtures.txt" 2>&1
  fx_rc=$?
  fx_summary="$(tail -n 1 "$WORK/fixtures.txt")"
  if [ "$fx_rc" -eq 2 ]; then
    # the pins were NOT asserted: a harness failure, counted as a failure here
    fail_lines+=("FIXTURE HARNESS: $fx_summary")
    fx_fail=1; fx_bad=0; fx_line=" / fixtures HARNESS-FAIL"
  else
    if [ "$fx_rc" -ne 0 ]; then
      # every line but the summary is a mismatch; the summary's own counts are
      # folded into n_fail below
      while IFS= read -r l; do
        [ -n "$l" ] && fail_lines+=("FIXTURE $l")
      done < <(head -n -1 "$WORK/fixtures.txt")
    fi
    fx_fail="$(printf '%s' "$fx_summary" | sed -n 's/.*,\([0-9]*\) FAIL,\([0-9]*\) malformed.*/\1/p')"
    fx_bad="$(printf '%s' "$fx_summary" | sed -n 's/.*,\([0-9]*\) FAIL,\([0-9]*\) malformed.*/\2/p')"
    fx_fail="${fx_fail:-0}"; fx_bad="${fx_bad:-0}"
    n_fail=$((n_fail + fx_fail + fx_bad))
    fx_line=" / fixtures ${fx_summary#midcval-fixtures: }"
  fi
else
  fx_line=" / fixtures SKIP (--no-fixtures)"
fi

# THE FLIP PROBE (fixture-check's discipline, applied to the one rule a clean
# run cannot exercise): the verdict rule above fires only on a baseline that
# DISAGREES with the emit, so a green corpus says nothing about whether it
# works.  One artifact of THIS run, a one-row baseline claiming the OPPOSITE
# verdict, and this script's own exit code is the assertion — the same shape as
# a fixture's `# expect:` line, which is also a pin nothing else asserts.
# GATE_SWEEP_NO_PROBE=1 is the recursion guard the probe itself uses.
probe_note=""
if [ "${GATE_SWEEP_NO_PROBE:-0}" != "1" ] && [ -n "$probe_f" ]; then
  probe_name="$(basename "$probe_f" .ssa)"
  probe_st="$WORK/$probe_name.status"
  probe_v="$(sed -n '2p' "$probe_st" | sed 's/^last //')"
  probe_v="${probe_v%% *}"
  probe_counts="$(sed -n 's/^R\([0-9]*\) \([0-9]*\)$/\1 \2/p' "$probe_st" | awk '{v[$1]=$2} END{printf "%d %d %d %d %d", v[1]+0, v[2]+0, v[3]+0, v[5]+0, v[6]+0}')"
  case "$probe_v" in
    PASS) probe_opp="FAIL" ;;
    FAIL) probe_opp="PASS" ;;
    *)    probe_opp="" ;;
  esac
  if [ -z "$probe_opp" ]; then
    fail_lines+=("PROBE: $probe_name is '$probe_v', which has no opposite verdict to test the flip rule with")
    n_fail=$((n_fail+1))
  else
    printf '%s\n' "$probe_f" > "$WORK/probe-list.txt"
    printf '%s\t%s\t%s\n' "$probe_name" "$probe_counts" "$probe_opp" > "$WORK/probe-base.tsv"
    probe_out="$(GATE_SWEEP_NO_PROBE=1 bash "$0" --list "$WORK/probe-list.txt" \
        --baseline "$WORK/probe-base.tsv" --bin "$BIN" --no-fixtures 2>&1)"
    probe_rc=$?
    if [ "$probe_rc" -eq 1 ] && printf '%s\n' "$probe_out" | grep -q '^  FLIP '; then
      probe_note=" / flip-probe OK ($probe_name: baseline $probe_opp, artifact $probe_v)"
    else
      fail_lines+=("PROBE: the verdict-flip rule did NOT fire (baseline $probe_opp, artifact $probe_v, exit $probe_rc)")
      n_fail=$((n_fail+1))
      probe_note=" / flip-probe FAILED"
    fi
  fi
fi

echo "midcval-sweep: ${#artifacts[@]} artifacts (${n_il} IL, ${n_nonil} non-IL), jobs ${JOBS}, $((t1-t0)) s${fx_line}"
echo "  baseline $( [ -f "$BASE" ] && wc -l < "$BASE" || echo 0 ) entries — $( [ -f "$BASE" ] && basename "$BASE" || echo 'MISSING' )"
echo "  totals R1 ${tot_r1} R2 ${tot_r2} R3 ${tot_r3} R5 ${tot_r5} R6 ${tot_r6}"
for l in "${fail_lines[@]}"; do echo "  $l"; done
echo "  PASS ${n_pass} FAIL ${n_fail} MALFORMED ${n_malformed}"
[ -n "$probe_note" ] && echo "  $probe_note"
[ $((n_fail + n_malformed)) -eq 0 ]
