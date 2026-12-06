#!/usr/bin/env bash
# run-cursor-repro.sh — THE BYTE-CURSOR MECHANISM REPRODUCER (ledger #315).
#
# WHAT THIS PROVES, AND WHAT IT DOES NOT.  It takes a REAL emit (the committed
# fixture tools/qbe/fixtures/midgc-reclaim.elm, which allocates ~192 MB against
# a 16 MB heap so the collector runs 30 times), builds it, and runs it: the
# CONTROL is clean.  It then patches ONE copy of the same .ssa — three
# instructions, in one native-frame defun — so that a slot the `live` bump
# covers holds a heap BYTE CURSOR (an interior address whose low three bits are
# `...001`) at the next collecting call, and runs that.  A crash/die on the
# patched binary with the control clean is the hazard being REAL: `Rt.gcScavValue`
# (osier-compiler/runtime.mid:6983-7003, the word arm) reads `v & 7`, follows
# tag 1 as a heap pointer and dies on tag 7 (the poison).  The patch is
# SYNTHETIC on purpose: this unit proves the MECHANISM, not an emitter defect —
# the emitter's own emit is clean (see README.md).
#
# THE PATCH (exactly this, after `storel %t11, %s3` in $q_MidgcReclaim_x2ebuild
# @else_1, where `live = 5` already covers slots 0..4 and `%t11` is the
# recursive `build` result — a genuine young cons cell, tag `...001`):
#
#	%curs0 =l and %t11, -8      # the payload base of the object
#	%curs1 =l add %curs0, 9     # +8 into the body, +1 tag: an interior cursor
#	storel %curs1, %s0          # into a slot `storel 5, %lp` covers
#
# `%s0` is written by the defun's own `storel %t12, %s0` AFTER the next
# collecting call and read only at @ret, so the patch changes no value the
# program computes — the only thing that can observe it is the scan.
#
# A SECOND CONTROL, same three instructions with the tag CLEARED (`+8`, tag
# `...000`): if that one dies too, the cause is the added instructions and not
# the tag, and the run says so.
#
# USAGE
#   tools/midcval/repro/run-cursor-repro.sh          # from anywhere
#   OSIER_ROOT=<checkout with compiler.js> WORK=<scratch dir> HEAP_MB=16 \
#     tools/midcval/repro/run-cursor-repro.sh
#
# EXIT: 0 = the control AND the patched binary are both clean (a FINDING, not a
#           failure: the hazard did not manifest — see README.md);
#       1 = the patched binary died and the control was clean (the hazard is
#           real and reproducible);
#       2 = HARNESS error (a missing tool, the emit failed, the patch did not
#           apply, the control was not clean — no verdict is reported).
#
# Nothing is committed and nothing is written outside $WORK (default
# /tmp/midcval-cursor-repro): the .ssa files and the binaries are regenerated
# on every run, and the main checkout is only READ (its compiler.js is
# gitignored and a fresh worktree has none).
set -u

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OSIER_ROOT="${OSIER_ROOT:-/workspace}"
WORK="${WORK:-/tmp/midcval-cursor-repro}"
FIXTURE="$ROOT/tools/qbe/fixtures/midgc-reclaim.elm"
ENTRY="${ENTRY:-MidgcReclaim.main}"
HEAP_MB="${HEAP_MB:-16}"
DEFUN='$q_MidgcReclaim_x2ebuild'
# The recursion is 500 deep per batch and the batches are 4000, so a collection
# inside `build` is guaranteed; the timeout is a wedge guard, not a budget.
RUN_TIMEOUT="${RUN_TIMEOUT:-300}"

die() { echo "run-cursor-repro: $*" >&2; exit 2; }

# ---------------------------------------------------------------- prerequisites
command -v node >/dev/null 2>&1 || die "node not found"
command -v cc   >/dev/null 2>&1 || die "cc not found"

# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi
command -v python3 >/dev/null 2>&1 || die "python3 not found"
[ -f "$OSIER_ROOT/osier-compiler/compiler.js" ] || \
  die "no compiler.js under OSIER_ROOT=$OSIER_ROOT (set OSIER_ROOT to the main checkout)"
[ -f "$OSIER_ROOT/osier-compiler/run.js" ] || \
  die "no run.js under OSIER_ROOT=$OSIER_ROOT"
[ -f "$FIXTURE" ] || die "no fixture: $FIXTURE"
QBE=""
for q in "$ROOT/vendor/qbe/qbe" "$OSIER_ROOT/vendor/qbe/qbe"; do
  [ -x "$q" ] && { QBE="$q"; break; }
done
[ -n "$QBE" ] || die "no vendored qbe (looked at \$ROOT/vendor/qbe/qbe and \$OSIER_ROOT/vendor/qbe/qbe)"
mkdir -p "$WORK" || die "cannot create $WORK"

# ---------------------------------------------------------------- 1. the emit
echo "== emit: $FIXTURE ($ENTRY) -> $WORK/base.ssa"
( cd "$OSIER_ROOT/osier-compiler" && QBE=1 QBE_ENTRY="$ENTRY" node run.js "$FIXTURE" "$WORK/base.ssa" ) \
  > "$WORK/emit.log" 2>&1 || { sed 's/^/  | /' "$WORK/emit.log" >&2; die "the emit failed (see $WORK/emit.log)"; }
[ -s "$WORK/base.ssa" ] || die "the emit produced no .ssa"
case "$(head -c 4 "$WORK/base.ssa")" in
  "err "*) die "the compiler refused the fixture: $(cat "$WORK/base.ssa")" ;;
esac

# build_ssa <src.ssa> <out-binary>
build_ssa() {
  "$QBE" "$1" > "${1%.ssa}.s" 2> "${1%.ssa}.qbe.err" || {
    sed 's/^/  | /' "${1%.ssa}.qbe.err" >&2
    return 1
  }
  cc "${1%.ssa}.s" "${PIE_FLAG[@]}" -o "$2" -lc -lm 2> "${1%.ssa}.cc.err" || {
    sed 's/^/  | /' "${1%.ssa}.cc.err" >&2
    return 1
  }
}

# patch_ssa <src.ssa> <dst.ssa> <increment>
# The three instructions above, with the tag set by <increment> (9 = tag 1, the
# hazard; 8 = tag 0, the same instructions with the tag cleared).  The anchor is
# checked for uniqueness INSIDE the named defun: an emit that moved is a
# harness error, never a silent patch somewhere else.
patch_ssa() {
  python3 - "$1" "$2" "$DEFUN" "$3" <<'PY' || return 1
import sys
src_path, dst_path, defun, inc = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
src = open(src_path).read()
header = 'function l %s(l %%a0) {' % defun
n_fn = src.count(header)
if n_fn != 1:
    sys.exit('the defun %r appears %d times (want 1)' % (header, n_fn))
i = src.index(header)
j = src.index('\n}\n', i)
body = src[i:j]
anchor = '\tstorel %t11, %s3\n'
n = body.count(anchor)
if n != 1:
    sys.exit('the anchor appears %d times inside %s (want 1)' % (n, defun))
k = body.index(anchor) + len(anchor)
ins = ('\t%%curs0 =l and %%t11, -8\n'
       '\t%%curs1 =l add %%curs0, %s\n'
       '\tstorel %%curs1, %%s0\n') % inc
open(dst_path, 'w').write(src[:i] + body[:k] + ins + body[k:] + src[j:])
PY
}

# run_one <binary> <tag>
run_one() {
  local bin="$1" tag="$2"
  QBE_MIDGC_STATS=1 QBE_HEAP_MB="$HEAP_MB" timeout "$RUN_TIMEOUT" "$bin" "$ENTRY" \
    > "$WORK/$tag.out" 2> "$WORK/$tag.err"
  echo "$?"
}

collects() { grep -c '^midgc: c=' "$WORK/$1.err" 2>/dev/null || true; }
# The die lines are the runtime's own words, never a summary of them.
die_lines() { grep -aE 'qbe-rt: |midgc: .*(out of memory|POISON|unknown)' "$WORK/$1.err" 2>/dev/null | head -3; }

# ------------------------------------------------------------- 2. the control
echo "== build control: base.ssa"
build_ssa "$WORK/base.ssa" "$WORK/base" || die "the control did not build"

# ------------------------------------------------------------- 3. the patches
echo "== patch: cursor.ssa (tag 1, the hazard) and tag0.ssa (tag 0, same instructions)"
patch_ssa "$WORK/base.ssa" "$WORK/cursor.ssa" 9 || die "the cursor patch did not apply (the emit moved?)"
patch_ssa "$WORK/base.ssa" "$WORK/tag0.ssa"   8 || die "the tag-0 patch did not apply (the emit moved?)"
echo "== build cursor.ssa"
build_ssa "$WORK/cursor.ssa" "$WORK/cursor" || die "the patched binary did not build"
echo "== build tag0.ssa"
build_ssa "$WORK/tag0.ssa" "$WORK/tag0" || die "the tag-0 twin did not build"

# ------------------------------------------------------------------ 4. the runs
echo
echo "== run (QBE_HEAP_MB=$HEAP_MB, QBE_MIDGC_STATS=1)"
CTL_RC="$(run_one "$WORK/base" control)"
CUR_RC="$(run_one "$WORK/cursor" cursor)"
T0_RC="$(run_one "$WORK/tag0" tag0)"

report() { # <tag> <label>
  local tag="$1" label="$2" rc
  case "$tag" in control) rc="$CTL_RC" ;; cursor) rc="$CUR_RC" ;; tag0) rc="$T0_RC" ;; esac
  printf '  %-8s %-26s exit=%s  stdout=%s  collects=%s\n' \
    "$tag" "$label" "$rc" "$(tr '\n' ' ' < "$WORK/$tag.out" | sed 's/ *$//' | cut -c1-60)" "$(collects "$tag")"
  die_lines "$tag" | sed 's/^/           die: /'
}
report control "unpatched (CONTROL)"
report tag0    "same 3 instrs, tag 0"
report cursor  "same 3 instrs, tag 1 (HAZARD)"

# The validator's own reading of the patched text, when one is built: it says
# the cursor sits in a slot the `live` bump covers at a collecting call, which
# is the premise the runtime run then exercises.  Never fatal.
VAL="${MIDCVAL_BIN:-$ROOT/lean/.lake/build/bin/midcval}"
if [ -x "$VAL" ]; then
  echo
  echo "== validator (informational): R2 rows naming $DEFUN"
  for t in base cursor tag0; do
    n=$("$VAL" "$WORK/$t.ssa" 2>/dev/null | grep -c "^R2 q_MidgcReclaim_x2ebuild ")
    echo "  $t: $n R2 row(s) in $DEFUN"
    "$VAL" "$WORK/$t.ssa" 2>/dev/null | grep "^R2 q_MidgcReclaim_x2ebuild " | sed 's/^/      /'
  done
fi

# ----------------------------------------------------------------- 5. the verdict
echo
if [ "$CTL_RC" != 0 ]; then
  echo "HARNESS: the CONTROL is not clean (exit=$CTL_RC) — the measurement is void, not a finding"
  exit 2
fi
if [ "$T0_RC" != 0 ]; then
  echo "FINDING: the tag-0 twin ALSO died (exit=$T0_RC) — the cause is the added instructions, not the tag"
fi
if [ "$CUR_RC" = 0 ]; then
  echo "VERDICT: BOTH CLEAN — the cursor did not manifest (exit 0).  Read README.md for what that means; do not tune the patch toward a crash."
  exit 0
fi
echo "VERDICT: HAZARD REPRODUCED — control clean (exit 0), patched binary died (exit=$CUR_RC).  Die text above is the runtime's own."
exit 1
