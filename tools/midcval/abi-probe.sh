#!/usr/bin/env bash
# abi-probe.sh — S0 of the midcval arc: PIN THE FRAME ABI the validator encodes.
#
# SCOPE.  This script checks ONE thing: that the Mid emitter's native-frame
# prologue still has the shape `lean/Midcval/Abi.lean` hard-codes.  It emits
# the user-mid fixture group to a scratch .ssa and compares the boxedSum
# defun's prologue, its safepoint bump and its exit unlink against the block
# recorded below — byte for byte, in order.  It also pins three derived facts
# the checks rest on: ONE recorded bump-before-a-collecting-call site (`storel
# 3, %lp` then `call $q_Rt_x2edie` in @pbad_1 — NOT a blanket "every call is
# bumped"; see step 2 for what the emitter actually does), that the emit
# contains bumps at all, and that every frame `alloc8` is 8-aligned
# (Lower.elm:15700, nativeFrameHdrBytes = 24).
#
# STATUS.  A PASS is evidence that the emitter has NOT moved since the
# measurement this validator was written against; a FAIL means Abi.lean's
# constants are stale and MUST be re-derived from Lower.elm before the
# validator is trusted.  It says nothing about whether the shape is CORRECT —
# that is the contracts' job (docs/mid-c.md §3), not this probe's.
#
# The emit runs the MAIN checkout's compiler read-only (compiler.js is
# gitignored, so a fresh worktree has none): OSIER_ROOT=/workspace.
#
# EXIT 0 = the shape is as recorded.  Non-zero = the emitter moved (the failing
# row is named on stdout).
set -u

OSIER_ROOT=${OSIER_ROOT:-/workspace}
FIXTURES=$OSIER_ROOT/tools/qbe/fixtures
OUT=${OUT:-$(mktemp "${TMPDIR:-/tmp}/midcval-abi-XXXXXX.ssa")}
KEEP=${KEEP:-0}

fail=0
bad() {
  printf 'ABI-PROBE FAIL: %s\n' "$1"
  fail=1
}

cleanup() { [ "$KEEP" = 1 ] || rm -f "$OUT"; }
trap cleanup EXIT

if [ ! -f "$OSIER_ROOT/osier-compiler/compiler.js" ]; then
  echo "ABI-PROBE FAIL: no compiler.js under $OSIER_ROOT/osier-compiler (set OSIER_ROOT to the main checkout)" >&2
  exit 1
fi

(
  cd "$OSIER_ROOT/osier-compiler" &&
    QBE=1 QBE_ENTRY=UserMidRun.main node run.js \
      ../tools/qbe/fixtures/user-mid.elm \
      ../tools/qbe/fixtures/user-mid.mid \
      ../tools/qbe/fixtures/user-mid2.mid \
      "$OUT"
) >/dev/null 2>&1 || {
  echo "ABI-PROBE FAIL: the user-mid group did not emit (node run.js exited non-zero)" >&2
  exit 1
}

# ---- 1. the prologue block, exactly as recorded -------------------------
# The record: Lower.elm's withPrologue/withFramePrologue emits
#   %f =l alloc8 (24 + 8*nslots)   [nativeFrameHdrBytes = 24]
#   %f =l add %f, 24               [slots begin at hdr+24]
#   %s<k> =l add %f, 8k            [one per slot]
#   %lp =l sub %f, 24              [liveFieldBack = 24]
#   storel 0, %lp                  [live = 0 at enter]
#   ...gap zeroing, param blits...
#   the LINK LAST: %fg/%fp/%fna, then storel %lp, %fg
want_prologue='function l $q_UserMid2_x2eboxedSum(l %a0, l %a1) {
@start
	%f =l alloc8 48
	%f =l add %f, 24
	%s0 =l add %f, 0
	%s1 =l add %f, 8
	%s2 =l add %f, 16
	%lp =l sub %f, 24
	storel 0, %lp
	storel 0, %s0
	storel %a0, %s1
	storel %a1, %s2
	%fg =l add $rt_glob, 8
	%fp =l loadl %fg
	%fna =l sub %f, 16
	storel %fp, %fna
	storel %lp, %fg
	# (fallthrough)
@body'

got_prologue=$(awk '/^function l \$q_UserMid2_x2eboxedSum\(/{f=1} f&&/^@body$/{print;exit} f' "$OUT")
if [ "$got_prologue" != "$want_prologue" ]; then
  bad "the boxedSum prologue no longer matches Abi.lean's recorded shape"
  printf '  want:\n%s\n  got:\n%s\n' "$want_prologue" "$got_prologue" | sed 's/^/  | /'
fi

# ---- 2. the bump precedes a safepoint call ------------------------------
# `storel 3, %lp` (nslots = 3) immediately before `call $q_Rt_x2edie` in
# @pbad_1, then `hlt`.  MEASURED: the emitter does NOT bump before every call —
# a call to a noreturn seat (`Rt.die`) in a defun whose slots are already
# covered may skip it (see @pbad_9 in gcInit), and a `tcall` never needs one.
# So the probe pins ONE recorded site rather than a blanket rule.
seq=$(awk '/^@pbad_1$/{f=1;next} f&&/^\t/{print; n++} f&&n>=3{exit}' "$OUT" | tr '\n' '|')
case "$seq" in
  '	storel 3, %lp|	call $q_Rt_x2edie(l $d0)|	hlt|') : ;;
  *) bad "the @pbad_1 bump-then-call sequence moved: $seq" ;;
esac

# ---- 3. the bump count is non-zero --------------------------------------
# A `live` word that is never bumped would make the whole scan window empty;
# the recorded emit has many (241 `storel 0, %lp` and 83 `storel 10, %lp` in
# this one artifact at the time of writing).
bumps=$(grep -cP '^\tstorel -?[0-9]+, %lp$' "$OUT" || true)
[ "${bumps:-0}" -gt 0 ] || bad "no storel N, %lp bump in the emit"

# ---- 4. frame alloc8 sizes are 8-aligned --------------------------------
sizes=$(grep -oP '^\t%f =l alloc8 \K[0-9]+' "$OUT" | sort -u |
  awk '{ if ($1 < 8 || $1 % 8 != 0) print $1 }')
if [ -n "$sizes" ]; then
  bad "frame alloc8 size(s) not 8-aligned: $(echo $sizes | tr '\n' ' ')"
fi

# ---- 5. the exit unlinks -------------------------------------------------
# `storel %fp, %fg` restores globals word 1 to hdr->next (the UNLINK).  Every
# defun that took the link must run it before ret; the frame prologue we just
# checked links, so this file must contain at least one unlink.
if ! grep -qF '	storel %fp, %fg' "$OUT"; then
  bad "no exit UNLINK (storel %fp, %fg) anywhere in the emit"
fi

if [ "$fail" = 0 ]; then
  echo "ABI-PROBE PASS: prologue, bump, frame geometry and unlink match Abi.lean ($OUT)"
fi
exit "$fail"
