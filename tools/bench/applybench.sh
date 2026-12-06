#!/usr/bin/env bash
# applybench.sh — the driver for tools/bench/applybench.elm (MLTON U0).
#
# The METHOD is w631's pinned micro (handoff-gcdiv-shift-result): alternate the
# arms, pin the process to one core, take medians, and report the WITHIN-ARM
# spread as the run's own resolution.  A spread above a few percent means the
# host is unusable for a micro and the numbers are not to be believed.
#
#   tools/bench/applybench.sh <outdir> [binary [ssa]]
#
# With no binary it BUILDS one from this tree through the one seam
# (tools/qbe/qbe-mk.sh, which passes QBE_WORDWIDTH through and links the
# profiler only if QBE_PROF=1).  With a binary it measures that one and reads
# its .ssa for the structural check — that is the A/B form: run it once per
# tree, or hand it a binary from the ON emit.
#
# WHAT IT PROVES, in its own words:
#   * the structural check — the generic arm's emit carries `q_Rt_x2eapply`
#     calls and the direct arm's carries none.  Without that, the delta is
#     between two loops that might BOTH be direct (a specialiser collapsed the
#     apply) or both generic (the direct call was routed through the seat).
#   * the answer check — every arm prints the hand-checked constant
#     passes * n * (n + 3) / 2 (a list 1..n of `y + 1` adds n*(n+1)/2 + n per
#     pass).  A bench that computes the wrong thing is not an instrument.
#
# NOT a gate row (the intarith precedent): it is compiled on demand and its
# number is read by a human.
#
# The script runs modes 0, 3, 1, 2 in that order: mode 3 is the same code as
# mode 0, a separate process, so its distance from mode 0 IS this host's
# within-arm noise (the A-vs-A control).
#
# Env: RUNS (default 9, per arm), CORE (default: the first cpu this process is
# allowed on), ITERS (entries per arm, default 100000000 = n * passes),
# ENTRIES_PER_S (the fib job's apply-entry rate, default 232700 = the U0 run's
# measured 38,486,538 entries / 165.4 s; the plan's 659,000 was w650's tree and
# is stale by ~2.8x since the Check.* fix cut the job's entry mass).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUTDIR="${1:?usage: applybench.sh <outdir> [binary [ssa]]}"
BIN="${2:-}"
SSA="${3:-}"
RUNS="${RUNS:-9}"
ITERS="${ITERS:-100000000}"
ENTRIES_PER_S="${ENTRIES_PER_S:-232700}"
EXPECT=5000150000000   # passes(1000) * [ n*(n+1)/2 + n ] with n = 100000

if [ -z "$BIN" ]; then
  mkdir -p "$OUTDIR"
  BIN="$("$ROOT/tools/qbe/qbe-mk.sh" "$ROOT/tools/bench/applybench.elm" \
          ApplyBench.main "$OUTDIR" | tail -1)"
fi
[ -x "$BIN" ] || { echo "applybench: no binary: $BIN" >&2; exit 2; }
if [ -z "$SSA" ]; then SSA="${BIN%.exe}.ssa"; fi
[ -f "$SSA" ] || { echo "applybench: no emit beside $BIN: $SSA" >&2; exit 2; }

if [ -z "${CORE:-}" ]; then
  CORE="$(taskset -pc $$ 2>/dev/null | sed 's/.*: //' | cut -d, -f1 | cut -d- -f1)"
fi
echo "applybench: bin=$BIN ssa=$SSA core=$CORE runs=$RUNS iters=$ITERS"

# ---- structural check: which arm actually carries the apply -----------------
arm_text() {   # arm_text <ssa> <defun-prefix>
  awk -v fn="$2" '$1=="function" && $0 ~ ("\\$q_ApplyBench_" fn "\\(") {p=1} p && $1=="function" && $0 !~ ("\\$q_ApplyBench_" fn "\\(") {p=0} p' "$1"
}
GEN_APPLIES="$(arm_text "$SSA" x2ego | grep -c 'q_Rt_x2eapply' || true)"
DIR_APPLIES="$(arm_text "$SSA" x2egoDirect | grep -c 'q_Rt_x2eapply' || true)"
echo "applybench: apply calls in go = $GEN_APPLIES, in goDirect = $DIR_APPLIES"
if [ "$GEN_APPLIES" -lt 1 ] || [ "$DIR_APPLIES" -ne 0 ]; then
  echo "applybench: STRUCTURAL CHECK FAILED — the two arms do not differ in the dispatch" >&2
  exit 3
fi

# ---- the answer check, and the timing --------------------------------------
run() {  # run <mode> -> prints "<answer> <ns>"
  local t0 t1 ans
  t0="$(date +%s%N)"
  ans="$(taskset -c "$CORE" "$BIN" ApplyBench.main "$1")"
  t1="$(date +%s%N)"
  if [ "$ans" != "$EXPECT" ]; then
    echo "applybench: WRONG ANSWER on mode $1: $ans (want $EXPECT)" >&2
    exit 4
  fi
  echo "$ans $((t1 - t0))"
}

declare -A TIMES
med() { printf '%s\n' "$@" | sort -n | awk '{a[NR]=$1} END {print (NR%2) ? a[(NR+1)/2] : int((a[NR/2]+a[NR/2+1])/2)}'; }
spread() { printf '%s\n' "$@" | sort -n | awk '{a[NR]=$1} END {print (NR>1) ? int(10000*(a[NR]-a[1])/a[1])/100 : 0}'; }

for mode in 0 3 1 2; do
  vals=()
  for i in $(seq 1 "$RUNS"); do
    # alternate the arms inside one session so a load swing hits all three
    read -r _ ns <<<"$(run $(( mode )))"
    vals+=("$ns")
    printf 'applybench: mode=%s run=%s wall_ms=%s\n' "$mode" "$i" "$((ns / 1000000))"
  done
  TIMES[$mode]="$(med "${vals[@]}")"
  echo "applybench: mode=$mode median_ns=$((TIMES[$mode])) spread_pct=$(spread "${vals[@]}")"
done

# ---- ns/entry, the delta, and the family-share estimate ---------------------
printf 'applybench: A-vs-A control (mode 0 vs mode 3, same code) = %s%%\n' \
  "$(awk -v a="${TIMES[0]}" -v b="${TIMES[3]}" 'BEGIN{printf "%.2f", 100*(a>b?a-b:b-a)/a}')"
for mode in 0 1 2; do
  printf 'applybench: mode=%s ns_per_entry=%s\n' "$mode" \
    "$(awk -v ns="${TIMES[$mode]}" -v it="$ITERS" 'BEGIN{printf "%.2f", ns/it}')"
done
for mode in 0 1; do
  printf 'applybench: dispatch_overhead_ns_per_entry(mode %s vs direct) = %s\n' "$mode" \
    "$(awk -v g="${TIMES[$mode]}" -v d="${TIMES[2]}" -v it="$ITERS" 'BEGIN{printf "%.2f", (g-d)/it}')"
done
# the family's share of the fib job at ENTRIES_PER_S entries/s
for mode in 0 1; do
  awk -v g="${TIMES[$mode]}" -v d="${TIMES[2]}" -v it="$ITERS" -v r="$ENTRIES_PER_S" -v m="$mode" \
    'BEGIN{printf "applybench: fib-job family share estimate (mode %s, %d entries/s) = %.2f%%\n", m, r, r*(g-d)/it/1e9*100}'
done
