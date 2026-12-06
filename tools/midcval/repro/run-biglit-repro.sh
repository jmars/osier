#!/usr/bin/env bash
# run-biglit-repro.sh — THE REAL-DEFUN REPRODUCER, SEED-LESS (ITEM D).
#
# WHAT THIS ASKS.  Ledger #315's first real validator row is a byte cursor inside
# `Mid.RtLayout.bigLiteralFitsFixnum` (osier-compiler/src/Mid/RtLayout.elm:1458,
# EXPOSED at :23): `%t141 = add %t132, 1` is stored into a slot the `live` bump
# covers, where `%t132` is a heap byte pointer.  The MECHANISM is proven by
# run-cursor-repro.sh (ledger #360).  This script asks the next question, with
# NO seed and NO 58-minute `--freeze`:
#
#   does the REAL defun, on the REAL compiler's emit, ever leave that cursor in
#   a scanned slot across a collection — and if it runs clean, exactly why?
#
# HOW.  tools/midcval/repro/BigLitRepro.elm is compiled as a PROGRAM that
# imports `Mid.RtLayout` and calls the defun in an allocation-heavy loop, so the
# emit contains the real `q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum`.  The
# script then
#
#   1. emits it with the MAIN checkout's compiler (read-only; compiler.js is
#      gitignored and a fresh worktree has none) against THIS tree's
#      `src/Mid/RtLayout.elm`;
#   2. runs `midcval` on the emit and requires the R2 rows for that defun to be
#      PRESENT — that is the premise (if they are absent the emit differs from
#      the seed's and the run would not be about this defun);
#   3. builds it with the gate's own line (`vendor/qbe/qbe` then
#      `cc x.s -o bin -lc -lm` — ZIGHOST Z6 emits the runtime INTO the .ssa, so
#      there is no runtime object to link);
#   4. runs the CONTROL (the same binary at QBE_HEAP_MB=64, few scavenges) and
#      the tiny-heap ARMS (16 MB and 8 MB, many scavenges), recording each exit
#      code, stdout, `midgc: c=` collect count and any die text verbatim;
#   5. prints, from the emit itself, what every scanned slot holds at every
#      collecting call in the defun — the answer to "why" when an arm is clean.
#
# The correct answer is 2000 (2000 iterations, the zero-padded literal fits and
# 2^60 + 1 does not), so a wrong answer is visible without a golden file.
#
# USAGE
#   tools/midcval/repro/run-biglit-repro.sh              # items 1-5, ~10 s
#   tools/midcval/repro/run-biglit-repro.sh --path2      # + the selfhost arm
#   OSIER_ROOT=<checkout with compiler.js> WORK=<scratch> HEAP_MB=16 \
#     tools/midcval/repro/run-biglit-repro.sh
#
# EXIT: 0 = every arm clean (a FINDING, not a failure — README.md says what it
#           means and why);
#       1 = a tiny-heap arm died while the control was clean (the hazard is
#           real on the real defun);
#       2 = HARNESS error (a missing tool, the emit failed, the premise absent,
#           an arm that TIMED OUT (exit 124 — an inconclusive run is not a
#           verdict), or the control not clean — no verdict is reported).
#
# Nothing is committed and nothing is written outside $WORK (default
# /tmp/midcval-biglit-repro); the main checkout is only READ.
set -u

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OSIER_ROOT="${OSIER_ROOT:-/workspace}"
WORK="${WORK:-/tmp/midcval-biglit-repro}"
FIXTURE="$ROOT/tools/midcval/repro/BigLitRepro.elm"
ENTRY="BigLitRepro.main"
DEFUN='q_Mid_x2eRtLayout_x2ebigLiteralFitsFixnum'
RTLAYOUT="$ROOT/osier-compiler/src/Mid/RtLayout.elm"
HEAP_MB="${HEAP_MB:-16}"
HEAP_MB2="${HEAP_MB2:-8}"
CONTROL_MB="${CONTROL_MB:-64}"
RUN_TIMEOUT="${RUN_TIMEOUT:-300}"
EXPECT="2000"
PATH2=0
PATH2_N="${PATH2_N:-1000}"
PATH2_MB="${PATH2_MB:-16}"
PATH2_TIMEOUT="${PATH2_TIMEOUT:-1800}"

for a in "$@"; do
  case "$a" in
    --path2) PATH2=1 ;;
    -h|--help) sed -n '2,50p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "run-biglit-repro: unknown argument '$a'" >&2; exit 2 ;;
  esac
done

die() { echo "run-biglit-repro: $*" >&2; exit 2; }

# ---------------------------------------------------------------- prerequisites
command -v node >/dev/null 2>&1 || die "node not found"
command -v cc   >/dev/null 2>&1 || die "cc not found"

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi
[ -f "$FIXTURE" ]  || die "no fixture: $FIXTURE"
[ -f "$RTLAYOUT" ] || die "no RtLayout module: $RTLAYOUT"
COMPILER_DIR=""
for d in "$ROOT/osier-compiler" "$OSIER_ROOT/osier-compiler"; do
  [ -f "$d/compiler.js" ] && [ -f "$d/run.js" ] && { COMPILER_DIR="$d"; break; }
done
[ -n "$COMPILER_DIR" ] || \
  die "no compiler.js under $ROOT/osier-compiler or $OSIER_ROOT/osier-compiler (build the stock compiler once: osier-compiler/build.sh)"
QBE=""
for q in "$ROOT/vendor/qbe/qbe" "$OSIER_ROOT/vendor/qbe/qbe"; do
  [ -x "$q" ] && { QBE="$q"; break; }
done
[ -n "$QBE" ] || die "no vendored qbe (looked at \$ROOT/vendor/qbe/qbe and \$OSIER_ROOT/vendor/qbe/qbe)"
VAL="${MIDCVAL_BIN:-$ROOT/lean/.lake/build/bin/midcval}"
mkdir -p "$WORK" || die "cannot create $WORK"

# ---------------------------------------------------------------- 1. the emit
echo "== emit: $FIXTURE ($ENTRY) + $RTLAYOUT -> $WORK/biglit.ssa"
# The emit's PROVENANCE is the compiler.js actually used, not a commit id: the
# file is gitignored and built from whatever tree the checkout holds.
echo "   compiler: $COMPILER_DIR/compiler.js sha256=$(sha256sum "$COMPILER_DIR/compiler.js" | cut -d' ' -f1)"
( cd "$COMPILER_DIR" && QBE=1 QBE_ENTRY="$ENTRY" node run.js "$FIXTURE" "$RTLAYOUT" "$WORK/biglit.ssa" ) \
  > "$WORK/emit.log" 2>&1 || { sed 's/^/  | /' "$WORK/emit.log" >&2; die "the emit failed (see $WORK/emit.log)"; }
[ -s "$WORK/biglit.ssa" ] || die "the emit produced no .ssa"
case "$(head -c 4 "$WORK/biglit.ssa")" in
  "err "*) die "the compiler refused the fixture: $(cat "$WORK/biglit.ssa")" ;;
esac

# --------------------------------------------------- 2. the premise: R2 present
# The premise is NOT "the emit is unsafe" — it is "this emit contains the defun
# the seed's rows were about, and the validator still reports R2 rows on it".
# Without it the runtime arms would be measuring some other program.
echo
PREMISE=skipped
if [ -x "$VAL" ]; then
  PREMISE=checked
  echo "== premise: midcval on $WORK/biglit.ssa — R2 rows naming \$$DEFUN"
  "$VAL" "$WORK/biglit.ssa" > "$WORK/biglit.val" 2>&1
  N_R2="$(grep -c "^R2 $DEFUN " "$WORK/biglit.val" || true)"
  echo "  R2 rows: $N_R2"
  grep "^R2 $DEFUN " "$WORK/biglit.val" | head -4 | sed 's/^/    /'
  [ "$N_R2" -gt 0 ] || die "PREMISE ABSENT: the validator reports no R2 row for \$$DEFUN on this emit — the emit differs from the seed's, and no runtime arm below would be about this defun.  (Full validator output: $WORK/biglit.val)"
  echo "  (all rows: $WORK/biglit.val — note the SLOT each names; see README.md)"
else
  echo "== premise: SKIPPED — no validator at $VAL"
  echo "   build it first: export PATH=\"\$HOME/.elan/bin:\$PATH\" && cd lean && lake build MidcvalLib midcval"
  echo "   the runtime arms below are still meaningful, but the premise is NOT CHECKED —"
  echo "   this run therefore ends with exit 2 and NO VERDICT (see the exit contract above)"
fi

# ---------------------------------------------------------------- 3. the build
echo
echo "== build: $QBE -> .s; cc -o biglit -lc -lm"
"$QBE" "$WORK/biglit.ssa" > "$WORK/biglit.s" 2> "$WORK/biglit.qbe.err" || {
  sed 's/^/  | /' "$WORK/biglit.qbe.err" >&2; die "qbe failed on the emit"; }
cc "$WORK/biglit.s" "${PIE_FLAG[@]}" -o "$WORK/biglit" -lc -lm 2> "$WORK/biglit.cc.err" || {
  sed 's/^/  | /' "$WORK/biglit.cc.err" >&2; die "cc failed on the .s"; }

# ------------------------------------------------------------------ 4. the runs
run_one() { # <tag> <heap-mb>
  QBE_MIDGC_STATS=1 QBE_HEAP_MB="$2" timeout "$RUN_TIMEOUT" "$WORK/biglit" "$ENTRY" \
    > "$WORK/$1.out" 2> "$WORK/$1.err"
  echo "$?"
}
collects() { grep -c '^midgc: c=' "$WORK/$1.err" 2>/dev/null || true; }
die_lines() { grep -aE 'qbe-rt: |midgc: .*(out of memory|POISON|unknown)' "$WORK/$1.err" 2>/dev/null | head -3; }

echo
echo "== run: control ${CONTROL_MB} MB, arms ${HEAP_MB} MB and ${HEAP_MB2} MB (QBE_MIDGC_STATS=1)"
CTL_RC="$(run_one control "$CONTROL_MB")"
A1_RC="$(run_one arm16 "$HEAP_MB")"
A2_RC="$(run_one arm8 "$HEAP_MB2")"

report() { # <tag> <label> <rc> <mb>
  printf '  %-8s %-30s exit=%s  stdout=%s  collects=%s\n' \
    "$1" "$2" "$3" "$(tr '\n' ' ' < "$WORK/$1.out" | sed 's/ *$//' | cut -c1-40)" "$(collects "$1")"
  die_lines "$1" | sed 's/^/           die: /'
}
report control "same binary, ${CONTROL_MB} MB (CONTROL)" "$CTL_RC"
report arm16   "same binary, ${HEAP_MB} MB" "$A1_RC"
report arm8    "same binary, ${HEAP_MB2} MB" "$A2_RC"

# ------------------------------------------ 5. what the slots hold at the calls
# The "why" when an arm is clean: for every collecting call inside the defun,
# the `live` window and the last store to each slot in it (a straight-line walk
# of the emitted text — the emit is a linear listing per block, and every block
# here is joined explicitly, so this reads the same order the collector does).
if command -v python3 >/dev/null 2>&1; then
  echo
  echo "== scanned slots at every collecting call in \$$DEFUN (from the emit)"
  python3 - "$WORK/biglit.ssa" "$DEFUN" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
name = sys.argv[2]
hdr = 'function l $%s(l %%a0) {' % name
i = src.find(hdr)
if i < 0:
    print('  (defun not found in the emit)'); sys.exit(0)
j = src.find('\n}\n', i) + 3
lines = src[i:j].splitlines()
last, live = {}, None
for n, l in enumerate(lines):
    s = l.strip()
    m = re.match(r'storel (-?\d+), %lp$', s)
    if m:
        live = int(m.group(1))
    m = re.match(r'(?:storel|storew|storeb) (-?\d+|%\w+), (%s\d+)$', s)
    if m:
        last[m.group(2)] = s
    m = re.match(r'blit (%s\d+|%\w+), (%s\d+), (\d+)$', s)
    if m:
        last[m.group(2)] = s
    if 'call $' not in s:
        continue
    window = 'n/a (no bump)'
    if live is not None:
        def slot(k):
            return '%s' + str(k)
        window = ', '.join('%s<-%s' % (slot(k), last.get(slot(k), '(prologue)')) for k in range(live))
    print('  line %-4d live=%-2s %s' % (n, live, s))
    print('       window: %s' % window)
PY
fi

# --------------------------------------------------------- 6. the selfhost arm
if [ "$PATH2" = 1 ]; then
  echo
  echo "== path 2: the real selfhost binary on $PATH2_N big literals at ${PATH2_MB} MB"
  BIN="${QBE_BOOTSTRAP_BIN:-$OSIER_ROOT/out/bin/qbe-bootstrap}"
  if [ ! -x "$BIN" ]; then
    echo "  SKIPPED — no selfhost binary at $BIN (it is a release artifact: tools/qbe-bootstrap.sh)"
  else
    python3 - "$WORK/biglit-src.elm" "$PATH2_N" <<'PY'
import sys
n = int(sys.argv[2])
lits = [str(1152921504606846976 + i) for i in range(1, n + 1)]
open(sys.argv[1], 'w').write(
    'module BigLitSrc exposing (main)\n\n\nmain =\n    total %s\n\n\n'
    'total ns =\n    case ns of\n        [] ->\n            0\n\n'
    '        n :: rest ->\n            n + total rest\n'
    % ('[ ' + ', '.join(lits) + ' ]'))
PY
    printf '%s\n-> %s\n' "$WORK/biglit-src.elm" "$WORK/biglit-src.p2.ssa" > "$WORK/p2.manifest"
    # The compiler reads its corpus from `osier-compiler/` RELATIVE TO ITS CWD,
    # so it runs from the checkout root — and writes only into $WORK.
    ( cd "$OSIER_ROOT" && AOTRUN_ARGV=1 QBE_HEAP_MB="$PATH2_MB" QBE_MIDGC_STATS=1 \
        timeout "$PATH2_TIMEOUT" "$BIN" NativeMain.main --ssa BigLitSrc.main "$WORK/p2.manifest" ) \
      > "$WORK/p2.log" 2>&1
    P2_RC=$?
    echo "  exit=$P2_RC  collects=$(grep -c '^midgc: c=' "$WORK/p2.log" || true)  output=$(stat -c %s "$WORK/biglit-src.p2.ssa" 2>/dev/null || echo none) bytes"
    grep -aE 'qbe-rt: |elmc: |midgc: .*(out of memory|POISON)' "$WORK/p2.log" | tail -3 | sed 's/^/    /'
    if [ "$P2_RC" != 0 ]; then
      echo "  PATH 2: the selfhost compiler exited $P2_RC (124 = the ${PATH2_TIMEOUT}s timeout, not a verdict)"
    fi
  fi
fi

# ----------------------------------------------------------------- 7. the verdict
echo
if [ "$CTL_RC" != 0 ]; then
  echo "HARNESS: the CONTROL is not clean (exit=$CTL_RC) — the measurement is void, not a finding"
  exit 2
fi
if [ "$(cat "$WORK/control.out" 2>/dev/null)" != "$EXPECT" ]; then
  echo "HARNESS: the CONTROL printed '$(cat "$WORK/control.out" 2>/dev/null)', expected '$EXPECT' — the fixture's answer moved"
  exit 2
fi
BAD=0
TIMEOUT=0
for t in arm16 arm8; do
  case "$t" in arm16) rc="$A1_RC" ;; *) rc="$A2_RC" ;; esac
  if [ "$rc" = 124 ]; then
    TIMEOUT=1
    echo "INCONCLUSIVE: $t hit the timeout (RUN_TIMEOUT=${RUN_TIMEOUT}) (exit=124) — a timeout is not a die and not a clean run."
  elif [ "$rc" != 0 ]; then
    BAD=1
    echo "REPRODUCED: $t died (exit=$rc) while the control was clean — the REAL defun reaches the byte-cursor hazard.  Die text above is the runtime's own."
  elif [ "$(cat "$WORK/$t.out" 2>/dev/null)" != "$EXPECT" ]; then
    BAD=1
    echo "WRONG ANSWER: $t exited 0 but printed '$(cat "$WORK/$t.out" 2>/dev/null)' (expected '$EXPECT') — a miscompile, not a die."
  fi
done
if [ "$BAD" = 1 ]; then
  [ "$TIMEOUT" = 1 ] && echo "  (the other arm is INCONCLUSIVE above; the finding stands on the arm that exited.)"
  exit 1
fi
if [ "$TIMEOUT" = 1 ]; then
  echo "HARNESS: an arm timed out, so no verdict is reported — raise RUN_TIMEOUT (now ${RUN_TIMEOUT}) and re-run, or read the arm's output as a partial measurement only."
  exit 2
fi
if [ "$PREMISE" != checked ]; then
  echo "HARNESS: the PREMISE was SKIPPED (no executable validator at $VAL) — the runtime arms ran, but nothing tied them to \$$DEFUN, so no verdict is reported.  Build the validator and re-run: export PATH=\"\$HOME/.elan/bin:\$PATH\" && (cd lean && lake build MidcvalLib midcval)"
  exit 2
fi
echo "VERDICT: ALL CLEAN — the real defun runs to the right answer under $(collects arm16) and $(collects arm8) collections."
echo "  That is a FINDING, not a pass: README.md's ITEM D section says exactly why (it is the emit's slot"
echo "  assignment, printed above — not the heap pressure).  Do not tune the loop toward a crash."
exit 0
