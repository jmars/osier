#!/usr/bin/env bash
# qbe-selfhost.sh — P1→P8: the QBE backend compiles the WHOLE compiler.
#
#   node run.js --batch (QBE_ENTRY=NativeMain.main per group) -> selfhost.ssa
#   vendor/qbe/qbe selfhost.ssa                            -> selfhost.s
#   cc selfhost.s                                         -> a NATIVE compiler
#                                                             (ZIGHOST Z6: no runtime object)
#   AOTRUN_ARGV=1 <native compiler> NativeMain.main --ssa NativeMain.main <m>
#                                                         -> selfhost2.ssa
#   cmp selfhost2.ssa selfhost.ssa                        <- the .ssa FIXED POINT
#
# THE POINT.  The self-host manifest contains the compiler's whole middle
# tier (64 sources, the QBE backend among them), so the compiler the QBE
# backend builds can emit QBE IL — `NativeMain`'s `--ssa <entry> <manifest>`
# mode drives `Mid.QbeModule.compileEntry`.  The stock (elm+node) compiler
# lowers the whole compiler to ONE QBE IL module; the vendored QBE backend
# and cc turn it into a native binary; and that binary — a compiler built
# from .ssa — re-emits its OWN `.ssa`, which must be byte-identical to the
# stock emit.  Two compilers built from one tree agreeing on every byte of a
# 13 MB IL module: this is the tree's strongest single net, and since P8
# (osier-delete-zinc) it is the whole-corpus identity oracle — the CSEXP
# fixed point this script also ran (qelmc's csexp output vs a fresh stock
# reference) died with the csexp output path, because no emitter for the
# format survives.
#
# There is no committed seed anymore: the bootstrap seed
# (tools/bootstrap/selfhost.csexp) was a csexp artifact and died at P8.  A
# fresh clone today needs elm+node to build compiler.js (the fast lane) and
# then this script to go native; a future Lua backend is planned to become
# the committed seed.
#
# This is the analogue of tools/qbe/qbe-mk.sh for a single fixture.  The
# csexp milestone this once reproduced was done BY HAND and its scripted
# form is the deliverable.
#
# Usage: tools/qbe/qbe-selfhost.sh
# Exit:  0 every oracle passed; 1 byte identity / determinism failed OR the emit
#        blew its wall-clock budget; 2 tooling failure (missing prerequisite,
#        emit produced an "err " payload).
#
# Oracles, in order (each printed):
#   0. each emit finishes inside QBE_SELFHOST_EMIT_BUDGET seconds (a quadratic
#      in the emit is a FINDING, and must not cost half an hour to discover);
#   1. the .ssa is emitted TWICE and the two are byte-identical (determinism);
#   2. vendor/qbe/qbe exits 0 and cc links a native compiler;
#   3. that compiler, run over the manifest with `--ssa NativeMain.main`,
#      writes selfhost2.ssa; cmp selfhost2.ssa selfhost.ssa -> exit 0 (the
#      `.ssa` FIXED POINT: a compiler built from the .ssa re-emits its own
#      .ssa).
# Per-stage wall clock is printed for every stage (emit / qbe / cc / run) so
# later work has real numbers.
#
# MEASURED (this host, 2026-10-09, HEAD 1df8530; DEV-mode
# compiler.js, i.e. `elm make` without --optimize):
#   emit   27m01s  10,613,899-byte .ssa (the whole compiler, ONE group)
#   qbe      18.0s  32,977,198-byte .s
#   cc        3.3s  12,789,832-byte native compiler
#   run     269.3s  QBE_HEAP_MB=16384, writes the 1,466,335-byte bundle
#   (whole script 59m32s)
#
# AND THE SAME STAGES AFTER THE Peephole.elm:248 FIX, 2026-10-09 (the Set.union
# ARGUMENT FLIP in `usedInBlock`; before = the same tree, same manifest, same
# host, the flip reverted by rebuilding compiler.js):
#   emit       5.7s  PRE-FIX 1674.5s (re-measured, 10,613,899 B both, BYTE
#                    IDENTICAL) — 293x.  The 27 minutes were the QUADRATIC, not
#                    the frontend: `elm/core`'s Set.union iterates its FIRST
#                    argument (compiler.js:6861, `Dict.foldl insert t2 t1`), so
#                    `Set.union acc (readsTmps i)` in the dead-pure-defs
#                    FIXPOINT folded a 1-2 element set into the function's WHOLE
#                    accumulated temp set once per instruction.
#   qbe + cc + run   ~5 minutes, unchanged and untouched by the flip.
# Stage 1 used to dominate the script (~85%); it no longer does, so the
# headroom the budget below protects is now the difference between a ~6 s and
# a ~28 min script.  The pre-fix headline is retained above rather than reworded.
#
# Env:
#   QBE_HEAP_MB          GC heap in MB for the native compiler.  DEFAULT 32768
#                        (16384 — the value every pre-mid-tier whole-compiler
#                        run used — is recorded as panicking with heap
#                        exhaustion ONCE the manifest holds the middle tier:
#                        the corpus's live set grew past the 16-GB heap's
#                        32-GB reservation).
#                        This is a knob because the corpus's live set is
#                        multi-GB: too small a heap is a loud panic, not a
#                        wrong answer, but it still costs the run.
#   QBE_SELFHOST_BIN     where the native compiler lands
#                        (default out/bin/qelmc; out/ is gitignored).
#   QBE_SELFHOST_WORK    scratch dir to use instead of a fresh mktemp -d
#                        (kept on exit — for inspecting a failure).
#   QBE_SELFHOST_ENTRY   entry defun (default NativeMain.main).
#   QBE_SELFHOST_SSA      reuse an existing .ssa instead of emitting
#                        (SKIPS the emit AND the determinism oracle — for
#                        iterating on the qbe/cc/run half only).
#   QBE_SELFHOST_EMIT_BUDGET  wall-clock budget for ONE emit, in seconds.
#                        DEFAULT 60 — a ~10x multiple of the measured 5.7 s
#                        post-fix emit (wide enough for a loaded 32-core shared
#                        host) and ~28x below the 1674.5 s the pre-fix quadratic
#                        cost, so a re-introduced quadratic trips it in seconds
#                        instead of burning half an hour.  Raise it for a
#                        genuinely slower machine; it is a FINDING that fails
#                        the script (exit 1), not a warning.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# Everything below resolves paths against the CWD: run.js reads manifest source
# paths against its process CWD, and NativeMain reads the fixed corpus from
# $ELMC_ROOT/osier-compiler (default "osier-compiler"), i.e. relative to the CWD.
# NOT running from the repo root yields a bogus `err parse failed` that looks
# like a compiler bug.
cd "$ROOT"

ENTRY="${QBE_SELFHOST_ENTRY:-NativeMain.main}"
HEAP_MB="${QBE_HEAP_MB:-32768}"
# One emit's wall-clock budget, in seconds (see the Env: note above).
EMIT_BUDGET="${QBE_SELFHOST_EMIT_BUDGET:-60}"
BIN="${QBE_SELFHOST_BIN:-$ROOT/out/bin/qelmc}"
MANIFEST="$ROOT/osier-compiler/selfhost/manifest.json"
# (ZIGHOST Z6) no RT: there is no runtime object.  The runtime is Mid and is
# emitted into the .ssa, so every link below is <ssa>.s + libc.

say()  { printf '%s\n' "$*"; }
die()  { printf 'qbe-selfhost: %s\n' "$*" >&2; exit 2; }
# Per-stage wall clock, in seconds with millisecond resolution.
now()  { date +%s%N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000000000 }'; }

# ---- the emit's wall-clock BUDGET (oracle 0) --------------------------------
# The emit was once a QUADRATIC: Peephole.elm's dead-pure-defs fixpoint wrote
# `Set.union acc (readsTmps i)`, and elm/core's Set.union ITERATES ITS FIRST
# ARGUMENT (compiler.js:6861 — `Dict.foldl insert t2 t1`), so every instruction
# folded a 1-2 element set into the function's whole accumulated temp set.  It
# cost 27 minutes per emit and nothing said so.  This is the check that was
# missing: without it the next such accident is discovered by a person waiting.
#
# An overrun is a FINDING about the TREE, so it exits 1 (like a byte-identity
# failure), not 2 (nothing is missing — the compiler is quadratic).  The
# baseline is printed with it so a reader can tell a real regression from a
# budget set too low.
check_emit_budget() { # $1 = seconds (string), $2 = which emit (label)
  if awk -v t="$1" -v b="$EMIT_BUDGET" 'BEGIN { exit !((t + 0) > (b + 0)) }'; then
    say "qbe-selfhost: EMIT BUDGET EXCEEDED — $2 took $1 s, budget $EMIT_BUDGET s" >&2
    say "   measured baseline (Peephole.elm:248 Set.union argument flip in place):" >&2
    say "     5.7 s for the whole-compiler emit — the default budget is ~10x that," >&2
    say "     and ~28x BELOW the 1674.5 s the pre-fix quadratic cost." >&2
    say "   A quadratic re-introduced in the emit looks exactly like this." >&2
    say "   If the host is simply slower, raise QBE_SELFHOST_EMIT_BUDGET=<secs>." >&2
    exit 1
  fi
}

# ---- scratch: mktemp -d + trap, never a fixed path a previous run left ----
CLEAN=1
if [ -n "${QBE_SELFHOST_WORK:-}" ]; then
  WORK="$QBE_SELFHOST_WORK"; CLEAN=0
  mkdir -p "$WORK"
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/qbe-selfhost.XXXXXX")" \
    || die "mktemp -d failed"
fi
if [ "$CLEAN" = 1 ]; then
  trap 'rm -rf "$WORK"' EXIT
else
  trap ':' EXIT
fi

# ---- preflight (fail loud, before anything expensive) ----
command -v node >/dev/null 2>&1 || die "node not found"
command -v jq   >/dev/null 2>&1 || die "jq not found"
command -v cc   >/dev/null 2>&1 || die "cc not found"
[ -f "$ROOT/osier-compiler/compiler.js" ] \
  || die "osier-compiler/compiler.js missing (run osier-compiler/build.sh once)"
[ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"

# One group exactly: this script's whole shape (one .ssa, one output) assumes
# it.  (NOT named GROUPS: that is a bash special variable holding the caller's
# group IDs, and an assignment to it is silently discarded — the check below
# then reads the user's gid instead of the manifest's group count.)
NGROUPS="$(jq '.groups | length' "$MANIFEST")"
[ "$NGROUPS" = 1 ] \
  || die "the selfhost manifest must have exactly one group (has $NGROUPS)"

# ---- the vendored backend (build it if it is not there) ----
QBE="$ROOT/vendor/qbe/qbe"
if [ ! -x "$QBE" ]; then
  say "qbe-selfhost: $QBE missing — building it (tools/qbe-build.sh)"
  "$ROOT/tools/qbe-build.sh" >&2 || die "qbe build failed"
fi

# ---- NO RUNTIME OBJECT (ZIGHOST Z6) ----
# This block used to keep its OWN copy of rt-o.sh's freshness probe and
# `zig build-obj` command (hostshim.zig + vendor/osier-rt).  Both the file and
# the package are deleted, and so is rt-o.sh; the runtime is Mid and is emitted
# into the .ssa.  The links below pass no object — a surviving client would be a
# LINK ERROR, which is the guard this comment replaces.

mkdir -p "$(dirname "$BIN")"

# ============================ 1. emit the .ssa ============================
# The manifest's OWN output path (out/selfhost.ssa) is never written by
# this script: every output is redirected into scratch, because a batch
# compile writes to the output the manifest NAMES and the run manifests below
# are generated from it.  The compile only ever reads the sources.
SSA="$WORK/selfhost.ssa"
t0=$(now)

emit_ssa() { # $1 = output path
  jq --arg out "$1" --arg entry "$ENTRY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json"
  # RUN_STACK_KB: run.js re-execs itself with --stack-size=<kb> when it is set
  # (the same default qbe-bootstrap.sh uses).  Without it the emit dies with
  # "RangeError: Maximum call stack size exceeded" in Mid.Audit.auditDefuns on
  # the current seed — MEASURED 2026-11-25 (RT-2's worker), pre-existing and
  # reproducible on the pre-unit tree; the Audit's recursion over ~6,000 defuns
  # exceeds V8's default stack.
  ( cd "$ROOT" && \
      RUN_STACK_KB="${RUN_STACK_KB:-131072}" node "$ROOT/osier-compiler/run.js" --batch "$WORK/emit.json" ) || return 1
  # run.js exits 0 on a compile error — the payload lands in the OUTPUT FILE.
  if head -c 4 "$1" | grep -q '^err '; then
    say "qbe-selfhost: emit FAILED: $(head -c 300 "$1")" >&2
    return 1
  fi
  [ -s "$1" ] || { say "qbe-selfhost: emit produced no output" >&2; return 1; }
}

if [ -n "${QBE_SELFHOST_SSA:-}" ]; then
  cp "$QBE_SELFHOST_SSA" "$SSA" || die "cannot read QBE_SELFHOST_SSA=$QBE_SELFHOST_SSA"
  say "== 1. emit: SKIPPED (reusing $QBE_SELFHOST_SSA) — determinism oracle NOT run"
  t_emit_a=$(now); t_emit_b="$t_emit_a"; determinism="NOT RUN"
else
  t0=$(now)
  emit_ssa "$SSA" || die "the stock compiler failed to emit the whole compiler as .ssa"
  t_emit_a=$(now)
  # Fail BEFORE paying for the second emit.
  check_emit_budget "$(secs "$t0" "$t_emit_a")" "the first emit"

  # ---- determinism: a second, independent emission must be byte-identical ----
  # If the .ssa is NOT deterministic, no committed .ssa could ever be a fixed
  # point — so this is reported as a finding, never papered over.
  say "== 1b. emit again, for the determinism oracle"
  SSA_B="$WORK/selfhost-b.ssa"
  emit_ssa "$SSA_B" || die "the second emission failed"
  t_emit_b=$(now)
  check_emit_budget "$(secs "$t_emit_a" "$t_emit_b")" "the second emit"
  if cmp -s "$SSA" "$SSA_B"; then
    determinism="IDENTICAL"
  else
    determinism="DIFFERENT"
  fi
fi

# ============================ 2. .ssa -> .s ============================
say "== 2. vendor/qbe/qbe $SSA -> $WORK/selfhost.s"
t1=$(now)
"$QBE" "$SSA" > "$WORK/selfhost.s"
qbe_rc=$?
t2=$(now)
[ "$qbe_rc" = 0 ] || die "qbe exited $qbe_rc"
[ -s "$WORK/selfhost.s" ] || die "qbe produced no output"

# ============================ 3. .s -> native compiler ============================
say "== 3. cc selfhost.s -> $BIN"
t3=$(now)
# (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
# QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
PIE_FLAG=()
if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
  PIE_FLAG=(-no-pie)
fi
cc "$WORK/selfhost.s" "${PIE_FLAG[@]}" -o "$BIN" -lc -lm
cc_rc=$?
t4=$(now)
[ "$cc_rc" = 0 ] || die "cc exited $cc_rc"
[ -x "$BIN" ] || die "cc produced no executable"

# ============================ 4. the .ssa FIXED POINT ============================
# The native compiler re-emits its OWN .ssa: `--ssa <entry> <manifest>` drives
# Mid.QbeModule.compileEntry (the same reachability+lower+peephole+print the
# stock emit used), so a compiler built from selfhost.ssa must reproduce
# selfhost.ssa byte-for-byte.  Output goes to SCRATCH, never the manifest's
# own path.
RUN_MANIFEST="$WORK/run.manifest"
SSA_OUT="$WORK/selfhost2.ssa"
jq -r --arg out "$SSA_OUT" '.groups[] | (.sources[] | .), "-> \($out)"' \
  "$MANIFEST" > "$RUN_MANIFEST"

say "== 4. AOTRUN_ARGV=1 QBE_HEAP_MB=$HEAP_MB $BIN $ENTRY --ssa $ENTRY <manifest>"
t5=$(now)
AOTRUN_ARGV=1 QBE_HEAP_MB="$HEAP_MB" \
  "$BIN" "$ENTRY" --ssa "$ENTRY" "$RUN_MANIFEST"
ssa_rc=$?
t6=$(now)
[ "$ssa_rc" = 0 ] || die "the native compiler's --ssa run exited $ssa_rc"
[ -s "$SSA_OUT" ] || die "the native compiler wrote no .ssa to $SSA_OUT"
if head -c 4 "$SSA_OUT" | grep -q '^err '; then
  die "the native compiler's --ssa run FAILED: $(head -c 300 "$SSA_OUT")"
fi

say "== 5. cmp $SSA_OUT $SSA  (the .ssa fixed point)"
SSA_FP="FAIL"
ssa_cmp_rc=0
cmp "$SSA_OUT" "$SSA" || ssa_cmp_rc=$?
if [ "$ssa_cmp_rc" = 0 ]; then
  SSA_FP="PASS"
fi

# ============================ report ============================
say ""
say "qbe-selfhost: emit       $(secs "$t0" "$t_emit_a") s  ($(stat -c %s "$SSA") bytes .ssa)"
if [ "$determinism" != "NOT RUN" ]; then
  say "qbe-selfhost: emit(2)    $(secs "$t_emit_a" "$t_emit_b") s  -> $determinism"
fi
say "qbe-selfhost: qbe        $(secs "$t1" "$t2") s  ($(stat -c %s "$WORK/selfhost.s") bytes .s)"
say "qbe-selfhost: cc         $(secs "$t3" "$t4") s  ($(stat -c %s "$BIN") bytes native compiler)"
say "qbe-selfhost: ssa-emit   $(secs "$t5" "$t6") s  ($(stat -c %s "$SSA_OUT") bytes .ssa)"
say "qbe-selfhost: determinism (--batch selfhost.ssa emitted twice): $determinism"
say "qbe-selfhost: .ssa FIXED POINT (selfhost2.ssa == selfhost.ssa): $SSA_FP (cmp exit $ssa_cmp_rc)"
[ "$CLEAN" = 1 ] || say "qbe-selfhost: scratch kept at $WORK"

# A nondeterministic .ssa is a FINDING (no committed .ssa could be a fixed
# point), not a flake to retry.
if [ "$determinism" = "DIFFERENT" ]; then
  say "qbe-selfhost: FINDING: the emitted .ssa is NOT deterministic — the two" >&2
  say "   emissions differ; any committed-.ssa scheme needs this answered first." >&2
  exit 1
fi
if [ "$SSA_FP" != "PASS" ]; then
  say "qbe-selfhost: .ssa FIXED POINT FAILED (cmp exit $ssa_cmp_rc) — the" >&2
  say "   QBE-built compiler's OWN .ssa does NOT match the stock emit.  This is" >&2
  say "   the whole-corpus divergence the plan cannot proceed past.  Reporting." >&2
  exit 1
fi
say "qbe-selfhost: OK — the QBE-built compiler reproduces its own .ssa"
