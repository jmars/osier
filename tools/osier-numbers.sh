#!/usr/bin/env bash
# osier-numbers.sh — the paper's single reproducible measurement chain.
#
# Runs, from a clean checkout, the WHOLE evidence chain for the Osier / λρG
# paper (handoff `rowgadt`, gap G2) and PRINTS every number the paper cites:
#
#   1. the fixture gate        — PASS/FAIL count (run-elm-gate.sh).  Since P8
#                                (osier-delete-zinc) the interpreter is gone
#                                and every executable row runs through the
#                                QBE native backend (154 checks = 41
#                                compile-only rows + 113 native rows);
#   2. the corpus .ssa batch  — byte-identity of every group's QBE emit
#                                against tools/osier-corpus-baseline.ssa.sha256
#                                (the corpus byte anchor since P8; see
#                                tools/osier-corpus-ssa.sh);
#   2c. seed status            — REPORT ONLY: is the LOCAL bootstrap seed
#                                (the whole-compiler .ssa, tools/bootstrap/)
#                                fresh, drifted, or ABI-stale against this
#                                tree, and does the node-free bootstrap
#                                (tools/qbe-bootstrap.sh) still build a
#                                compiler out of it?  Never fails — the
#                                load-bearing oracles are qbe-selfhost.sh's
#                                .ssa FIXED POINT and the suites; a check that
#                                fails on legitimate source movement is a
#                                check that generates re-freeze rituals,
#                                which this chain refuses to add);
#   3. TestMain                — assertion count
#   4. `lake build`            — exit code + output bytes, theorem count and
#                                the axiom list, from lean/
#   5. the runTask branch recount — the corrected G5 figure (16 of 20 branches
#                                check honestly under the `type x a.` binder),
#                                reproduced by tools/osier-recount-runTask.sh
#
# It is SELF-CONTAINED (builds compiler.js/test-compiler.js and the Lean
# build on first use) and IDEMPOTENT (re-runs reproduce the same numbers; the
# corpus diff is empty on an unmodified tree).  Verified from a CLEAN CLONE of
# the artifact tag with no compiler.js and no lean/.lake: ~45s and
# exit 0 on the paper's build host.
#
# P6 (osier-ssaseed) adds step 2c's bootstrap check, which builds a compiler
# out of a .ssa (rt.o + qbe + cc): MEASURED ~22 s here on a shared
# host, so a clean-clone run is correspondingly longer than the figure above
# (the figure itself is left as measured — a clean clone was not re-timed).
#
# USAGE (from the repo root):
#   tools/osier-numbers.sh
#
# PREREQUISITES — checked up front, each with its own message if missing:
#   on PATH: node, jq, rg (ripgrep), python3.  (ZIGHOST Z6: zig is NO LONGER
#   needed — the chain builds no Zig and runs no Zig suite.)
#   Step 2c additionally wants cc (and make, if the vendored qbe is not built
#   yet); it is the ONE step whose prerequisites are not preflighted, because
#   its failure is REPORTED and never gates this chain.
#   The elm 0.19.2 binary and the Lean 4 toolchain are located as below:
#
#   ELM_BIN      elm 0.19.2 binary
#                (default: ~/.npm-global/lib/node_modules/elm/bin/elm — NOT on
#                PATH in the paper's build host; osier-compiler/build.sh's PATH
#                probe finds nothing there)
#   ELAN_HOME    Lean toolchain home (default: /var/data/workspace/lean/elan;
#                lake is ELAN_HOME/bin/lake).  A bare `lean <file>` does NOT
#                work — lean/ is a Lake project, built with `lake build`.
#
# Exit codes: 0 = every check passed; 1 = a check ran and failed; 2 = the
# environment is incomplete (a prerequisite above is missing).  The corpus
# baseline (one sha256 sum per LANGUAGE-gate artifact — the 19 UI-host fixtures
# left the corpus in osier split Phase 1) is the repo-frozen byte-identity
# oracle; a gate run that adds/removes/changes ANY artifact makes step 2 print
# a diff.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ELM_BIN="${ELM_BIN:-$HOME/.npm-global/lib/node_modules/elm/bin/elm}"
ELAN_HOME="${ELAN_HOME:-/var/data/workspace/lean/elan}"
CDIR="$ROOT/osier-compiler"

fail=0
note() { printf '%-28s %s\n' "$1:" "$2"; }

# --- prerequisite preflight --------------------------------------------------
# Every missing tool is named HERE, with the variable to set where there is one,
# instead of surfacing as "No such file or directory", "command not found", or —
# worst — a silently ZERO theorem count from a missing `rg`.  Exit 2 = the
# environment is incomplete (no measured behaviour is involved); exit 1 = a
# check ran and failed.
need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'FAIL: %s is required and was not found on PATH.\n' "$1" >&2
        printf '      %s\n' "$2" >&2
        exit 2
    }
}

need node   "node (any recent version) runs the compiler driver run.js / test-run.js."
need jq     "jq builds the fixture gate's batch manifest."
need rg     "ripgrep counts the Lean theorems/axioms — WITHOUT it those counts print 0."
need python3 "python3 runs the runTask recount (tools/osier-recount-runTask.sh)."
# (ZIGHOST Z6: no `need zig` — the last zig step, the collector's own suite,
# is gone with the Zig runtime; see step 6's tombstone below.)

if [ ! -x "$ELM_BIN" ]; then
    cat >&2 <<EOF
FAIL: the elm 0.19.2 binary was not found.
      ELM_BIN=$ELM_BIN
      elm 0.19.2 is NOT on PATH in the paper's build host, so ELM_BIN must be
      set to your elm binary, e.g.

          ELM_BIN="\$(npm root -g)/elm/bin/elm" tools/osier-numbers.sh

      (the default is \$HOME/.npm-global/lib/node_modules/elm/bin/elm)
EOF
    exit 2
fi

LAKE="$(command -v lake 2>/dev/null || true)"
if [ -z "$LAKE" ] && [ ! -x "$ELAN_HOME/bin/lake" ]; then
    cat >&2 <<EOF
FAIL: the Lean 4 toolchain was not found — no \`lake\` on PATH and none at
      ELAN_HOME/bin/lake.
      ELAN_HOME=$ELAN_HOME
      Set ELAN_HOME to your elan home (the default is
      /var/data/workspace/lean/elan), or put \`lake\` on PATH.  Note that a bare
      \`lean <file>\` does NOT work: lean/ is a Lake project and must be built
      with \`lake build\` from lean/.
EOF
    exit 2
fi

# --- build prerequisites (skip if already present) ---------------------------
# P8: the ZINC interpreter and its elmvm harness are deleted, so there is no
# gate binary to build (the gate executes QBE-native binaries built by
# tools/qbe/qbe-mk.sh on demand).  ZIGHOST Z6 also deleted the Zig runtime and
# its `zig build gate` suite — see step 6's tombstone for what carries that net.

# compiler.js / test-compiler.js are the compiler UNDER TEST — always rebuild
# them (a stale gitignored artifact would otherwise answer with the wrong exit
# code/bytes: the "stale build artifact lies about a mutation" failure mode).
(cd "$CDIR" && ELM_HOME="$PWD/.elm-cache" ELM_BIN="$ELM_BIN" "$ROOT/tools/elm-make-expanded.sh" make . src/Main.elm compiler.js >/dev/null) \
    || { echo "FAIL: elm make compiler.js" >&2; exit 1; }

(cd "$CDIR" && ELM_HOME="$PWD/.elm-cache" ELM_BIN="$ELM_BIN" "$ROOT/tools/elm-make-expanded.sh" make . src/TestMain.elm test-compiler.js >/dev/null) \
    || { echo "FAIL: elm make test-compiler.js" >&2; exit 1; }

echo "osier-numbers @ $(git rev-parse --short HEAD 2>/dev/null || echo 'no-git')"
echo

# --- 1. gate -----------------------------------------------------------------
gate_out="$(tests/elm-fixtures/run-elm-gate.sh 2>&1)"
gate_rc=$?
gate_line="$(printf '%s\n' "$gate_out" | sed -n 's/^PASS=//p' | tail -1)"
if [ "$gate_rc" -eq 0 ]; then
    note "gate" "$(printf '%s\n' "$gate_out" | tail -1)"
else
    note "gate" "FAILED (exit $gate_rc) — last line: $(printf '%s\n' "$gate_out" | tail -1)"
    fail=1
fi

# --- 2. corpus .ssa batch + byte-identity ------------------------------------
# The 149 gate groups, compiled through the QBE backend and hashed against the
# frozen .ssa baseline — the corpus byte anchor since P8 (the csexp baseline
# this step once shadowed died with the backend it pinned).  Re-freeze
# deliberately (tools/osier-corpus-ssa.sh --freeze) and say why in the commit.
ssa_out="$(tools/osier-corpus-ssa.sh 2>&1)"
ssa_rc=$?
if [ "$ssa_rc" -ne 0 ]; then
    printf '%s\n' "$ssa_out" | sed 's/^/    /'
    note "corpus .ssa" "FAILED (exit $ssa_rc)"
    fail=1
else
    note "corpus .ssa" "$(printf '%s\n' "$ssa_out" | tail -1 | sed 's/^corpus \.ssa: //')"
fi

# --- seed status (REPORT ONLY — never a failure) -----------------------------
# P6 (osier-ssaseed): the seed is the WHOLE COMPILER as one .ssa
# (tools/bootstrap/compiler.ssa) — the fixed point of the compiler under
# itself, and the root of the node-free, elm-free bootstrap: that file plus
# the vendored qbe plus cc rebuild the compiler (tools/qbe-bootstrap.sh).
# SINCE 2026-11-24 it is a RELEASE-TIME ARTIFACT and NOT tracked: a fresh
# checkout has none, `tools/qbe-bootstrap.sh --freeze` writes one locally, and
# `--verify` establishes the fixed point with no seed at all.  This step
# therefore reports "none" on a clean checkout and that is CORRECT, not a
# regression.  TWO things are reported here and NEITHER may gate:
#
#   * DRIFTED/FRESH.  The seed WILL drift as sources change, and that is
#     acceptable: a stale seed still bootstraps, and the compiler it builds
#     compiles the CURRENT sources.  The correctness oracle is the .ssa FIXED
#     POINT plus the suites, not this file's age.
#   * the ABI marker.  The seed .ssa declares its OWN view of the runtime's
#     interface (the arity table, the layout census), so a seed frozen at one
#     runtime revision and a tree at another disagree about offsets and
#     silently read the wrong ones — so tools/qbe-bootstrap.sh REFUSES on a
#     mismatch, recomputing the marker from the CURRENT tree through
#     tools/qbe/abi-fingerprint.sh (that is the gate, in the bootstrap, where
#     it is actionable).  HERE it is only reported.
#
# The bootstrap is RUN (its build half: qbe + cc, ~20s), because "does the
# node-free bootstrap still work" is worth a real answer rather than a
# prediction.  A failure is NOT a failure of this chain.
SEED="tools/bootstrap/compiler.ssa"
SEED_ABI="$SEED.abi"
if [ -s "$SEED" ] && [ -f "$SEED_ABI" ]; then
    # THE SEED STATUS IS NOW THE EXACT CHECK: qbe-bootstrap.sh --status emits
    # the selfhost manifest and cmp's against the LOCAL seed (the work
    # --freeze does minus the write).  REPORT-ONLY, but the line now TELLS THE
    # TRUTH — the old source-hash proxy reported FRESH while the emit had been
    # impossible since stage 4 (a missing manifest source made --freeze die
    # with "unknown name: gcProgram").  See plan.md §6.
    seed_out="$(tools/qbe-bootstrap.sh --status 2>/dev/null)"
    exact_line="$(printf '%s\n' "$seed_out" | grep -m1 '^exact ' || true)"
    abi_line="$(printf '%s\n' "$seed_out" | grep -m1 '^abi  ' || true)"
    note "seed status" "${exact_line:-exact UNKNOWN — qbe-bootstrap.sh --status produced no verdict}"
    echo "                             $(stat -c %s "$SEED") B, sha256 $(sha256sum "$SEED" | cut -c1-16)…, marker $(grep -E '^abi-marker=' "$SEED_ABI" | cut -d= -f2 | cut -c1-16)…"
    if [ -n "$abi_line" ]; then
        echo "                             ${abi_line#abi  }"
    fi
    bs_out="$(tools/qbe-bootstrap.sh 2>&1)"
    bs_rc=$?
    if [ "$bs_rc" -eq 0 ]; then
        note "bootstrap (no node/elm)" "$(printf '%s\n' "$bs_out" | tail -1)"
    else
        note "bootstrap (no node/elm)" "NOT RUNNABLE (exit $bs_rc, report-only) — $(printf '%s\n' "$bs_out" | grep -m1 '^qbe-bootstrap:' | cut -c1-90)"
    fi
else
    note "seed status" "none — no LOCAL .ssa seed (release-time artifact; report-only, nothing gates it)"
fi

# --- 3. TestMain -------------------------------------------------------------
test_out="$(cd "$CDIR" && node test-run.js 2>&1)"
test_rc=$?
test_line="$(printf '%s\n' "$test_out" | tail -1)"
if [ "$test_rc" -eq 0 ]; then
    note "TestMain" "$test_line"
else
    note "TestMain" "FAILED (exit $test_rc): $test_line"
    fail=1
fi

# --- 4. lean ----------------------------------------------------------------
lean_out="$(cd "$ROOT/lean" && ELAN_HOME="$ELAN_HOME" PATH="$ELAN_HOME/bin:$PATH" lake build -q 2>&1)"
lean_rc=$?
note "lake build" "exit $lean_rc, output ${#lean_out} bytes"
if [ "$lean_rc" -ne 0 ] || [ -n "$lean_out" ]; then
    printf '%s\n' "$lean_out" | sed 's/^/    /'
    fail=1
fi

theorem_total=0
for f in "$ROOT"/lean/*.lean; do
    c="$(rg -c '^\s*theorem\b' "$f" 2>/dev/null || true)"
    c="${c:-0}"
    [ -z "$c" ] && c=0
    theorem_total=$((theorem_total + c))
    printf '    %-20s %s\n' "$(basename "$f")" "$c"
done
note "lean theorems" "$theorem_total total"

axioms="$(rg -n '^\s*axiom\b' "$ROOT"/lean/*.lean 2>/dev/null | sed 's/^/    /')"
if [ -n "$axioms" ]; then
    note "lean axioms" "$(printf '%s\n' "$axioms" | grep -c 'axiom') declared:"
    printf '%s\n' "$axioms"
else
    note "lean axioms" "0 declared"
fi

sorry_admit="$(rg -n '^\s*(sorry|admit)\b' "$ROOT"/lean/*.lean 2>/dev/null || true)"
if [ -n "$sorry_admit" ]; then
    note "lean sorry/admit" "FOUND:"
    printf '%s\n' "$sorry_admit" | sed 's/^/    /'
    fail=1
else
    note "lean sorry/admit" "0"
fi

# --- 5. runTask branch recount (G5 corrected figure) -------------------------
# Reproduce the 16-of-20 interpreter-branch count by temp-copy bisection (see
# tools/osier-recount-runTask.sh for the method and the honest condition).
recount_out="$(tools/osier-recount-runTask.sh 2>&1)"
recount_rc=$?
printf '%s\n' "$recount_out"
if [ "$recount_rc" -ne 0 ]; then
    note "runTask recount" "FAILED (exit $recount_rc) — the corrected 16/20 figure is NOT reproduced"
    fail=1
fi

# --- 6. the collector's OWN suite — DELETED AT ZIGHOST Z6 --------------------
# This step ran `zig build gate` over vendor/osier-rt (the Zig collector's suite
# in Debug + ReleaseSafe + ReleaseFast).  ZIGHOST Z6 deleted the vendored
# package, the Zig runtime and the root build.zig, so there is no suite to run
# and no zig in the chain at all.  THE MEMORY-SAFETY NET THIS STEP EXISTED FOR
# is now the MID collector's own instruments, which are oracles in their own
# right rather than a step here: QBE_MIDGC_VERIFY=1 (the O(heap) post-collect
# invariant walk, V1-V6) driven by tools/qbe/probe-midgc-verify.sh, the
# per-pointer invariants that are live in EVERY build, and the nursery/barrier
# arms of probe-midgc-young.sh — all 19 probe scripts run serially in this arc's
# gates.  Recorded here rather than silently dropped: a check that disappears
# without its replacement named is how a hole opens.

echo
if [ "$fail" -eq 0 ]; then
    echo "VERDICT: all checks pass"
else
    echo "VERDICT: FAILURES above"
fi
exit "$fail"
