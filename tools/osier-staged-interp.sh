#!/usr/bin/env bash
# osier-staged-interp.sh — L1's ECONOMIC half, as one re-measurable command.
#
# THE DEMO: examples/research/staged-interp.  A GADT DSL (`StagedDsl.Expr env a`)
# and static programs as values of it, a STAGED INTERPRETER (`StagedGen.compile`)
# that cases over the static value at COMPILE time and emits the residual text
# through the `--stage` hook, and the GENERIC interpreter (`StagedDsl.eval`)
# over the SAME values as the baseline.  The residual's VARIABLE NAMES are the
# ROW LABELS the static programs carry (`answer5 x y = (x + y)`), which the
# gate's `stagedinterptext` row pins byte for byte; the gate also pins the
# behavioural half (both paths answer the same pinned line, twice-identical
# residual text).  THIS script prints the numbers the paper cites:
#
#   1. .ssa SIZE, staged vs twin, with the delta.  Read the caveat: both
#      artifacts carry the whole Mid runtime (emitted INTO the .ssa since Z6),
#      which is ~2.1 MB of each, so the interesting number is the delta, not
#      the ratio.  For a 511-node program the residual's adds cost about what
#      the interpreter and constructor code they replace cost — the staged
#      artifact is SMALLER but only by a few percent, and that is the honest
#      result at this scale.
#   2. WHICH CODE is in each .ssa: the staged artifact carries no `StagedDsl`
#      and no `StagedPrograms` symbol at all (the DSL, its constructors and
#      its `eval` are gone — they ran at compile time), the twin carries them.
#   3. WALL TIME per run, N >= 5 runs a side (default 7), median and range, for
#      the SAME workload: `benchIters` calls of a 511-node program over the
#      same input sequence.  The twin walks 511 nodes per call; the staged
#      residual is 511 straight-line adds.  The two binaries print the same
#      bytes or this script fails.
#
# WHAT THIS IS NOT: a claim that unrolling shrinks code.  It does not in
# general — a specialized residual is O(program size) while an interpreter is
# O(DSL size).  The win measured here is RUN time, and the size win is that the
# interpreter machinery is dead.
#
# USAGE (from the repo root):
#   tools/osier-staged-interp.sh
#   OSIER_STAGED_RUNS=15 tools/osier-staged-interp.sh     # more samples
#
# PREREQUISITES: osier-compiler/compiler.js (build.sh), vendor/qbe/qbe
# (make -C vendor/qbe), cc, and node.  Exit: 0 measured and agreeing,
# 1 a build/compile/run failure or a behaviour disagreement, 2 a prerequisite.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CDIR="$ROOT/osier-compiler"
SI="$ROOT/examples/research/staged-interp"
QBE="$ROOT/vendor/qbe/qbe"
RUNS="${OSIER_STAGED_RUNS:-7}"

case "$RUNS" in
  ''|*[!0-9]*) echo "osier-staged-interp: OSIER_STAGED_RUNS must be an integer (got '$RUNS')" >&2; exit 2;;
esac
[ "$RUNS" -ge 5 ] || { echo "osier-staged-interp: need at least 5 runs a side (got $RUNS)" >&2; exit 2; }

[ -f "$CDIR/compiler.js" ] || { echo "osier-staged-interp: $CDIR/compiler.js missing (run osier-compiler/build.sh)" >&2; exit 2; }
[ -x "$QBE" ] || { echo "osier-staged-interp: vendored qbe missing at $QBE (make -C vendor/qbe)" >&2; exit 2; }
command -v cc >/dev/null 2>&1 || { echo "osier-staged-interp: cc required" >&2; exit 2; }

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi

OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# ---- the two artifacts -------------------------------------------------------
# STAGED: one `--stage` invocation — the generator runs at compile time, its
# text is written into the staging dir and re-parsed/re-typechecked, then
# compiled together with StagedMain (which imports only the generated module).
( cd "$CDIR" && QBE_ENTRY=StagedMain.main OSIER_STAGE_DIR="$OUT/stage" \
    timeout 300 node run.js --stage StagedGen.emit core-libs/Staging.elm \
      "$SI/StagedDsl.elm" "$SI/StagedPrograms.elm" "$SI/StagedGen.elm" \
      -- "$SI/StagedMain.elm" "$OUT/staged.ssa" ) >"$OUT/staged.log" 2>&1 \
  || fail "the --stage invocation failed (log: $OUT/staged.log)"

# TWIN: the ordinary compile of the generic interpreter over the same values.
( cd "$CDIR" && QBE=1 QBE_ENTRY=StagedTwin.main \
    timeout 300 node run.js "$SI/StagedDsl.elm" "$SI/StagedPrograms.elm" \
      "$SI/StagedTwin.elm" "$OUT/twin.ssa" ) >"$OUT/twin.log" 2>&1 \
  || fail "the twin compile failed (log: $OUT/twin.log)"

for a in "$OUT/staged.ssa" "$OUT/twin.ssa"; do
  case "$(head -c 4 "$a" 2>/dev/null)" in
    "err "*) fail "$(basename "$a") is a refusal: $(cat "$a")";;
  esac
done

# ---- 1. artifact sizes -------------------------------------------------------
staged_bytes=$(wc -c < "$OUT/staged.ssa")
twin_bytes=$(wc -c < "$OUT/twin.ssa")
gen_bytes=$(wc -c < "$OUT/stage/StagedEmit.elm")
delta=$((staged_bytes - twin_bytes))

# ---- 2. which code is in each artifact --------------------------------------
# Occurrences of the DSL's own names. The staged .ssa must have NONE: the DSL
# type, its constructors and `eval` are compile-time code.  (`eval` alone is a
# bad probe — the runtime's own `Rt.evalEntry` contains it — so the mangled
# module-qualified names are used.)
sym() { grep -c "$2" "$1" 2>/dev/null || true; }
s_dsl=$(sym "$OUT/staged.ssa" 'StagedDsl')
s_prg=$(sym "$OUT/staged.ssa" 'StagedPrograms')
s_evl=$(sym "$OUT/staged.ssa" 'StagedDsl_x2eeval')
t_dsl=$(sym "$OUT/twin.ssa" 'StagedDsl')
t_prg=$(sym "$OUT/twin.ssa" 'StagedPrograms')
t_evl=$(sym "$OUT/twin.ssa" 'StagedDsl_x2eeval')
s_fns=$(sym "$OUT/staged.ssa" '^function ')
t_fns=$(sym "$OUT/twin.ssa" '^function ')

# ---- the two binaries --------------------------------------------------------
"$QBE" "$OUT/staged.ssa" > "$OUT/staged.s" || fail "qbe on the staged .ssa"
"$QBE" "$OUT/twin.ssa" > "$OUT/twin.s" || fail "qbe on the twin .ssa"
cc "$OUT/staged.s" "${PIE_FLAG[@]}" -o "$OUT/staged.bin" -lc -lm || fail "cc on the staged .s"
cc "$OUT/twin.s" "${PIE_FLAG[@]}" -o "$OUT/twin.bin" -lc -lm || fail "cc on the twin .s"

# ---- 3. behaviour first, then time ------------------------------------------
staged_line="$(timeout 120 "$OUT/staged.bin" StagedMain.main 2>&1)"
twin_line="$(timeout 120 "$OUT/twin.bin" StagedTwin.main 2>&1)"
[ "$staged_line" = "$twin_line" ] || fail "the two paths DISAGREE: staged[$staged_line] twin[$twin_line]"

# One run, timed with the shell's own clock (ns resolution via date).  The
# binary's first argument is the entry; nothing else is passed.
time_once() {
  local s e
  s=$(date +%s%N)
  "$1" "$2" >/dev/null 2>&1
  e=$(date +%s%N)
  echo $(( (e - s) / 1000 ))   # microseconds
}

staged_times=(); twin_times=()
for ((i=0;i<RUNS;i++)); do
  staged_times+=("$(time_once "$OUT/staged.bin" StagedMain.main)")
  twin_times+=("$(time_once "$OUT/twin.bin" StagedTwin.main)")
done

median() { printf '%s\n' "$@" | sort -n | awk '{a[NR]=$1} END {print (NR%2) ? a[(NR+1)/2] : int((a[NR/2]+a[NR/2+1])/2)}'; }
minmax() { printf '%s\n' "$@" | sort -n | awk 'NR==1{lo=$1} {hi=$1} END {printf "%d..%d", lo, hi}'; }
ms() { awk -v us="$1" 'BEGIN {printf "%.2f", us/1000}'; }

s_med=$(median "${staged_times[@]}"); t_med=$(median "${twin_times[@]}")

echo "== L1 staged-interp: the economic half =="
echo "repo      : $ROOT"
echo "workload  : 2000 calls of the 511-node benchProg (StagedPrograms.benchProg), same input sequence both sides"
echo "behaviour : staged == twin -> $staged_line"
echo
echo "-- 1. .ssa size (both artifacts carry the ~2.1 MB Mid runtime) --"
printf '  staged .ssa        %10d bytes\n' "$staged_bytes"
printf '  twin   .ssa        %10d bytes\n' "$twin_bytes"
printf '  delta (staged-twin)%9d bytes (%s%%)\n' "$delta" "$(awk -v d="$delta" -v t="$twin_bytes" 'BEGIN{printf "%.2f", 100*d/t}')"
printf '  generated module   %10d bytes  ($OUT/stage/StagedEmit.elm: the residual text)\n' "$gen_bytes"
echo
echo "-- 2. DSL machinery in the artifact (occurrences of its names) --"
printf '  staged : StagedDsl=%s StagedPrograms=%s StagedDsl.eval=%s  functions=%s\n' "$s_dsl" "$s_prg" "$s_evl" "$s_fns"
printf '  twin   : StagedDsl=%s StagedPrograms=%s StagedDsl.eval=%s  functions=%s\n' "$t_dsl" "$t_prg" "$t_evl" "$t_fns"
echo
echo "-- 3. wall time per run (us), $RUNS runs a side, same workload --"
printf '  staged : %s\n' "${staged_times[*]}"
printf '  twin   : %s\n' "${twin_times[*]}"
printf '  median : staged %s ms (%s)  twin %s ms (%s)\n' \
  "$(ms "$s_med")" "$(minmax "${staged_times[@]}")" \
  "$(ms "$t_med")" "$(minmax "${twin_times[@]}")"
printf '  ratio  : twin/staged = %sx\n' "$(awk -v t="$t_med" -v s="$s_med" 'BEGIN { if (s>0) printf "%.1f", t/s; else print "n/a" }')"
echo
echo "reproduce: tools/osier-staged-interp.sh"
