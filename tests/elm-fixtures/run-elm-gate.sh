#!/usr/bin/env bash
# run-elm-gate.sh — the Osier LANGUAGE gate (BATCH mode).
#
# For each fixture under tests/elm-fixtures, compiles it with the osier-compiler
# (node run.js), and — for every EXECUTABLE row — builds the fixture through
# the QBE backend (tools/qbe/qbe-mk.sh: elm -> .ssa -> vendored qbe -> cc +
# rt.o) and runs the native binary, diffing the printed value against
# expected/<name>.txt.
#
# P8 (osier-delete-zinc): the ZINC interpreter rows are GONE — the VM package
# (the vendored zinc-vm package) and its harness binary were deleted, and the gate's
# execution model is the P7 native rows, which had already been proving the
# same fixtures against the same pinned expected/*.txt values beside the VM
# rows.  Each group's batch output is the group's .ssa (QBE IL text, or its
# "err ..." payload) — the compile-only rows (ok/err) check that payload.
# What
# died with the interpreter and is NOT replaced here, recorded losses:
#   * rawrun (a committed hand-crafted .csexp bundle no Elm source can
#     produce — the unknown-Task-tag fixture): the bundle format's own check;
#   * depth (the interpreter's CALL_STACK_DEPTH cap): its native counterpart
#     is the natdepth row (the C-stack budget guard), which stays.
#
# Native binaries build in PARALLEL (ELM_GATE_J jobs, default max(8, --jobs))
# in a build phase between the batch compile and the checks, so the PASS/FAIL
# transcript stays in declaration order.
#
# Since S8 the compile step is BATCHED: the fixed corpus (Prelude + Runtime +
# the eight core-libs) is parsed+typechecked+lowered ONCE, and every fixture
# group is compiled in the SAME node run.js process against the cached corpus.
# The script declares all fixtures up front (registering each (sources, output)
# group + its post-compile check), calls run.js ONCE with a batch manifest, then
# runs the checks in declaration order.
#
# THE JS/WASM ARM'S ROWS ARE BACK, ON THE WORD MODEL (J4/J6).  A `jsrun` row
# compiles its fixture a second time in PHASE 2b with `OSIER_BACKEND=js
# QBE_WORDWIDTH=32`, runs the artifact under `node` and diffs its stdout against
# the SAME expected/<name>.txt its native twin checks in that same run; a
# `jsfallback` row re-runs that artifact down the wasm2js sidecar path
# (`OSIER_NO_WASM=1`).  VAL-REMOVAL V3 dropped the 234 rows with the val arm,
# which was that backend's only RUNNABLE value model; the w32 value model is the
# one that replaced it, and this arm is its proof.  THE `jsrun` SET IS A
# MEASURED SWEEP LIST OF 20 PAIRS (ten at the word model's landing; the seven
# effect rows and `wasm2string`/`liftself`/`liftselfloop` joined it after their
# own units landed), never "every native row", and it widens by re-running the
# sweep, not by hand.  THE `jsfallback` SET IS ONE CANARY PAIR
# (`nested`): the fallback proves the EMITTER's no-WASM path, not each program's,
# and the 9 mirrors it used to carry cost 140.6 s of the js lane's 149.8 s for
# rows that proved nothing beyond the canary (w667 measured, 2026-12-06).  THE
# FRONTIER is named at the registration site below, which is the list that moves.

# Usage:
#   tests/elm-fixtures/run-elm-gate.sh [--jobs N|-jN|--serial] [osier-compiler-dir] [fixtures-dir]
#
# ROWS RUN IN PARALLEL (handoff gatejobs).  The PHASE 3 checks run N at a time,
# N = --jobs/-jN, defaulting to nproc/4 (min 2 — a host-wide share, since four
# lanes may each run a gate at once); --serial
# (== -j1) is the pre-gatejobs behaviour, one row at a time.  The transcript is
# DETERMINISTIC either way: every row's stdout/stderr is buffered to its own
# file under $OUT/rows/<idx>/ and printed in REGISTRATION order once the rows
# have finished, so the log is byte-identical to the serial run's (the gate
# prints no timing lines).  Each row also writes its scratch files into that
# private directory ($ROW) instead of $OUT, so no two rows can share a path —
# `dispatch` is the only writer.  Two kinds stay OUT of the pool (see
# `deferred`): a `cmp` row reads a file an EARLIER row's program wrote into the
# fixtures' out/ dir, and the `expand` rows share tools/elm-make-expanded.sh's
# fixed scratch dir ($CDIR/.expand), which every call rebuilds.  Both run
# sequentially after the pool, in declaration order.
#
# The native BUILD phase (PHASE 2.5) also widens with --jobs (its pool is
# max(8, --jobs), ELM_GATE_J still overrides) — that is where most of the wall
# time is, so a row pool alone would leave the cores idle through it.  PHASE 2
# (the ONE batched compile left, since V3 dropped the js one) passes the
# same --jobs through to run.js's `--jobs N` (handoff shard), so ONE knob sizes
# every pool: N node processes each compile a round-robin shard of the manifest
# and write their own groups' artifacts; `--serial` (--jobs 1) is the
# pre-sharding single process, byte for byte.
#
# Every check this script REGISTERS is listed, generated from the registration
# calls below, in tests/elm-fixtures/MATRIX.md
# (regenerate/verify: tools/gen-fixture-matrix.sh [--check]; raw dump:
# ELM_GATE_MATRIX=1 tests/elm-fixtures/run-elm-gate.sh).
#
# Defaults assume you are running from the repo root:
#   compiler -> osier-compiler/     (compiler.js built via build.sh)
#   fixtures -> tests/elm-fixtures
#
# NOTE: M6's iofile fixture resolves input/hello.txt and out/hello.out RELATIVE
# TO THE PROCESS CWD (the stream prims take plain paths), so the gate MUST be
# started from the repo root.
#
# Exit code 0 iff every check passes.

set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

# THE TWO ARMS ARE RETIRED: there is ONE arm.  The Zig effect host went at O4
# (QBE_MIDHOST is inert — no reader survives in runtime.mid) and the Zig
# collector went at ZIGHOST Z0 (run.js refuses QBE_MIDGC=0 outright, exit 2), so
# an ordinary `run-elm-gate.sh` is the only route: the Mid host on the Mid
# collector.  The two exports below stay as PASS-THROUGH: a caller that still
# sets either flag gets run.js's loud refusal instead of a silently different
# route, and the RUN phase inherits the same environment the compile saw (that
# is why they are exported here rather than read at the call site).
[ -n "${QBE_MIDHOST:-}" ] && export QBE_MIDHOST
[ -n "${QBE_MIDGC:-}" ] && export QBE_MIDGC

# ---- ARGUMENTS ------------------------------------------------------------
# --jobs N / -j N / -jN and --serial (== -j1) select the PHASE 3 row pool; the
# two POSITIONALS are unchanged, so every existing caller (tools/osier-*.sh,
# tools/qbe/*.sh, tools/gen-fixture-matrix.sh) keeps working with no arguments.
JOBS=""
ONLY=""; SKIP=""            # --only / --skip regexes (empty = not given)
only_set=0; skip_set=0
pos=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --serial|-j1) JOBS=1 ;;
    -j|--jobs)
      opt="$1"; shift
      [ "$#" -gt 0 ] || { echo "error: $opt needs a job count" >&2; exit 2; }
      JOBS="$1" ;;
    -j*) JOBS="${1#-j}" ;;
    --jobs=*) JOBS="${1#--jobs=}" ;;
    --only|--skip)
      opt="$1"; shift
      [ "$#" -gt 0 ] || { echo "error: $opt needs a regex" >&2; exit 2; }
      if [ "$opt" = "--only" ]; then ONLY="$1"; only_set=1; else SKIP="$1"; skip_set=1; fi ;;
    --only=*) ONLY="${1#--only=}"; only_set=1 ;;
    --skip=*) SKIP="${1#--skip=}"; skip_set=1 ;;
    --) shift; pos+=("$@"); break ;;
    -*) echo "error: unknown option '$1' (usage: run-elm-gate.sh [--jobs N|-jN|--serial] [--only RE] [--skip RE] [compiler-dir] [fixtures-dir])" >&2; exit 2 ;;
    *) pos+=("$1") ;;
  esac
  shift
done
# An EMPTY regex would select everything while looking like a filter (`--only=`
# with nothing after it), so it is refused rather than silently read as "all".
if [ "$only_set" = 1 ] && [ -z "$ONLY" ]; then
  echo "error: --only needs a non-empty regex (use --only . to mean every row)" >&2
  exit 2
fi
if [ "$skip_set" = 1 ] && [ -z "$SKIP" ]; then
  echo "error: --skip needs a non-empty regex" >&2
  exit 2
fi
if [ -z "$JOBS" ]; then
  # The default is a HOST-WIDE sane share, not the whole box: nproc/4 (min 2).
  # Four lanes may each run a gate at once (MEASURED 2026-11-25: loadavg 59 on
  # 32 cores with every gate at --jobs nproc — 100+ concurrent native builds
  # and every lane's TestMain crawled); ELM_GATE_J / --jobs override per run.
  JOBS="$(( $(nproc 2>/dev/null || echo 8) / 4 ))"
  [ "$JOBS" -ge 2 ] || JOBS=2
fi
case "$JOBS" in
  ''|*[!0-9]*) echo "error: --jobs needs a positive integer (got '$JOBS')" >&2; exit 2 ;;
esac
if [ "$JOBS" -lt 1 ]; then
  echo "error: --jobs needs a positive integer (got '$JOBS')" >&2
  exit 2
fi

CDIR="${pos[0]:-$ROOT/osier-compiler}"
FIX="${pos[1]:-$ROOT/tests/elm-fixtures}"
# The expansion step's own fixtures: INPUT modules (which may use Osier-only
# syntax) and the EXPECTED expanded text.  They are expanded, never compiled —
# see the `expandrow` helper.
EXPAND_FIX="$ROOT/tests/expand-fixtures"
OUT="$(mktemp -d)"

# ELM_GATE_MATRIX=1 (or a path) dumps the REGISTERED check matrix and stops
# BEFORE any build/compile step (tools/gen-fixture-matrix.sh uses it), so the
# compiler.js / jq prerequisites are not required in that mode.
if [ "${ELM_GATE_MATRIX:-0}" != "0" ]; then
  : # matrix dump mode: no compiler.js / jq required (see the dump below)
elif [ "${ELM_GATE_MANIFEST_ONLY:-0}" = "1" ]; then
  # manifest-only mode (the .ssa corpus baseline consumes this): the manifest
  # is built from the REGISTRY alone, so qbe / cc are not needed — only
  # compiler.js (whose path the manifest names) and jq.
  if [ ! -f "$CDIR/compiler.js" ]; then
    echo "error: $CDIR/compiler.js missing (run: build.sh)" >&2
    exit 2
  elif ! command -v jq >/dev/null 2>&1; then
    echo "error: jq required to build the batch manifest" >&2
    exit 2
  fi
elif [ ! -f "$CDIR/compiler.js" ]; then
  echo "error: $CDIR/compiler.js missing (run: build.sh)" >&2
  exit 2
elif ! command -v jq >/dev/null 2>&1; then
  echo "error: jq required to build the batch manifest" >&2
  exit 2
elif [ ! -x "$ROOT/vendor/qbe/qbe" ]; then
  echo "error: vendored qbe missing at $ROOT/vendor/qbe/qbe (the natdepth check builds natively)" >&2
  exit 2
elif ! command -v cc >/dev/null 2>&1; then
  echo "error: cc required to link the natdepth check's native binary" >&2
  exit 2
fi

# ---- CWD GUARD (perf VR3b3 review, evidence hygiene) -----------------------
# THE GATE'S RESULT DEPENDS ON WHERE YOU STAND, so it now REFUSES to stand
# anywhere else.  MEASURED: run from inside tests/elm-fixtures/ it prints
# PASS=182 FAIL=8 — the eight are the fixtures that resolve repo-root-relative
# paths (the iofile fixture reads input/hello.txt and writes out/hello.out, and
# the stream prims take plain paths, so they resolve against the process CWD).
# A gate whose score depends on the caller's directory is one that will one day
# be quoted wrong, and a silent 182/8 reads exactly like a regression.  The
# matrix/manifest modes above are exempt: they emit a registry and touch no
# fixture.  Callers already `cd "$ROOT"` (tools/osier-numbers.sh,
# tools/osier-corpus-ssa.sh), so this changes nothing for them.
if [ "$(pwd -P)" != "$(cd "$ROOT" && pwd -P)" ]; then
  echo "error: run-elm-gate.sh MUST be run from the repo root ($ROOT)," >&2
  echo "       not from $(pwd -P): eight fixtures resolve repo-root-relative paths and" >&2
  echo "       would report a false PASS=182 FAIL=8.  Try: cd '$ROOT' && tests/elm-fixtures/run-elm-gate.sh" >&2
  exit 2
fi

pass=0; fail=0

# ---- ROW SELECTION (--only / --skip) --------------------------------------
# One predicate, used by every registration seat: a row whose NAME matches the
# --only regex (when given) and does not match --skip (when given) is
# registered; every other row never reaches the registry, the batch manifest,
# the js manifest or the native-build plan.  `[[ =~ ]]` is bash's own ERE, so
# this costs no process per declaration.
sel() {
  local n="$1"
  if [ "$only_set" = 1 ] && ! [[ "$n" =~ $ONLY ]]; then return 1; fi
  if [ "$skip_set" = 1 ] && [[ "$n" =~ $SKIP ]]; then return 1; fi
  return 0
}

# skiprow <name>: for the registration guards — "0 = this row was filtered out",
# and it counts the row as DECLARED (`nall`) so a filtered run can still say
# "N of M rows".  A row is counted exactly once: here when a guard drops it,
# otherwise by `add_check` when it is registered.
skiprow() {
  sel "$1" && return 1
  nall=$((nall+1))
  return 0
}

# Derive a fixture's Elm MODULE NAME by scanning its `module X ...` header.
module_name() {
  awk '/^module /{print $2; exit}' "$1"
}

# read_expected <name> -> trims the trailing newline
read_expected() { cat "$FIX/expected/$1.txt"; }

# ============================ PHASE 1: declare ============================
# Every fixture call registers (a) its compile GROUP (user source file(s) +
# output) and (b) its post-compile CHECK.  Nothing compiles or builds yet;
# the checks fire in declaration order after the one batch compile.

ngroup=0; ncheck=0; nall=0
declare -a GOUT GSRC GENTRY
declare -a CKIND CNAME CFN CEXP CARG CSTDIN CFIX COUT CHLP CNAT

# Parallel jobs for the native builds — P7's native twins are the ONLY
# executable rows since the interpreter retired at P8.  ELM_GATE_J is the
# explicit override; otherwise the pool follows --jobs (the cores the caller
# gave the gate), floored at the pre-gatejobs 8 so --serial still builds
# 8-wide exactly as it always did.  This is where a gatejobs run gets most of
# its win: the batch compile is one node process (PHASE 2, ~half the wall
# time) and the native builds are the next biggest slice, so a row pool alone
# would leave the machine idle through both.
NATJ="${ELM_GATE_J:-$JOBS}"
[ "$NATJ" -ge 8 ] || NATJ=8

register_group() {
  local out="$1"; shift
  GOUT[$ngroup]="$out"
  GSRC[$ngroup]="$*"
  ngroup=$((ngroup+1))
}

# add_check <kind> <name> <fn> <expected> <args> <stdin> <fixture> <out> <helper> [nat-sources]
# $9 is the REGISTERING HELPER's name (run / compile_error / ...) — printed by
# the ELM_GATE_MATRIX dump so the matrix names the check the way a reader of
# this file does.  The dispatcher keys on $1 only.  ${10}, when non-empty, is
# the SOURCE LIST of the row's NATIVE build (the QBE binary of the same
# program); empty = no native row (compile_error, ...).
add_check() {
  skiprow "$2" && return 0
  nall=$((nall+1))
  CKIND[$ncheck]="$1"; CNAME[$ncheck]="$2"; CFN[$ncheck]="$3"
  CEXP[$ncheck]="$4"; CARG[$ncheck]="$5"; CSTDIN[$ncheck]="$6"
  CFIX[$ncheck]="$7"; COUT[$ncheck]="$8"; CHLP[$ncheck]="$9"
  CNAT[$ncheck]="${10:-}"
  ncheck=$((ncheck+1))
}

# run <name> <fn> <expected> [args...]
#
# Registers the compile group and the NATIVE row: the fixture builds through
# the QBE backend and the binary runs "<Mod>.<fn>" (module scanned from the
# fixture header) with the given args.
run() {
  skiprow "$1" && return 0
  local name="$1" fn="$2" exp="$3"; shift 3
  register_group "$OUT/$name.ssa" "$FIX/$name.elm"
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").$fn"
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" run "$FIX/$name.elm"
}

# run2 <name> <auxname> <fn> <expected>: multi-module fixture — <aux>.elm is
# compiled TOGETHER WITH <name>.elm (cross-module import); the native binary
# runs "<NameModule>.<fn>" scanned from the MAIN fixture header.
run2() {
  skiprow "$1" && return 0
  local name="$1" aux="$2" fn="$3" exp="$4"; shift 4
  register_group "$OUT/$name.ssa" "$FIX/$aux.elm" "$FIX/$name.elm"
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").$fn"
  add_check natrun2 "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" run2 "$FIX/$aux.elm $FIX/$name.elm"
}

# run_hostio <name> <fn> <expected> <stdin-file>
#
# STAGE 7B's arm-B row: a `Platform.program` fixture driven through the MID
# EFFECT HOST.  Like run_io it redirects stdin, and like run_io it inherits
# QBE_MIDHOST, so the SAME row is the Mid-host arm (unset/`=1`, the DEFAULT since
# stage 7 O2) or the Zig-host arm (`=0`) with no second registration.
#
# It registers NO compile group, DELIBERATELY: the corpus baseline pins the
# batch artifact set (159 groups), so a new .ssa group would move the corpus
# for a fixture whose point is a RUNTIME differential.  Same shape as
# `sigdeath`/`natdepth`: the native row builds its own binary on demand.
run_hostio() {
  local name="$1" fn="$2" exp="$3" stdin="$4"
  add_check natio "$name" "$fn" "$exp" "" "$stdin" "$FIX/$name.elm" "" run_hostio "$FIX/$name.elm"
}

# run_pipe <name> <fn> <expected>
#
# STAGE 7C's arm-B row: a `Platform.program` fixture that reads /dev/stdin,
# with stdin fed by a SLOW PRODUCER (a shell subshell: "he", a 50 ms pause,
# "llo") instead of a file.  That is what makes the read SUSPEND — the pipe is
# empty on the first read, so the leaf gets EAGAIN, polls, and the second chunk
# wakes it — which is the ONLY path that exercises the fd table (a regular file
# drains to EOF synchronously and never polls).
#
# Both arms agree because the fixture's ANSWER is the same however the bytes
# arrive: one read of five bytes or two reads of two and three.  Like
# run_hostio it registers NO compile group (the corpus baseline pins the batch
# artifact set at 159 groups) — the native row builds its own binary on demand.
run_pipe() {
  local name="$1" fn="$2" exp="$3"
  add_check natpipe "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" run_pipe "$FIX/$name.elm"
}

# run_io <name> <fn> <expected> <stdin-file>
#
# Like run(), but the native binary's stdin is redirected from
# "$FIX/input/<stdin-file>" instead of being inherited — the M6 stream-prims
# fixtures (Cmd.readLine via read-byte on fd 0) consume stdin.
run_io() {
  skiprow "$1" && return 0
  local name="$1" fn="$2" exp="$3" stdin="$4"
  register_group "$OUT/$name.ssa" "$FIX/$name.elm"
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").$fn"
  add_check natio "$name" "$fn" "$exp" "" "$stdin" "$FIX/$name.elm" "" run_io "$FIX/$name.elm"
}

# compile_clean <name>: asserts compilation SUCCEEDS (the artifact is a real
# bundle, not an "err ..." payload) but does not run it through the value
# gate — for fixtures whose value cannot be driven from argv (e.g. functions
# taking record arguments).
compile_clean() {
  skiprow "$1" && return 0
  local name="$1"
  register_group "$OUT/$name.ssa" "$FIX/$name.elm"
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").main"
  add_check ok "$name" "" "" "" "" "$FIX/$name.elm" "$OUT/$name.ssa" compile_clean
}

# compile_error <name> <expected-substring>: asserts compilation emits
# "err <message>" and that <message> contains the expected substring.  Used for
# fixtures that must FAIL to compile (duplicate/unknown names, etc.) rather than
# run through the value gate.
compile_error() {
  skiprow "$1" && return 0
  local name="$1" exp="$2"
  register_group "$OUT/$name.ssa" "$FIX/$name.elm"
  # the entry never runs (the compile errs first); <Mod>.main keeps the .ssa
  # baseline's rule uniform over every group.
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").main"
  add_check err "$name" "" "$exp" "" "" "$FIX/$name.elm" "$OUT/$name.ssa" compile_error
}

# compile_error2 <name> <auxname> <expected-substring>: the multi-module twin of
# compile_error — <aux>.elm is compiled TOGETHER WITH <name>.elm (a cross-module
# import) and the PAIR must ERR with the given message. (aliasrow_xmodule: a
# row-tail alias imported from another module, whose kinds entry is per-file.)
compile_error2() {
  skiprow "$1" && return 0
  local name="$1" aux="$2" exp="$3"
  register_group "$OUT/$name.ssa" "$FIX/$aux.elm" "$FIX/$name.elm"
  GENTRY[$((ngroup-1))]="$(module_name "$FIX/$name.elm").main"
  add_check err "$name" "" "$exp" "" "" "$FIX/$name.elm" "$OUT/$name.ssa" compile_error2
}

# out_cmp <name> <file>: compare the raw file the fixture's native run wrote
# (under "$FIX/out/") against "expected/<file>.txt".  <file> rides in the
# COUT column, which no other kind uses.
out_cmp() {
  add_check cmp "$1" "" "" "" "" "" "$2" out_cmp
}

# sigdeath <name> <fn> <expected>
#
# THE SIGNAL-DEATH CHECK (osier-rtsplit follow-up).  waitStatusCode's SIGNAL
# ARM (vendor/osier-rt/src/rt/execplan.zig:904-906, `if WIFEXITED -> EXITSTATUS;
# else 128 + (st & 0x7f)`) translates a child reaped WIFSIGNALED into 128+signum.
# Its only test was the deleted `wait/kill` prim test, and the arm SURVIVES on
# two live paths: execplan.zig's runPipeline (:970 the fork/waitpid path, :1092
# the pipeline reap) and src/effectloop.zig's reapChildren (:1042) /
# reapBlocking (:1073), the M9 event loop.  The two
# fixtures cover those two call sites — signaldeath.elm (Platform.worker ->
# synchronous) and signaldeathasync.elm (Platform.program -> effect loop) —
# and both expect 137: their plan is `sh -c 'kill -9 $$'`, so the child dies
# by SIGKILL, the status WORD is 9, and the arm must answer 128+9.
#
# WHY THE EXPECTED VALUE DISCRIMINATES: a decoder with the signal arm dropped
# answers EXITSTATUS(9) = (9 >> 8) & 0xff = 0, so it prints "0||" and cannot
# produce "137||".  That asymmetry was MEASURED, not assumed: waitStatusCode
# was mutated to the exit-only form in a scratch copy of the tree, and both
# rows failed there ("exp[137||] got[0||]") while the unmutated tree passes —
# which also rules the fixtures out as vacuous, because a child that exited
# NORMALLY with code 137 would have kept passing under the mutation.
#
# Registered WITHOUT a compile group (like `natdepth`):
# tools/osier-corpus-baseline.ssa.sha256 pins the batch's artifact set
# (149 artifacts = 149 manifest entries), so this row builds its binary on
# demand instead.
sigdeath() {
  local name="$1" fn="$2" exp="$3"
  add_check natsig "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" sigdeath "$FIX/$name.elm"
}

# runhost <name> <fn> <expected>
#
# STAGE 7D's arm-B rows: `Platform.program` fixtures that drive TaskExec
# through the EFFECT HOST.  They exist because every pre-existing `exec*` row
# is a `Platform.worker` fixture — `Runtime.runTask` runs those SYNCHRONOUSLY
# through the `exec-plan` prim, so they never construct a Program vector and
# never reach the leaf (MEASURED: green on both arms with the leaf absent).
# Like sigdeath/run_pipe/natdepth it registers NO compile group (the corpus
# baseline pins the batch artifact set at 159 groups) — the native row builds
# its own binary on demand.
runhost() {
  local name="$1" fn="$2" exp="$3"
  add_check nathost "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" runhost "$FIX/$name.elm"
}

# natdepth <name> <fn> <control-depth> <past-depth> <deep-depth> <expected-control-value>
#
# THE NATIVE OUT-OF-STACK CHECK (handoff osier-natdepth) — the arm that
# SURVIVES the interpreter's retirement (P8): it asserts the
# QBE native path's OWN resource boundary, the C stack.  Before the guard
# (tools/qbe/rt.zig), a non-tail recursion deep enough to exhaust
# RLIMIT_STACK died with a BARE SIGSEGV — non-zero, so never a silent wrong
# answer, but unnamed and unassertable.  The guard installed sigaltstack + a
# SIGSEGV handler that recognised a stack-exhaustion fault and exited 1 with
# the NAT_DEPTH_MSG diagnostic; this check pinned that property.  B4 (the
# shrink) DELETED the guard (owner decision), so the past-boundary arm now
# asserts the BARE SIGSEGV (rc 139) again — non-zero, never a silent wrong
# answer, just unnamed once more.
#
# Like `sigdeath` it registers NO compile group (the corpus baseline pins
# the batch artifact set): it builds its own native binary on demand via
# tools/qbe/qbe-mk.sh.  And because the native boundary is a BYTE budget,
# not a frame count, the check OWNS the budget instead of reading a constant:
# every budgeted arm runs with QBE_NO_RLIMIT=1 (the driver's 64 MiB raise
# suppressed) under its own `ulimit -s 1024` — a 1 MiB stack under which the
# boundary sits near 3.8k levels (256 B/level, MEASURED; see
# docs/qbe-backend.md), so <control-depth> (1000) is comfortably inside and
# <past-depth> (20000) far beyond, whatever small drift the per-level stride
# later takes.
natdepth() {
  local name="$1" fn="$2" ctl="$3" past="$4" deep="$5" exp="$6"
  add_check natdepth "$name" "$fn" "$exp" "$ctl $past $deep" "" "$FIX/$name.elm" "$OUT/$name.nat.ssa" natdepth
}

# The named diagnostic the QBE NATIVE runtime prints when the C stack is
# exhausted (tools/qbe/rt.zig's stack-depth guard: sigaltstack + a SIGSEGV
# handler that recognises a stack-exhaustion fault).  Deliberately distinct
# from DEPTH_MSG ("native" vs "call") so neither arm's grep can match the
# other backend's message.
NAT_DEPTH_MSG="native stack depth exceeded"

# intproc <name> <fn> <expected-status> <expected-stdout> <expected-stderr> [args...]
#
# THE EXTREME-Int CORNER ROW (L3-U0, design §7).  It asserts the PROCESS — exit
# STATUS plus each stream separately — because two of its rows pin a SIGNAL
# DEATH, and a signal death cannot be expressed as a stdout diff: bash prints
# the "Floating point exception" notice on ITS OWN stderr with a PID in it, so
# that notice must never reach the capture (the natdepth check routes shell
# stderr to a file for the same reason).
#
# WHY A ROW THAT PINS A CRASH IS THE RIGHT THING TO WRITE FIRST.  The language's
# Int is already an i64 at execution — `+ - *` wrap, `//` truncates toward zero
# — but no row pinned any of it, and `//0` / INT64_MIN // -1 are SIGFPE core
# dumps today.  Pinning today's measured behaviour HERE makes L3-U2's fix an
# ASYMMETRY PROOF: the divzero/minbyneg rows are green on exit 136 now, and
# green on the named halt only after the pre-check lands.  A row written at the
# same time as the fix could not tell "the fix works" from "the row was written
# to match the fix".
#
# Like sigdeath/natdepth it registers NO compile group (the corpus baseline
# pins the batch artifact set at 159 groups, and these rows change no
# compiler behaviour) — the native row builds its own binary on demand.
intproc() {
  local name="$1" fn="$2" st="$3" out="$4" err="$5"; shift 5
  add_check natproc "$name" "$fn" "$st|$out|$err" "$*" "" "$FIX/$name.elm" "" intproc "$FIX/$name.elm"
}

# intreject <name> <expected-substring>
#
# THE LOUD-REFUSAL ROW (L3-U1).  Compiles the fixture on demand and requires the
# compiler's error payload to CONTAIN <expected-substring> — the "does it refuse,
# and does it say why" half of the literal-range work.  Like intproc it registers
# NO compile group (the corpus baseline pins the batch artifact set at 159
# groups); the row owns its own compile.
intreject() {
  local name="$1" exp="$2"
  add_check natreject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" intreject
}

# elmerr <name> <expected-substring>
#
# THE ELM-SURFACE REFUSAL ROW (rank-2 U1): the fixture has to PARSE (so the row
# cannot pass on a parse failure that happens to contain the words) and be
# refused by the type checker with <expected-substring> in the payload.  Same
# mechanism as `intreject` — it registers NO compile group, so the corpus
# baseline's artifact set is unchanged, and it owns its own compile.
elmerr() {
  local name="$1" exp="$2"
  add_check natreject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" elmerr
}

# letrow <name> <fn> <expected> [args...]
#
# THE BINDING-OPERATOR ROWS (`let*` / `let+ … and+`, handoff letstar).  The
# construct is a PURE PRE-TYPECHECK DESUGAR in the parser (`Elm/Parser/
# Expression.elm`), so these rows are ordinary value rows — what they pin is
# that the desugared `andThen` / `map2` call has the RIGHT SHAPE: the callback
# in the function position (a swapped desugar does not typecheck at all), the
# body inside the callback (a dropped body answers a different number), and the
# second `and+` operand actually threaded through `map2` (a `map`-only desugar
# answers 1 on the short-circuit row instead of the marker).
#
# Like sigdeath/intproc it registers NO compile group (the corpus baseline pins
# the batch artifact set at 159 groups, and these rows change no compiler
# behaviour for any existing fixture) — the native row builds its own binary on
# demand, and pins STDOUT against expected/<name>.txt exactly as `run` does.
letrow() {
  local name="$1" fn="$2" exp="$3"; shift 3
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" letrow "$FIX/$name.elm"
}

# stagerow <name> <fn> <expected> [args...]
#
# THE STAGING-SURFACE ROWS (`.< e >.` quote / `.~e.` splice, handoff H1a).  The
# construct is a PURE PRE-TYPECHECK DESUGAR in the parser, so these are ordinary
# value rows: what they pin is the SHAPE of the desugared `Staging.quote` call —
# the text pieces in source order, a splice's expression evaluated in the
# ENCLOSING scope, and the empty template as the empty string.
#
# Like letrow/sigdeath it registers NO compile group (the corpus baseline pins
# the batch artifact set at 159 groups), and its own native build carries
# `core-libs/Staging.elm` in the SOURCE GROUP: the desugar names
# `Staging.quote`, the lib is not part of the fixed corpus yet (that list lives
# in run.js, which another arc holds), so a module opts in with `import Staging`
# and the fixture compiles it beside itself — the `run2` aux-module shape.
stagerow() {
  local name="$1" fn="$2" exp="$3"; shift 3
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" stagerow "$CDIR/core-libs/Staging.elm $FIX/$name.elm"
}

# stagereject <name> <expected-substring>
#
# THE LOUD-REFUSAL ROW for a fixture that needs `Staging` IN SCOPE to reach its
# real error — compiles core-libs/Staging.elm WITH the fixture and requires the
# payload to contain <expected-substring>.  Without the lib the desugar's
# qualified name would fail first and mask the error the row is about.  Like
# intreject it registers NO compile group.
stagereject() {
  local name="$1" exp="$2"
  add_check stagereject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" stagereject
}

# stagesame <fixture-name> <expected-file>
#
# THE RE-PARSEABILITY ROW (H1a): the fixture's SOURCE must be byte-identical to
# expected/<expected-file>.txt.  It is what turns "the text the generator prints
# is real Osier source" into a MEASURED claim instead of a comment: expected/
# stagegen.module.txt is the RAW text `stagegen.elm` emits, and this row pins it
# to the `stageemit.elm` fixture, which the `stagerow ... stageemit` row compiles,
# typechecks and RUNS.
stagesame() {
  add_check samefile "$1" "" "$2" "" "" "$FIX/$1.elm" "" stagesame
}

# --- H4: THE COMPILE-TIME STAGING HOOK (`--stage`) ---
#
#   QBE_ENTRY=<Mod>.<fn> node run.js --stage <Gen>.<entry> <gen-src…> -- <src…> <out.ssa>
#
# ONE driver invocation runs the generator on the INTERPRETER lane at compile
# time (no emit, no qbe, no cc), takes its RESULT as the text of a module,
# writes that text into the staging dir and compiles it TOGETHER with the
# sources after the `--`.  The generated text is therefore RE-PARSED and
# RE-TYPECHECKED like any source — that re-check is v1's whole soundness
# discipline, and the `stagerefuse` rows are what make it fail-able.
#
# WHY TWO SOURCE LISTS (MEASURED): stage 1 typechecks its WHOLE source set
# before it runs anything, so a single list carrying the stage-2 program too is
# refused at the program's own reference to the generated name ("type error at
# 16:21: unknown name: classify") — the hook could not be used for the case it
# exists for.  The `--` split is the spike's proven shape.
#
# Like stagerow/letrow/expandrow these register NO compile group: the corpus
# baseline pins the batch artifact set at 159 groups.  Each row owns its own
# --stage invocation (~6 s: the corpus is parsed and typechecked twice, once per
# stage).  The staging dir is under $OUT, so the text that was compiled is
# inspectable after a failure.

# The generator every positive --stage row uses (module + entry of the K1-shaped
# description-list unroller in stagehook_gen.elm).
STAGE_GEN="StageHookGen.emit"

# stagehook <name> <expected>: THE END-TO-END ROW — one --stage invocation, then
# qbe + cc + run on the .ssa it produced, so the value is the STAGED program's
# behaviour and nothing else.
stagehook() {
  add_check stagehook "$1" main "$2" "$STAGE_GEN stagehook_gen" "" "$FIX/$1.elm" "" stagehook
}

# stagehooktwin <name> <twin> <fn> <expected>: compiles the HAND-WRITTEN TWIN
# pair through the ordinary native path (no compile group) and requires the same
# value — the half that proves the generated text is REAL SOURCE with the same
# behaviour, not just a matching string.
stagehooktwin() {
  add_check natrun2 "$1" "$3" "$4" "" "" "$FIX/$1.elm" "" stagehooktwin "$FIX/$2.elm $FIX/$1.elm"
}

# stagetext <name> <twin>: THE TEXTUAL ROW — the module the hook WROTE must be
# byte-identical to the hand-written twin fixture (the `stagesame` precedent,
# one level stronger: the compared artifact is the hook's own output file).
stagetext() {
  add_check stagetext "$1" main "$2" "$STAGE_GEN stagehook_gen" "" "$FIX/$1.elm" "" stagetext
}

# stagedet <name> <twin>: THE DETERMINISM ROW (§9.7) — two --stage runs into two
# staging dirs must answer byte-identical text.
stagedet() {
  add_check stagedet "$1" main "$2" "$STAGE_GEN stagehook_gen" "" "$FIX/$1.elm" "" stagedet
}

# stagerefuse <name> <expected-substring>: THE LOUD-REFUSAL ROW — the generator
# fixture's own `.emit` answers text the build must refuse, and the refusal must
# carry <expected-substring> (the checker's words, or the driver's named rule).
# The stage-2 program is the trivial `stagehook_plain.elm`, so the only error in
# the group is the one the generated text carries.
stagerefuse() {
  add_check stagerefuse "$1" "" "$2" "" "" "$FIX/$1.elm" "" stagerefuse
}

# stagetypes <name> <expected-stem>: M1 U3's REPORTING ROW — one `--stage`
# invocation with OSIER_TYPES_OUT=1, then TWO byte comparisons: the driver must
# have written `<out>.ssa.types.json` (the group's closed annotation holes) and
# `$OSIER_STAGE_DIR/M1Types.elm` (`module M1Types exposing (typesJson)`), and
# both must equal `expected/<stem>.types.json` / `expected/<stem>.M1Types.elm`.
# The stage-2 fixture carries an annotation hole, so an empty report, a report
# rendered from the scheme instead of the hole, or a second renderer on the JS
# side each reds here. Like the other stage rows it registers NO compile group.
stagetypes() {
  add_check stagetypes "$1" main "$2" "$STAGE_GEN stagehook_gen" "" "$FIX/$1.elm" "" stagetypes
}

# stagelabel <name> <expected>: A7b's LABEL-TERM PROOF ROW — one `--stage`
# invocation whose generator reads a WITNESS'S LABEL at compile time through
# `labelName` and emits it as the staged module's text, so the value the staged
# program prints came from a label-typed value (a label term is tied to its
# index BY CONSTRUCTION: `Label "x" : Label "x"`), not from a string literal
# written in the stage-2 source.  The `stagehook` check does the work.
stagelabel() {
  add_check stagehook "$1" main "$2" "LabelGen.emit labelgen_gen" "" "$FIX/$1.elm" "" stagehook
}

# --- L1: THE STAGED-INTERPRETER DEMO (examples/research/staged-interp) ---
#
# THE FLAGSHIP: a GADT DSL (`StagedDsl.Expr env a`, indexed by its result type
# and by a de Bruijn environment), STATIC PROGRAMS as values of it, and a STAGED
# INTERPRETER (`StagedGen.compile`) that cases over the static value and emits
# the RESIDUAL TEXT through H1a's quotes/splices.  The residual is written by
# H4's `--stage` hook and compiled together with `StagedMain.elm`, which knows
# nothing about the DSL — so the staged program contains no tag dispatch and no
# interpreter walk.  `StagedTwin.elm` is the GENERIC interpreter over the SAME
# static values, run natively: the baseline the staged program must agree with
# byte for byte and (in tools/osier-staged-interp.sh) beat.
#
# The demo lives in examples/research/staged-interp/ (the paper's examples home)
# and its README.md is the note; these rows pin it.  Like the stagehook rows
# they register NO compile group — the corpus baseline pins the batch artifact
# set at 159 groups, and each row owns its invocation.
SI="$ROOT/examples/research/staged-interp"
SI_GEN="StagedGen.emit"

# stagedinterp <name> <expected>: THE END-TO-END ROW — one `--stage`
# invocation (the generator runs on the interpreter lane over the DSL and the
# static programs), then qbe + cc + run on the .ssa it produced.  The expected
# value is the join of the corpus answers and the timed workload's sum, so the
# row is green only when every constructor and both indices agree with the twin.
stagedinterp() {
  add_check stageinterp "$1" main "$2" "" "" "$SI/StagedMain.elm" "" stagedinterp
}

# stagedinterptwin <name> <expected>: THE TWIN ROW — the SAME static programs
# through the generic interpreter, built natively and required to answer the
# SAME bytes.  A green pair is the oracle's behavioural half: two independent
# executions of one DSL value (compiled residual vs interpreted walk) that
# cannot both be right by accident.
stagedinterptwin() {
  add_check natrun2 "$1" main "$2" "" "" "$SI/StagedTwin.elm" "" stagedinterptwin \
    "$SI/StagedDsl.elm $SI/StagedPrograms.elm $SI/StagedTwin.elm"
}

# stagedinterpdet <name> <generated-module>: THE DETERMINISM ROW (§9.7) — two
# `--stage` runs into two staging dirs must write byte-identical text.
stagedinterpdet() {
  add_check stageinterpdet "$1" main "$2" "" "" "$SI/StagedMain.elm" "" stagedinterpdet
}

# stagedinterptext <name> <generated-module> <expected-basename>: THE ROW-STORY
# ROW — the residual module the hook WROTE must be byte-identical to
# expected/<expected-basename>.txt, so the variable NAMES in the residual are
# pinned and not only the answers it computes.  The two-variable program's line
# is `answer5 x y = (x + y)`: the names are the ROW LABELS the program carries,
# so a counter (`v0`/`v1`) or a reordered row is a RED row, which is the textual
# half of the label story.
stagedinterptext() {
  add_check stageinterptext "$1" main "$2" "$2 $3" "" "$SI/StagedMain.elm" "" stageinterptext
}

# --- L1c/L1d U3: THE TYPED PATH (`.[ e ].` -> `Code ctx τ`) ---
#
# The same flagship, through the TYPED staged interpreter: `StagedTypedGen`'s
# `compile : type env a. Expr env a -> Code env a` builds each residual fragment
# from a typed quote (`.[ e ].`) and a splice (`.~e.`), so the CHECKER — not a
# comment — keeps a `Bool` fragment out of an `Int` hole and keeps a token's
# CONTEXT honest.  `render : Code {} a -> String` is the one-way door the emit
# needs and takes CLOSED code only; `codeOfInt : Int -> Code ρ Int` the only
# value->text lift.  Since L1d U3 the typed route stages the WHOLE flagship: an
# open program's token is a label REFERENCE (`ref (Label "x")`, licensed by the
# quote's context) and the emit wraps each body in the BINDER that names it, so
# the residual is lambda-shaped (`answer5 = (\x -> (\y -> (x + y)))`, the
# owner's D1) and every free identifier in it is bound by a residual lambda of
# the same name.  `stagedtypedopen` pins the no-binder negative.
SI_TYPED_GEN="StagedTypedGen.emit"
SI_TYPED_OPEN_GEN="StagedTypedOpenGen.emit"
SI_TYPED_SRC="$CDIR/core-libs/Staging.elm $SI/StagedDsl.elm $SI/StagedPrograms.elm $SI/StagedTypedGen.elm"

# stagedtyped <name> <expected>: THE TYPED END-TO-END ROW — one `--stage`
# invocation of the typed generator, then qbe + cc + run.  The expected line is
# the RAW route's FULL line (all seven fields), so a green row is the two routes
# agreeing on every program, both indices and the workload.
stagedtyped() {
  add_check stagedtyped "$1" main "$2" "" "" "$SI/StagedTypedMain.elm" "" stagedtyped
}

# stagedtypedtext <name> <generated-module> <expected-basename>: THE TYPED
# RESIDUAL ROW — the module the hook WROTE is pinned byte for byte, so the
# typed route's TEXT is pinned and not only its values.  The pin is
# LAMBDA-SHAPED: a checked binder cannot live on a raw template's definition
# LHS, so the typed route's residual is `answer5 = (\x -> (\y -> (x + y)))` and
# the raw route's pin (`answer5 x y = (x + y)`) stays untouched beside it.
stagedtypedtext() {
  add_check stagedtyped "$1" main "$2" "text $2 $3" "" "$SI/StagedTypedMain.elm" "" stagedtypedtext
}

# stagedtypedopen <name> <refusal-text>: THE NO-BINDER ROW — the same
# generator driven by an OPEN program (p3) with NO BINDER: the token makes the
# fragment `Code { x : Int } Int`, `render` takes `Code {} a`, and stage 1 must
# answer the CHECKER'S refusal by name.  This is what makes "a token reaches the
# residual only inside a binder naming its label" a measured claim; a lift that
# let open code out reds it.  <refusal-text> is the CHECKER's words only — the
# helper supplies the `open ` mode word the dispatch strips, so the row's args
# column reads `open <refusal-text>`.
stagedtypedopen() {
  add_check stagedtyped "$1" "" "$2" "open $2" "" "$SI/StagedTypedMain.elm" "" stagedtypedopen
}

# stagedtypeddet <name> <generated-module>: THE TYPED DETERMINISM ROW (§9.7) —
# two `--stage` runs into two staging dirs must write byte-identical text.  The
# typed route's residual is the WHOLE flagship (binders, references and the
# 511-node workload), so this is where "the residual is a pure function of the
# program" is pinned for the typed path too.
stagedtypeddet() {
  add_check stagedtyped "$1" main "$2" "det $2" "" "$SI/StagedTypedMain.elm" "" stagedtypeddet
}

# stagedtypedoracle <name> <expected>: THE BYTE-IDENTITY ORACLE — a native
# binary that runs BOTH compilers over the same static programs and compares
# their text byte for byte, modulo the binder's lambda (`p1=ok:p2=ok:pb=ok:
# p3=ok:p4=ok:p5=ok:bench=ok`).  The two routes are independent by construction
# (concatenation vs spliced templates), so this is the claim a value comparison
# cannot make.
stagedtypedoracle() {
  add_check natrun "$1" main "$2" "" "" "$SI/StagedTypedOracle.elm" "" stagedtypedoracle \
    "$CDIR/core-libs/Staging.elm $SI/StagedDsl.elm $SI/StagedPrograms.elm $SI/StagedGen.elm $SI/StagedTypedGen.elm $SI/StagedTypedOracle.elm"
}

# --- LINKS VIA STAGING (examples/research/links-staging) ---
#
# THE LINKS BOILERPLATE AS A STAGED LIBRARY.  `LinksGen.linksOf` walks the
# reified route list (`LinksDsl.alts`) at stage 1 and emits the trout-shaped
# `Links` record as raw text; the `--stage` hook writes that text as a module,
# the compiler RE-PARSES AND RE-TYPECHECKS it, and the consumer
# (`LinksMain`/`LinksOracle`) compiles against it.  No src/ file is involved:
# the whole feature is `Code` + the hook, exactly like the staged-interp
# flagship.
#
# WHAT THE FIELD NAMES REST ON (the owner's D1, and the measured seam): a field
# name is RAW TEXT (`labelName lbl`), because a computed string cannot enter a
# typed quote — a quote's text is its SOURCE SLICE — so the name's licence is
# the A7b label tie (the generator and the consumer's `getField (Label …)` are
# the same label) PLUS the stage-2 re-check, which is what `links_mismatch`
# makes fail-able.  The identifiers INSIDE a field's value are binder-licensed
# (`render` of a closed quote), and `links_openrender` pins the open-code door.
#
# Like the stagedtyped/stagehook families these rows register NO compile group
# (the corpus baseline pins the batch artifact set at 167 groups), so every row
# owns its own `--stage` invocation.
LS="$ROOT/examples/research/links-staging"
LS_GEN="LinksGen.emit"
LS_SRC="$CDIR/core-libs/Staging.elm $LS/LinksDsl.elm $LS/LinksGen.elm"

# linkstab <name> <fixture> <expected> <args>
#
# One row of the links family; $args selects the property (see the `linksstage`
# dispatch): empty = end to end, `text <mod> <exp>` = the residual module is
# pinned byte for byte, `det <mod>` = two runs agree, `refuse <substr>` = the
# build is refused and the payload carries <substr>.
linkstab() {
  add_check linksstage "$1" main "$3" "$4" "" "$2" "" linkstab
}

# --- ROUTERGEN (examples/research/router-staging) ---
#
# THE ROUTE TABLE AS A VALUE, and the handlers' request records as the
# CHECKER'S OWN REPORT (M2 U1).  `Routes.routes` is a `List Route` — a label,
# its path segments (literals plus typed params) and a handler name — and
# `App.elm`'s handlers write their request type as an annotation hole (`_`), so
# M1's reporting channel (OSIER_TYPES_OUT=1) is the only producer of the record
# the router will be generated against.  U2's generator reads that report; U1's
# rows pin the two ends it depends on:
#
#   `router_app`   — the handlers and the route list compile and RUN with no
#                    generated code at all, so a red here is a handler/DSL
#                    defect and never the generator's.
#   `router_types` — inv 1 of the two-invocation driver: one `--stage`
#                    invocation with the flag ON writes `<out>.ssa.types.json`
#                    AND `$OSIER_STAGE_DIR/M1Types.elm`, both pinned byte for
#                    byte (the `stagetypes` double pin).  A silent `[]` report
#                    (a refused group carries one) reds HERE rather than
#                    mysteriously inside the generator.
#
# U2 adds the generator itself (`RouterGen.emit`) and its two rows, both driven
# by the TWO-INVOCATION driver (one invocation is MEASURED impossible: M1Types
# is written after stage 1 has typechecked its source list):
#
#   `router_main`      — inv 1 (the report) then inv 2 (RouterGen over it, the
#                        generated module re-parsed and re-typechecked beside
#                        Routes/App/RouterMain), then qbe + cc + run.
#   `router_emit_text` — the same driver, the generated module pinned BYTE FOR
#                        BYTE, so the dispatch text is the driver's real output
#                        and not a plausible reconstruction.
#
# Like the links/staged rows these register NO compile group — the corpus
# baseline pins the batch artifact set — so each row owns its invocations.
RSA="$ROOT/examples/research/router-staging"
RSA_APP="$RSA/Routes.elm $RSA/App.elm"
RSA_GEN="RouterGen.emit"

# routerstab <name> <expected> <args>
#
# One row of the router family; $args selects the property (see the
# `routerstage` dispatch): `app` = plain compile + qbe + cc + run (no compile
# group, no staging), `types` = inv 1's two byte-pinned artifacts,
# `main` = the two-invocation driver end to end, `text <mod> <exp>` = the same
# driver with the generated module pinned byte for byte, `oracle` = the same
# driver with the hand-written twin (`RouterOracle.elm`) compiled in the
# stage-2 group, `det <mod>` = two runs agree byte for byte, `refuse <fix>
# <substr>` = stage 2 refuses the generated module and the payload carries
# <substr>, `refuse1 <fix> <substr>` = STAGE 1 refuses (no module is written).
routerstab() {
  add_check routerstage "$1" main "$2" "$3" "" "$RSA/App.elm" "" routerstab
}

# expandrow <fixture-name>
#
# THE EXPANSION STEP'S ROWS (handoff expand): the Osier-only surface syntax
# (`let*`, `let+ … and+`, `.< … >.`) is pre-lowered to plain Elm on a COPY of
# `src/` by src/Expand.elm, so real elm 0.19.2 can keep building compiler.js
# while the tree's own sources sit in Osier's grammar.  Each row expands
# tests/expand-fixtures/<name>.elm through tools/elm-make-expanded.sh and
# requires the text to be BYTE-IDENTICAL to expected/<name>.txt.
#
# What the rows pin, one per fixture: `letstar` the operand/parenthesization
# matrix (every non-atom operand shape must come back parenthesized, the body
# must not), `argument` the CORRECTNESS-CRITICAL case where the construct was an
# UNPARENTHESIZED argument (`f let* x = e in b`) and the replacement would
# re-associate without its own parentheses, `nesting` innermost-first expansion
# through all three part positions (body, operand, splice), `letplus` the
# two-operand `map2` shape, `quotes` the raw-text/escape/splice reconstruction,
# and `noedits` BYTE IDENTITY on a module with no construct — which is what
# makes the expansion a no-op on today's src/ (and pins that a real `andThen` /
# `map2` / `Staging.quote` call is never mistaken for a construct).
#
# Like letrow/stagerow it registers NO compile group (the corpus baseline pins
# the batch artifact set at 159 groups) — the row owns its own expansion, which
# is a text transform with no compile step.  The expander itself is built by
# tools/elm-make-expanded.sh from src/ExpandMain.elm, so this row needs `elm` on
# PATH (the gate's other rows need only compiler.js).
expandrow() {
  add_check expand "$1" "" "expected/$1.txt" "" "" "$EXPAND_FIX/$1.elm" "" expandrow
}

run fib        fib        "$(read_expected fib)"        10
run rtl1       main       "$(read_expected rtl1)"
run rtl2       main       "$(read_expected rtl2)"
run sub        sub        "$(read_expected sub)"        10 3
run sub        sub        "-7"                           3 10
run div        main       "$(read_expected div)"
run nested     main       "$(read_expected nested)"
run closure    main       "$(read_expected closure)"
# --- S2.5 lex-frame (let/endlet core) fixtures: off-by-one env height, .cur
# reconstruction of a let-bound capture, and deep non-tail recursion from a
# let-body (depth-guard fallback). ---
run letread     main       "$(read_expected letread)"
run letclosure  main       "$(read_expected letclosure)"
run letdeeprec  main       "$(read_expected letdeeprec)"
# ==================== DEFUNC U2: THE VALUE HALF OF RULE A ====================
# `tests/elm-fixtures/defuncv.elm` — one function per boundary of the
# defunctionaliser (src/Mid/Qbe/Defunc.elm, rule A: a one-def one-use saturated
# let-lambda becomes a direct `defunc$` call).  THE GOLDENS ARE THE KNOB-OFF
# ANSWERS: each value below was measured twice, with the pass ON (the default
# word-arm compile) and with QBE_NODEFUNC=0, and the two runs agree — the pass
# must not change what a program MEANS.  Structural assertions (which symbol the
# call site emits, whether the raw capture is reboxed) live in TestMain's
# DEFUNC U2 rows; these rows are the differential.
#
# These are `run` rows (natrun + a compile group) because the unit is the
# compiler's DEFAULT path, not an opt-in: a row that bypassed the group would
# stop proving the default compile.  Each row names its own ENTRY, so the group
# output (shared, like `sub`'s two rows) does not carry the verdict — PHASE 2.5
# rebuilds every native from the row's own sources and entry.
#
#   main         tailSite 3 + overapp 3 + nested 3 = 4 + 6 + 5
#   tailSite     one-use saturated lambda, TAIL site, arity 2 -> real `tcall`
#   nonTailSite  the same lift at a NON-TAIL site -> ordinary call
#   twoUse       used TWICE: stays dynamic, both `rt_apply` dispatches
#   strCap       a String capture
#   listCap      a LIST capture (a heap object crossing into the lifted defun)
#   recCap       a RECORD capture
#   recSelf      a RECURSIVE enclosing defun: the self-call is untouched
#   overapp      OVER-APPLIED (one param, two args): not saturated, dynamic
#   nested       a one-use lambda INSIDE the lifted body: rule A does not
#                recurse — the inner lambda is never even examined (it is not
#                counted by any deny counter) and keeps its closure
#   multiCap     TWO captures (arity 3, still inside the tcall budget)
#   rawCap       the capture is an Int local held UNBOXED (S4-w): the call site
#                reboxes it, and the row is green under QBE_HEAP_MB=16 churn
run defuncv    main       "15"
run defuncv    tailSite   "4"                3
run defuncv    nonTailSite "90"              5
run defuncv    twoUse     "9"                3
run defuncv    strCap     '"ab!"'
run defuncv    listCap    "13"               1
run defuncv    recCap     "6"                3
run defuncv    recSelf    "3"                3
run defuncv    overapp    "6"                3
run defuncv    nested     "5"                3
run defuncv    multiCap   "211"              1 2
run defuncv    rawCap     "14"               3
# ==================== AFFINE U2: RULE E-CTOR (the ctor-cell elision) ====================
# `tests/elm-fixtures/affinev.elm` — one function per shape of RULE E-CTOR
# (src/Mid/Qbe/Affine.elm): a constructor cell that is built and immediately
# taken apart by a `case` never exists — the pattern's binders are bound to the
# constructor's FIELD VALUES and no cell is allocated.  THE GOLDENS ARE THE
# KNOB-OFF ANSWERS: every value below was measured twice, with the pass ON (the
# default word-arm compile) and with QBE_NOAFFINE=0, and the two runs agree —
# the pass must not change what a program MEANS.  The structural half (no cell
# call, no tag test, and the four refused shapes keeping theirs) lives in
# TestMain's AFFINE U2 rows; these rows are the differential.
#
#   main        the sum of every row below (186)
#   direct      shape (B): the `case` scrutinee IS the constructor call
#   binder      shape (A): a let-bound cell whose ONE use is the scrutinee
#   shared      the SAME binder read by TWO `case`s: NOT elided
#   captured    the only use is inside a nested let-function: NOT elided
#   nested      the taken alt has a LITERAL sub-pattern: NOT elided
#   wild        a wildcard alt AFTER the constructor alt: the ctor alt is taken
#   esc         the cell is handed to a CALL: it escapes, NOT elided
#   twoAlt      a NON-matching constructor alt first, then the matching one
#   nobind      the pattern binds NOTHING (`Box _`)
#   pair        TWO fields, both bound (element 1 -> arg 1, element 2 -> arg 2)
#   litArg      the constructor's argument is a LITERAL (`Box 7`)
#   retRead     the cell is RETURNED by its binder: NOT elided, read back
run affinev    main       "186"
run affinev    direct     "11"               10
run affinev    binder     "11"               10
run affinev    shared     "30"               10
run affinev    captured   "23"               10
run affinev    nested     "6"                5
run affinev    wild       "10"               10
run affinev    esc        "10"               10
run affinev    twoAlt     "12"               10
run affinev    nobind     "7"                10
run affinev    pair       "34"               3 4
run affinev    litArg     "17"               10
run affinev    retRead    "15"               10
# ==================== P4: THE OBSERVED-SLOT BLOCK ====================
# `tests/elm-fixtures/p4slotgap.elm` — a nested let-function that captures TWO
# enclosing values, one of them a constructor cell whose ONE use is the `case`
# inside it (so the cell stays and the enclosing frame carries slots that die
# before the closure is built — the padding the coalescer's observed-block move
# reclaims).  `Rt.closure` receives the capture block's BASE as a boxed number
# and `Rt.closureFill` reads BOTH words through it, so this row is the semantic
# oracle for the move: the block's slots are renumbered (MEASURED: the frame
# 168 -> 152 bytes and the base %s5 -> %s2) and word 8 must still be the second
# capture.  The structural half lives in TestMain's P4 rows.
run p4slotgap  main       "43"
# ==================== AFFINE U3: RULE C1 (the cons-spine relink) ====================
# `tests/elm-fixtures/affince.elm` — one function per shape of RULE C1
# (src/Mid/Qbe/Affine.elm): a list built in this frame and handed to a
# SPINE-REBUILDING callee (`f xs = … y :: f rest …`) has its own cells relinked
# in place instead of a fresh spine being allocated cell by cell.  THE GOLDENS
# ARE THE KNOB-OFF ANSWERS: every value below was measured twice, with the pass
# ON (the default word-arm compile) and with QBE_NOAFFINE=0, and the two runs
# agree — the pass must not change what a program MEANS.  The structural half
# (the lifted `affine$…` variant, the two barrier stores, and the four refused
# shapes keeping their copying body) lives in TestMain's AFFINE U3 rows; these
# rows are the differential.
#
#   main        the sum of every row below (376)
#   relink      an APPEND-shaped seat with a fresh argument: the cdr relinks
#   maphead     a MAP-shaped seat (the head is a CALL): BOTH slots rewritten
#   trunc       a TAKE-shaped seat (base `[]`, behind an `if`): the tail is cut
#   shared      the SAME list handed to TWO calls: NOT relinked
#   callarg     the argument is a CALL RESULT, not a fresh list: NOT relinked
#   emptyArg    the fresh list is EMPTY: the empty alt is taken
#   consTail    a fresh `cons` whose tail is a fresh literal: fires
#   deep        twenty cells relinked in one walk (the barrier's shape)
# `param` is exercised through `main` only: its argument is a LIST, and the
# native entry's argv decoding takes ints/floats, so it has no row of its own.
run affince    main       "376"
run affince    relink     "15"
run affince    maphead    "36"
run affince    trunc      "30"
run affince    shared     "37"
run affince    callarg    "10"
run affince    emptyArg   "4"
run affince    consTail   "10"
run affince    deep       "231"
# Self-tail INSIDE a lex frame: rebuilds lex[] in place at the tail, the path
# that carries the whole lex[] win (the hot list loops are self-tail recursive).
run lexselftail main       "$(read_expected lexselftail)"
run applytwice main       "$(read_expected applytwice)"
run countdown  countdown  "$(read_expected countdown)"  100000
run eqlist     main       "$(read_expected eqlist)"
run const      answer     "$(read_expected const)"
run partial    main       "$(read_expected partial)"
run subpartial main       "$(read_expected subpartial)"
run overapply  main       "$(read_expected overapply)"
# (apply-dispatch U5a) the STATIC PARTIAL: `add3` is 3-arity, so every
# `add3 x` / `add3 x y` here is an under-applied site through the runtime's
# closure machinery — the tail one, a let-bound one, one passed as an argument,
# one with TWO captures, plus 300 partials held ACROSS collections (a kind-6
# cell's capture block is GC-scanned, so a hand-built one that is not moves or
# frees silently).  The value is the oracle; the emit's `q_Rt_x2eapplyStatic`
# call sites are the structural half.
run part3      main       "$(read_expected part3)"
run curry      main       "$(read_expected curry)"
run opvalue    main       "$(read_expected opvalue)"
run crossref   main       "$(read_expected crossref)"
run selfqual   main       "$(read_expected selfqual)"
# --- M2: case/pattern compiler, ADTs, records, short-circuit ---
run listcase    main       "$(read_expected listcase)"
run adteval     main       "$(read_expected adteval)"
run adtcase     main       "$(read_expected adtcase)"
run letcase     main       "$(read_expected letcase)"
run countcase   main       "$(read_expected countcase)"
run symeq       main       "$(read_expected symeq)"
run fdstream    main       "$(read_expected fdstream)"
run patterns    main       "$(read_expected patterns)"
run boolcase    main       "$(read_expected boolcase)"
run records     main       "$(read_expected records)"
run shortcircuit main      "$(read_expected shortcircuit)"
# --- M3: prelude (List API over 1000 elems), strings, multi-module ---
run biglist    main       "$(read_expected biglist)"
run strings    main       "$(read_expected strings)"
run2 multimod  auxlib     main       "$(read_expected multimod)"
# --- M4: floats ---
run floatlit     main  "$(read_expected floatlit)"
run floatarith   main  "$(read_expected floatarith)"
run floatdiv     main  "$(read_expected floatdiv)"
run floatmix     main  "$(read_expected floatmix)"
run floatcmp     main  "$(read_expected floatcmp)"
run floatfun     area  "$(read_expected floatfun)"     2.0
run floatpartial main  "$(read_expected floatpartial)"
run floatineq    main  "$(read_expected floatineq)"
# --- M4b: String.toFloat — the exponent path and the sign arm ---
# MEASURED before this unit: `String.toFloat "6.022e23"` answered
# 6039713751687496000, "1e22" answered 1864712049423024000, "1e308" and
# "5e-324" answered 0, and "-2.5e-3" answered Nothing — only the small
# exponents were right.  The conversion was a hand-rolled Int significand
# divided by a power of ten: the shift wrapped i64 past 2^63, `pow10Float` was
# itself Int arithmetic (pow10Float 19 printed -8446744073709551616), and the
# grammar walk rejected a leading sign.  It now routes the digits to libc's
# strtod (the runtime's `strToFloat` seat — the call the printer's
# shortest-round-trip search already uses) and keeps only the grammar
# validation in Elm, because strtod accepts far more than String.toFloat may.
#
# WHY intproc AND NOT run: these rows change no compiler behaviour the batch
# corpus pins, and `run` registers a compile GROUP, which would move the
# 159-group baseline.  intproc owns its own build (like intcorner/intbig).
#
# THE EXPECTATIONS ARE NODE'S, not this compiler's: String.fromFloat re-renders
# in JS Number::toString form, so each value below is exactly what node prints
# for String(parseFloat(s)).  `bits` compares the raw doubles with `==`
# instead (exact), because the runtime printer truncates a float's FIXED
# expansion at 64 bytes — which is why `denormal` pins 5e-324 SCALED by 1e308
# (4.9406564584124655e-16 is 33 bytes and its 17 digits are the denormal's)
# and `bits` carries the unscaled 5e-324, 1e308, the max double and the min
# normal.  `rejects` pins the grammar boundary: every shape in it is one
# strtod ACCEPTS and String.toFloat must not.
#
# FAIL-ABILITY: each row is red by one digit — flip a character of its
# expectation (or of the literal in the fixture, for the `bits`/`rejects`
# rows) and the diff prints the measured value beside it.
intproc tofloatexp e6022    0 '"6.022e+23"'              ""
intproc tofloatexp eneg7    0 '"1e-7"'                   ""
intproc tofloatexp denormal 0 '"4.9406564584124655e-16"' ""
intproc tofloatexp negfrac  0 '"-0.0025"'                ""
intproc tofloatexp plain    0 '"1.602177"'               ""
intproc tofloatexp bigexp   0 '"1e+22 1e+23"'            ""
intproc tofloatexp tinyexp  0 '"1e-22"'                  ""
intproc tofloatexp bits     0 '"ok ok ok ok ok ok ok ok"' ""
intproc tofloatexp rejects  0 '"Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing Nothing"' ""
# --- GAP-E E2: THE LITERAL FLIP (plan.md §2.1's measured trap) ---
# MEASURED before the flip: `f : Float -> Float; f x = x + 1.0; main = f 3`
# answered 4.0 only through the VM's dynamic promotion — the argument token was
# materialized `storew tagNumber; storel 3` — and any consumer trusting the
# checker's Float-ness (the raw `loadd` of the parameter payload) read the i64
# bits and answered 1.0, both exit 0.  A token the checker types EXACTLY Float
# now constructs `LFloat` (the CONSTRUCTOR IS THE TYPE CARRIER), which Lower
# emits as `storew tagFloat` + the double: tagFloat BY EMIT.  The Int twin, an
# unannotated (FLEX `number`) literal and the two negation arms are the deny
# controls.  Expectations are node's/the runtime printer's, not this
# compiler's output: an integral float prints with the ".0" suffix.
#
# WHY intproc AND NOT run: like the tofloatexp rows these change no compiler
# behaviour the batch corpus pins (the flip moves only programs with a
# Float-typed integer token, and no gate group has one), and `run` registers a
# compile GROUP, which would move the 159-group baseline.
intproc typelit floatarg 0 '4.0'  ""
intproc typelit intarg   0 '4'    ""
intproc typelit flexlit  0 '3'    ""
intproc typelit negfloat 0 '-3.0' ""
intproc typelit negint   0 '-3'   ""
# --- GAP-E E3a: THE SPECIALISER'S LITERAL OPERAND (tools/bench/monoarith.elm's
# shape, whose header says a literal argument "constrains nothing") ---
# MEASURED before E3a: `fibPoly : number -> number; main = fibPoly 20` left the
# call site `untyped` (no argument position could type the scheme) and emitted
# no clone at all.  `argTypeOf` now types a literal operand from its own
# constructor — `LNumber` is Int — so the site derives `number := Int` and
# `fibPoly` is cloned at `Int -> Int` (the `.ssa` carries
# `$q_Monolit_x2efibPoly_x24Int_x20_x2d_x3e_x20Int`).  The row asserts the
# ANSWER because a clone is the same function better typed: a wrongly derived
# instantiation moves the fib value.  It must hold identically under
# QBE_NOMONO=1 (a clone that changes behaviour is a wrong clone).
#
# WHY intproc AND NOT run: this row registers no compile group, so the
# 159-group corpus baseline does not move; the row builds its own binary.
intproc monolit main 0 '6765' ""
# --- MX: terminal pure-core composed programs (main : Int / String) ---
run mxint     main   "$(read_expected mxint)"
run mxstring  main   "$(read_expected mxstring)"
# --- M6: I/O effects runtime (self-hosted Platform; stream prims) ---
# iofile: RdFile round-trip — the final String model is printed (printValue
# wraps it in quotes) AND the raw file is written to out/hello.out.
run_io iofile  main   "$(read_expected iofile)" hello.txt
out_cmp iofile hello.out
# ioecho: readLine echo-until-quit — echoed lines + the final Int count.
run_io ioecho  main   "$(read_expected ioecho)" echo.txt
# readfile (GROUP 3B-3): read-file-as-string's four arms in one chain —
# existing / missing (the stderr note IS in the golden via 2>&1) / empty /
# 70000-byte (chunk 2 + the accumulator grow).  The golden is the ZIG arm's
# own output (the pre-conversion rt_prim route).
run readfile  main   "$(read_expected readfile)"
# --- M7: async Kernel (Task monad + effect-manager loop) ---
run taskpure     main   "$(read_expected taskpure)"
run taskseq      main   "$(read_expected taskseq)"
run taskattempt  main   "$(read_expected taskattempt)"
# --- M8: process execution (exec-plan + env/cwd prims) ---
run execpipe     main   "$(read_expected execpipe)"
run execenv      main   "$(read_expected execenv)"
run execglob     main   "$(read_expected execglob)"
# --- M9: TRUE nonblocking async (host event loop drives a Program) ---
run asyncorder   main   "$(read_expected asyncorder)"
run fastexec     main   "$(read_expected fastexec)"
# --- STAGE 7D: TaskExec through the effect HOST (both arms' differential) ---
# exechost: the ASYNC single-command arm end to end — a child that writes past
# the 64 KiB drain chunk (the out accumulator GROWS while the child blocks on
# the full pipe), 5 bytes of captured stderr (the only row with a non-empty
# err accumulator through the host), and a NON-ZERO exit code decoded from
# WIFEXITED.  execfallback: the plan-shape predicate's NEGATIVE arm — a
# two-command pipeline, which must take the synchronous `exec-plan` fallback
# instead of being forked.  Both are Platform.program, which is the point.
runhost exechost      main "$(read_expected exechost)"
runhost execfallback  main "$(read_expected execfallback)"
# ... and the fallback's DISCRIMINATOR: only the synchronous runner applies the
# plan's `out` redirect, so the file exists iff the classification was right.
out_cmp execfallback execfallback.out
# --- 3B-2a (exec-plan decode in Mid): a MALFORMED plan must fail LOUDLY ---
# ExecMal's chain op is "bogus" — not seq/and/or — so Rt.epChain's OP GUARD
# rejects it and the run halts; the expected value IS the halt diagnostic
# (the gate's $(... 2>&1) captures it).  The silent-accept failure mode
# (decode as seq, run the pipeline, print "0|hi\n|") is the RED this row
# exists to catch — the row went red exactly that way when epChain's
# unknown-op arm was mutated to epOpSeq (handoff-osier-stage3-g3b2a-ii).
run execmal      main   "$(read_expected execmal)"
# --- 3B-2b (exec-plan RUN in Mid): the CHAIN short-circuit (&& skips its
# chain when the previous code is nonzero; || when zero) — no earlier fixture
# reaches the multi-chain path, and the 3B-2a probes' and/or rows are
# single-chain plans where the op never fires.  Expected = the ZIG arm's own
# output on this fixture (the implementation being replaced).
run execchain    main   "$(read_expected execchain)"
# --- exec-plan fix round: the IN-PROCESS ECHO SLOT (rEchoI) — a subshell
# whose inner program has TWO chains with an ECHO BUILTIN in chain 0; the
# builtin arm runs inside the program loop, and a cursor shared with the
# loop's rI ends the program after the echo chain (RED printed "0|a\n|").
run execsubchain main   "$(read_expected execsubchain)"
# --- 3B-2c (exec-plan SLURP+RESULT in Mid): the slurp GROW arm through
# exec — captured output beyond the 64 KiB read chunk (168894 bytes, two
# grows), with stderr EOF-ing empty AFTER the out slurp's grow (the shared
# C block's acc/len/cap reset between the two slurps).  Expected = the ZIG
# seat's own output on this fixture (the implementation being replaced).
run execbig      main   "$(read_expected execbig)"
# --- 3B-2b: the redirect-OPEN-FAILURE path — a valid `in` redirect naming a
# nonexistent file must answer 1 + the captured childW2 message (the only
# fixture exercising applyOneRedir's open-failure arm and its error string).
run execnofile   main   "$(read_expected execnofile)"
run asyncpure    main   "$(read_expected asyncpure)"
# --- osier-rtsplit follow-up: a child that dies BY SIGNAL is 128+sig ---
# The two call sites of waitStatusCode's signal arm (see the sigdeath helper):
# the synchronous runner and the M9 effect-loop reap.
sigdeath signaldeath      main "$(read_expected signaldeath)"
sigdeath signaldeathasync main "$(read_expected signaldeathasync)"
compile_error dup          "duplicate top-level definition in Dup: f"
compile_error shadowerr    "is both a top-level definition and imported via"
compile_error shadowtyperr "is both a top-level definition and imported via"
compile_error ambimperr    "from two different modules"

run cmporder    main   "$(read_expected cmporder)"
run resultmaybe main   "$(read_expected resultmaybe)"
run dictbasic   main   "$(read_expected dictbasic)"
run setops      main   "$(read_expected setops)"
run dictstress  main   "$(read_expected dictstress)"

# --- elm/core Bitwise + Array port (vector JsArray substitute, RRB tree) ---
# bitwise: int32 semantics pins for the 7 runtime prims (truncation, count
# &31 masking, arithmetic vs zero-fill right shift, doc examples).
run bitwise     main   "$(read_expected bitwise)"
# arraybasic: sizes 0/1/5/32/33/64/100 (first Leaf at 32) — length/foldl/get
# corners, set OOB no-op + persistence, push 31->33 crossing, roundtrips,
# map/indexedMap/filter, repeat, append, slice doc cases, toIndexedList/Tuple.
run arraybasic  main   "$(read_expected arraybasic)"
# arraystress: 1023/1024/1025 (depth-2->3 boundary at 32*32) + 1000 — sums,
# set-every-32nd, foldr order check, push 1023->1026, append, deep slices,
# fromList 1025 positional roundtrip, map/filter over 1024, persistence.
run arraystress main   "$(read_expected arraystress)"
# vecfill (handoff vecfill): Array.initialize's vector is ROOTED and FILLED ONE
# CELL PER STEP, each after an arbitrary `fn` that allocates, so a scavenge in
# that window promotes it with unfilled cells still holding the previous
# occupant's words.  A code-10 body is scanned as Values, so an unzeroed birth
# dies ("scavenge read a POISONED (forwarded young) body", rc 1) at the DEFAULT
# heap with n = 1,000,000.  The row is the die made an answer: one million
# one-element lists summed, each element a heap object so every `fn` allocates.
run vecfill     fill   499999500000 1000000

# --- S1 (M-FOUNDATION): core-libs/Str.elm string toolkit + Prelude.List.take ---
# strunit: width (ANSI-skip + UTF-8 cell tables), split/lines/repeat/pad/
# truncate/replace/affixes/trim/countChar, List.take, trusted Str.fromFloat.
run strunit     main   "$(read_expected strunit)"
# p2pad: the P2-9 native Str.repeat prim (n=0/1/40, negative, empty) + the
# padLeft/padRight cell-width interplay that rides it.
run p2pad       main   "$(read_expected p2pad)"



# --- S3 (M-FOUNDATION): host TaskNow/Sleep/Quit leaves (monotonic time) ---
# nowunit: sleep 30 then now-diff >= 25 (CLOCK_MONOTONIC, not the wall-clock
# get-time prim) + a two-sleep ORDER chain (sequential sleeps take >= 40ms).
run nowunit     main   "$(read_expected nowunit)"
# progio (STAGE 7B): the SYNCHRONOUS leaves of the Mid effect host under a real
# Platform.program — readLine (stdin/input/progio.txt, a 260-byte LINE so the
# accumulator GROWS twice: the growth arm's only cheap probe), writeString (fd 1), setenv +
# getenv, getpid, writeFile (out/progio.out, compared below) and cd + getcwd,
# with a 15 ms sleep composed into the chain so the deadline machinery runs
# between them.  Registered WITHOUT a compile group (see run_hostio) and
# inheriting QBE_MIDHOST, so this ONE row is arm A and arm B.
run_hostio progio main "$(read_expected progio)" progio.txt
out_cmp progio progio.out
# readpipe (STAGE 7C): THE SUSPENDING readFile — the ONLY row that reaches the
# host's fd table.  Its stdin is a PIPE fed by a slow producer (see run_pipe),
# so the first read is EAGAIN: rebuildPollfds registers one fd, poll blocks on
# it, drainReady completes it, and the answer is the same however the bytes
# arrive.  The chain's second read (big.txt, 70000 bytes) is the accumulator's
# GROW under the host.  A `Platform.worker` fixture cannot see any of this: the
# synchronous driver runs the read-file-as-string prim instead of the effect.
run_pipe readpipe main   "$(read_expected readpipe)"

# --- S6 (M-FOUNDATION): host dir/stat leaves (getdents64 + fstatat) ---
# dirunit: Io.listDir over input/dirlist — '.'/'..' skipped, isDir from dirent
# d_type; RAW fs order re-sorted through Set for a deterministic join.
run dirunit     main   "$(read_expected dirunit)"
# statunit: Io.stat size + isDir/isFile + mode S_IFMT type bits (NOT mtime) +
# the zero-record failure parity for a missing path.
run statunit    main   "$(read_expected statunit)"
# statplus (unit-B item 3 blocker-1): ARITHMETIC (+ - *) on a HOST-BUILT
# Io.stat record field — the Zig-built assoc CHAIN (tag 4) the item-3 raw read
# wrongly treated as a positional vector.  statunit only compares/bitands
# (prims isIntKnown does not admit), so this is the fixture that fails loud if
# the raw read loses its tag-14 test.
run statplus    main   "$(read_expected statplus)"



run rowpoly     main   "$(read_expected rowpoly)"
run extrec      main   "$(read_expected extrec)"
run insrec      main   "$(read_expected insrec)"
run remrec      main   "$(read_expected remrec)"
# rmprobe (unit-B item 3 blocker-1): arithmetic on a Record.remove RESULT — a
# chain (tag 4) typed as a CLOSED {n:Int} by f's signature, the second host
# boundary the item-3 raw read's static licence got wrong.  remrec reads
# remove results too but its fields are unannotated number TVars (denied), so
# this is the fixture that fails loud if the raw read loses its tag-14 test.
run rmprobe     main   "$(read_expected rmprobe)"
run scopedup    main   "$(read_expected scopedup)"
run recalias    main   "$(read_expected recalias)"
run appendres   main   "$(read_expected appendres)"
compile_error tyerr_update_missing_field "does not have field"
compile_error tyerr_ambiguous_append      "ambiguous"
compile_error tyerr_numstr                "unify number with String"
compile_error tyerr_arity                 "apply non-function"
compile_error tyerr_remove_absent         "does not have field"

# --- row-GADT branch-local refinement (handoff-rowgadt; the paper's crux) ---
# rowgadt_select: the row-membership witness — Here refines rho ~ {l:t|rho'},
# There refines rho ~ {k:s|rho}: conflicting global substitutions, so only
# branch-local capture + discharge types select. Must compile CLEAN.
compile_clean rowgadt_select
# rowgadt_setx: update under refinement — shape-preserving update returns the
# same open row, no equation escapes. Must compile CLEAN.
compile_clean rowgadt_setx
# NEGATIVE: selection of a field absent from the refined shape still errs.
compile_error rowgadt_absentfield          "is rigid"
# NEGATIVE: a field named by a `type …` PREFIX label binder cannot be UPDATED
# by name without a label TERM (A7b: `Label l` is the only way to name it), so
# the fixture now settles at the update, BEFORE reaching the escaping-equation
# check — a SOUND refusal, and the one A7a left this row with. The escape check
# itself stays pinned by rowgadt_escape_launder / rowgadt_escape_wildcard.
compile_error rowgadt_escape               "record does not have field l"
# --- result-side discharge for classic GADTs (handoff-rowgadt-4) ---
# rowgadt_eval: the canonical GADT evaluator — per-ctor TYPE refinements
# (a ~ Int / a ~ Bool / a ~ (a',b')) are discharged at each branch's result,
# branch-locally; the classic program must compile CLEAN. It is RUNNABLE
# (main constructs Pair/IntLit/BoolLit via the ARROW spelling and matches), so
# it is run through the VM, not just compiled — this is the fixture whose
# ctor-arity crash (`apply non-callable`) F4 found.
run rowgadt_eval main "$(read_expected rowgadt_eval)"
# NEGATIVE: the equation says a ~ Int but the body is a String — the
# discharge re-check (String vs Int) rejects it; must ERR.
compile_error rowgadt_evalbad              "escaping row equation"
# --- type witnesses / heterogeneous containers (handoff-rowgadt-6) ---
# rowgadt_het: a Witness GADT + existential wrapper + a LIST of two elements
# with DIFFERENT witness types, folded to String by matching each witness and
# using the payload at its recovered type. Must compile CLEAN; main constructs
# `Some` (ARROW spelling) so it is also run through the VM.
run rowgadt_het main "$(read_expected rowgadt_het)"
# NEGATIVE: a witness match does not let an existential payload escape at the
# wrong type — `bad : Any -> String` returning the payload must ERR (the rigid
# existential cannot be a String).
compile_error rowgadt_noescape             "is rigid"
# --- L3 principality boundary (MEASURED): which side infers a principal type ---
# (i) witness-encoded access, no signature: ACCEPTED (inferred Any -> String).
# main constructs `Some` (ARROW spelling), so it is also run through the VM.
run rowgadt_l3i main "$(read_expected rowgadt_l3i)"
# (ii) native-row select, no signature: REJECTED (Here/There row refinements
# conflict once rho is flexible — infinite type, needs the `type rho l t.` binder).
compile_error rowgadt_l3ii                 "cannot unify {k:a| b} with {| a}"
# (iii) plain row access, no signature: ACCEPTED (inferred { r | x : a } -> a).
run rowgadt_l3iii main "$(read_expected rowgadt_l3iii)"
# --- witness-encoded HList (handoff-rowgadt L2(b)): recursion over a nested ---
# --- existential row index — the last L2(b) blocker. ---
# rowgadt_hget: the HList-of-witness encoding; hget recurses over the tail,
# unifying the two tails of the SAME rigid rho. Must compile CLEAN.
compile_clean rowgadt_hget
# rowgadt_hget_bare: the SAME hget with a bare signature (no `type l t rho.`
# binder). Position-directed rigidity makes the GADT indices l/t/rho rigid
# regardless of the surface, so the bare form now checks identically.
compile_clean rowgadt_hget_bare
# NEGATIVE (n2): returning the HList TAIL at the full row type — the tail is a
# proper sub-row of the head, so the flexible tail aliasing the head is the
# refinement escaping its branch. Must ERR 'escaping row equation'.
compile_error rowgadt_hget_escape        "escaping row equation"
# NEGATIVE (n3): a body of the wrong type must not slip out through the
# recursive tail unification. Must ERR ('is rigid ... String').
compile_error rowgadt_hget_badhead       "is rigid"
# NEGATIVE (n4): the tail laundered through a `let`-bound intermediate (the
# escapeViaTail let-generalization hole, closed 2026-10-05). Must ERR.
compile_error rowgadt_escape_launder     "escaping row equation"
# NEGATIVE (n5): the tail returned in one branch while a wildcard returns the
# full row (the shared-resultVar sibling leak, closed 2026-10-05). Must ERR.
compile_error rowgadt_escape_wildcard    "escaping row equation"
# NEGATIVE (CE-1, dropIntroduced scoping bypass): the body pre-aliases the tail
# to the head BEFORE the result unify, so the escape must fire on the
# branch-entry/post-pattern baseline, not only on what the result unify
# introduced. Must ERR 'escaping row equation'.
compile_error rowgadt_ce1_prealias       "escaping row equation"
# POSITIVE (domain-preserving REBUILD): the Here branch returns the scrutinee
# REBUILT (HCons x rest : HList {l:t|rho'}), whose row domain equals the head's
# under the equation — the DOMAIN-based escape rule accepts it (the syntactic
# tail-occurrence check used to false-reject it). Must compile CLEAN.
compile_clean rowgadt_shape_rebuild
# H1 DUPLICATE-LABEL probes (handoff-rowgadt plan Step 5): a duplicate label
# UNDER an active branch-local refinement. (a) a full-duplicate rebuild is
# accepted — proves the rebuild arm handles duplicate equation bodies; (b) a
# rebuild with FEWER duplicate occurrences is REJECTED — the KNOWN false reject
# (an incompleteness of the duplicate check, not a soundness requirement).
compile_clean rowgadt_dup_rebuild
compile_error rowgadt_dup_fewer    "cannot unify a with {x:Int|"
# G4 external example (discuss.ocaml.org t/13718 FSM pattern): a door machine
# with a row-typed state and a GADT witness for the transition relation. (a)
# the full program compiles clean — the transition witness rejects illegal
# transitions and the reducers read state-specific fields under branch-local
# row refinement; (b) the NEGATIVE: an illegal transition (Open departing the
# Locked state) is rejected at construction; (c) the NARROWING NEGATIVE: a
# wrong-field read in one branch (Close reading rec.broken, whose from-row is
# { open : Int }) errs — the per-branch field narrowing that OCaml's per-field
# workaround cannot do, pinned as a negative rather than asserted.
# A7b: the witness CARRIES ITS LABEL — `Here : Label l -> Has l t { l : t | rho }`
# — and `read` is witness-driven (`read lbl w rec` with `getField lbl rec` under
# the Here refinement), so the read is typed THROUGH the label and the same
# program still answers "open:42". This row was RED between A7a and A7b.
run rowgadt_fsm main "$(read_expected rowgadt_fsm)"
compile_error rowgadt_fsm_bad      "missing field closed"
compile_error rowgadt_fsm_narrow   "cannot be unified with {broken:a| b}"
# G4 nested form (the source's ACTUAL match shape): the Event ctor nested inside
# the Then pattern, with the per-state narrowing happening at the NESTED level.
# (a) compiles clean — the nested event's arrival state narrows the chain's
# current-state row branch-locally; (b) the NEGATIVE: a nested branch reading a
# field its refinement does not expose still errs.
run rowgadt_fsm_nested main "$(read_expected rowgadt_fsm_nested)"
compile_error rowgadt_fsm_nested_bad  "cannot be unified with {broken:a| b}"

# --- U1: A ROW-TAIL TYPE ALIAS APPLIED TO A BARE VARIABLE (ledger #861/#865) ---
# `type alias State marker = { marker | n : Int }` used as `State rho` with `rho`
# a bare type variable. Before U1 the expansion DISCONNECTED the tail: the
# signature's `rho` was converted KType and the body's row sentinel was
# FRESHENED to an independent variable, so a declaration was checked against a
# row it never had to satisfy — the five negatives below typechecked on the
# pristine compiler and HALTED natively instead of being refused. After U1 the
# expanded tail IS the argument variable, and the verdicts below are the INLINE
# spelling's verdicts (the ORACLE: `{ rho | n : Int }` written out).
# RED-FIRST, five — PRISTINE compiled every one of them (quoted verdicts are in
# handoff-alias-row-sound-u1-result), and the fix must refuse by name.
compile_error aliasrow_readl        "is rigid (from the signature) and cannot be unified with {l:a| b}"
compile_error aliasrow_tailread     "is rigid (from the signature) and cannot be unified with {l:a| b}"
compile_error aliasrow_boguswitness "cannot determine label a from a row with no fields"
compile_error aliasrow_twocalls     "missing field l"
compile_error aliasrow_plainread    "annotation is too general"
# STAY-GREEN, four — the sound programs: the body reads only what the type
# spells, and connecting the tail must not CLOSE the row (the second call in
# aliasrow_known carries an `l`). Every one runs natively at its pin; the FSM's
# two reducers (`readFrom`/`readCurrent`, the alias at a bare `from`/`to`) are
# the in-tree idiom the fix must keep, and their readCurrent call is the
# program the plan flagged as a PROJECTION — MEASURED, it agrees.
run aliasrow_known      main "$(read_expected aliasrow_known)"
run aliasrow_fsm        main "$(read_expected aliasrow_fsm)"
run aliasrow_witnessok  main "$(read_expected aliasrow_witnessok)"
run aliasrow_twook      main "$(read_expected aliasrow_twook)"
# CONTROL: aliasrow_twocalls' program inline — PRE-EXISTING red on both
# compilers, and the message the alias spelling must now match (the invariant
# pinned as a row pair).
compile_error aliasrow_inline_twin  "missing field l"
# KNOWN FALSE REJECT (A5's cross-module kinds, P1): the alias imported from
# another module has no kinds entry (typeKinds is per-file), so its row generic
# stays KType and the connected tail is ill-kinded — a LOUD refusal of a sound
# program, pinned so A5's interface work has a row to flip. PRISTINE compiled
# it (loosely: the same hole, cross-module).
compile_error2 aliasrow_xmodule aliasrow_xmodule_other "cannot unify a with {| a}"

# --- A4 U0: THE TWO ALIAS SOUNDNESS FIXES (findings A and B) ---
# FINDING A (an UNSOUND ACCEPT on the pristine compiler): a type alias whose
# GENERIC has its first use inside a nested `type` binder expanded DISCONNECTED
# from its arguments — `convert`'s `TA.Bound` arm restored the whole name map,
# so `buildAlias`'s `genericVars` came out EMPTY, the expansion substituted
# nothing, and the declared arrows never had to meet the record's field types.
# The pristine compiler COMPILED this file; the native twin (the same
# declarations plus a String argument, hand-built through qbe-mk.sh) printed
# `"a string where an Int is declared"` — a String through a declared Int.
# The monomorphic twin (the record without the binder) was ALWAYS refused, so
# the binder was the whole difference. Must ERR 'annotation is too general',
# i.e. the same police that refuses the monomorphic twin.
compile_error alias_poly_field_disconnect  "annotation is too general: the definition specializes a type variable the annotation promises to keep general"
# FINDING B (a compiler HANG on the pristine compiler): every alias numbered its
# sentinel variables from -1, so an alias of an alias substituted a sentinel for
# ITSELF and `Rep.zonk` followed the mapping forever. Each alias now owns a
# disjoint sentinel range (`aliasSentinelBase`, stride 1000, 998 aliases per
# module refused BY NAME beyond that). RED-FIRST, MEASURED on the pristine
# tree: alias_swap_hang and alias_hk2_hang HANG (killed at 60 s, rc 124) and
# alias_inout_hang dies `RangeError: Maximum call stack size exceeded` (rc 1).
# The three run natively at their pins now.
run alias_swap_hang  main "$(read_expected alias_swap_hang)"
run alias_inout_hang main "$(read_expected alias_inout_hang)"
run alias_hk2_hang   main "$(read_expected alias_hk2_hang)"
# KNOWN FALSE REJECT (the D2 class): a ROW-TAIL alias of a row-tail alias. Sound
# program, refused `cannot unify a with {| a}` — the IN-MODULE twin of
# aliasrow_xmodule above, and NOT fixed by A4 U0 (the row splice cannot yet
# carry an outer alias's unsubstituted sentinel). Pinned, deliberately left red.
compile_error alias_row2  "cannot unify a with {| a}"

# --- A7a: LABEL VARIABLES in rows (docs/research/label-variables.md §8) ---
# rowgadt_lvar: the acceptance program — `Here : Has l t { l : t | rho }` with
# `l` a label VARIABLE (Here's field IS the index), so the witness type-checks
# over the concrete row `{ x : Int }` and the render answers "(1 + x)". Before
# A7a the same program was `missing field l`. Must compile CLEAN and RUN.
run rowgadt_lvar main "$(read_expected rowgadt_lvar)"
# NEGATIVE: a label variable can be UNIFIED but not PROJECTED THROUGH — a body
# that spells the field literally cannot be tied to the witness's label index
# (the refinement is not readable by name). Must ERR 'is rigid'.
compile_error rowgadt_lvar_refuse          "is rigid"

# --- A7b: LABEL TERMS — `Label : KLabel -> KType` and its two functions ---
# labelget: SELECTION BY TERM. `getField lbl r` is typed through the label and
# lowers to the existing assoc-by-label read (no new runtime); two different
# labels over ONE record, so the read is dynamic (a static name cannot answer
# both). Runs natively.
run labelget main "$(read_expected labelget)"
# labelname: THE FLAGSHIP'S PROOF ROW — the generator reads a witness's label
# at compile time (`labelName lbl` under the `Here` refinement) and emits it as
# the staged module's text; the staged program prints the name it was given.
stagelabel labelname "$(read_expected labelname)"

# --- A7c: the A7b review's three should-fixes, one row each ---
# labelnarrow (F1): the surface rule is NARROW — a field is a label VARIABLE
# only when the signature BINDS the name (`type l .`) AND names it with a
# `Label l` term. Two SOUND literal-field reads A7b refused ("annotation is too
# general"): the same-named field of a NESTED record, and a flat field that
# merely shares an unrelated label argument's name. Must compile CLEAN and RUN.
run labelnarrow main "$(read_expected labelnarrow)"
# labelrefuse (F1b): the refusal the rule DOES cause names its binder — the
# message must say `l` is a label variable, not the unifier's
# `type variable a is rigid` (which names nothing the programmer wrote).
compile_error labelrefuse          "is a label variable here"
# labeluser_type (F2): a USER type named `Label` shadows the builtin
# `Label : KLabel -> KType` in its own module; before the fix `f (Mk 5)` failed
# `cannot unify LabelUserType.Label a with Label a`.
run labeluser_type main "$(read_expected labeluser_type)"
# labeluser_ctor (F2): a user CONSTRUCTOR named `Label` shadows the builtin
# label TERM, so one constructor no longer has two meanings by
# literal-vs-variable (and the phase-2 rewrite leaves it alone).
run labeluser_ctor main "$(read_expected labeluser_ctor)"

# ==================== EXHAUSTIVENESS + REFUTATION (Parts A/B) ====================
# Part A pin: a `case` omitting a POSSIBLE arm used to compile clean and raise
# `non-exhaustive case` at runtime; it must now ERROR at compile time.
compile_error adtgaps                 "non-exhaustive case"
# Part B pin (refutation NEGATIVE): `HNil : HList {}` is POSSIBLE at an OPEN
# `HList rho` (rho may be {}), so a `case` matching only HCons must NOT refute
# HNil — the absence of HNil is still a coverage gap.
compile_error refutneg                "non-exhaustive case"
# Part B pin (refutation POSITIVE): `BoolLit : Bool -> Expr Bool` is IMPOSSIBLE
# at the scrutinee index `Expr Int` (Int ~ Bool cannot hold), so a case matching
# only IntLit must COMPILE CLEAN — the impossible arm is refuted, not required.
# main constructs `IntLit` (ARROW spelling), so it is also run through the VM.
run refutpos main "$(read_expected refutpos)"
# Part B pin (refutation NEGATIVE at a BARE index): `f : Tag a -> Int` with a
# bare (flexible) `a` matching only `A` is PARTIAL — `B` is possible at
# `Tag String`. The check must NOT refute `B` against the clause's concrete
# `Tag Int`; it must ERROR "missing B" exactly as the `type a.` binder form does.
compile_error refutbare               "non-exhaustive case"
# CE-2 (bare-variable scrutinee over-generalisation, GADT form): `f x = case x
# of A -> 1` with NO signature must NOT generalise to `forall a. a -> Int`. The
# lift is skipped for a bare scrutinee, so `x` binds to `Tag Int` and `f B` is a
# COMPILE-TIME type error (was: compiles clean, crashes at runtime).
compile_error rowgadt_ce2_barevar     "cannot unify Int with String"
# CE-2 (plain-ADT form — NOT GADT-specific): `eval` must bind to `Expr -> Int`,
# so `eval "hello"` is a compile-time type error, not a runtime crash.
compile_error rowgadt_ce2_plain       "cannot unify RowgadtCe2Plain.Expr with String"
# CE-3 (field-vs-index conflation): a GADT whose index WRAPS its field
# (`MkBox : a -> Box (List a)`) and a function returning the FIELD at the INDEX
# type. The body's bare `v : a` aliased the rigid index and dropped the equation
# `a ~ List a`, so `get (MkBox 3)` was accepted at `List Int` while its value is
# `3`. The result unify must reject the flex -> rigid alias of a variable to a
# refined target.
compile_error rowgadt_ce3_fieldalias  "type variable a is rigid"
# CE-3 class (equation lifecycle): the field-vs-index conflation's three
# runtime-confirmed bypasses — the flex -> rigid alias forms under a tuple
# (a), before the result unify via a pre-alias (b), or through a let-binding
# (c). Each must ERROR 'infinite type' (the equation a ~ List a is refuting),
# not compile clean and produce a wrong-typed value at runtime.
compile_error rowgadt_ce3a_tuple     "infinite type"
compile_error rowgadt_ce3b_prealias  "infinite type"
compile_error rowgadt_ce3c_let       "infinite type"

# --- S8 (lambda lifting): self-/mutually-recursive LOCAL let groups ---
# The lift hoists each recursive local group to the top level with captures
# threaded as leading params; these four fixtures pin the shapes: (a) a
# self-recursive helper with a capture (accumulator fold), (b) a MUTUALLY
# recursive pair in one let, (c) a recursive helper used FIRST-CLASS, and (d)
# a helper whose body SHADOWS a capture's name (the capture-set probe).
run liftself        main   "$(read_expected liftself)"
run liftmutual      main   "$(read_expected liftmutual)"
run liftfirstclass  main   "$(read_expected liftfirstclass)"
run liftshadow      main   "$(read_expected liftshadow)"
# --- S8 review follow-up: cycle-component lift + sequential rewrite ---
# BLOCKER 2 (forward reference is not recursion): a no-cycle forward ref to a
# later sibling stays sequential; and a mixed group lifts ONLY the recursive
# member.  BLOCKER 1 (sequential binder threading): nested value / tuple-
# destructuring / final-expr siblings that shadow a capture are seen by later
# siblings; plus a control that a genuinely mutual group still lifts.
run liftfwd         main   "$(read_expected liftfwd)"
run liftfwdmix      main   "$(read_expected liftfwdmix)"
run liftnested      main   "$(read_expected liftnested)"
run liftnestedtuple main   "$(read_expected liftnestedtuple)"
run liftnestedfinal main   "$(read_expected liftnestedfinal)"
run liftnestedrec   main   "$(read_expected liftnestedrec)"
# --- S8 review #2 follow-up: sequential walk + name-collision policy ---
# DEFECT B: the walk side's free-variable computation is sequential, so a
# capture referenced before a same-named nested value sibling is not masked.
# FIXTURE GAP: a forward-ref shape whose later sibling also references the
# earlier one pins the bound-filter (a regression fabricates a cycle h <-> x).
# NAME-COLLISION (Elm shadowing, user decision 2026-10-06): a local recursive
# helper whose name collides with a top-level (liftdelegate/liftdelegmut) or
# Prelude (liftprelude) binding is LIFTED -- the local shadows the module
# binding.  liftenclosing pins the KEPT exception: a name bound by an ENCLOSING
# parameter keeps the substrate's SEQUENTIAL priority (the self-reference
# resolves to the parameter, so the group is not lifted).
run liftdelegate    main   "$(read_expected liftdelegate)"
run liftdelegmut    main   "$(read_expected liftdelegmut)"
run liftprelude     main   "$(read_expected liftprelude)"
run liftenclosing   main   "$(read_expected liftenclosing)"
run liftseqcap      main   "$(read_expected liftseqcap)"
run liftfwdback     main   "$(read_expected liftfwdback)"
# --- S8 structural rewrite (positional/snapshot model) ---
# The four pre-rewrite blockers, each cut to a minimal fixture: a source name
# denoting two bindings at two member positions (liftcapconfl / liftcapconfl2,
# the destructuring variant), a forward reference to a module-named sibling
# (liftmodfwd -- keeps HEAD's sequential 999, NOT true Elm's 5000) and a
# forward reference to a Prelude-named sibling (liftpreludefwd).  The last four
# no longer lift at all and must stay LOUD: a cyclic VALUE (liftvaluecycle) and
# the ordering refusal (liftrefuse) are 'unknown name' compile errors, while
# liftstaycall (a staying value sibling calling a lifted member whose snapshots
# all precede it) and liftdisjoint (two disjoint cycles in one block) must run.
run liftcapconfl    main   "$(read_expected liftcapconfl)"
run liftcapconfl2   main   "$(read_expected liftcapconfl2)"
run liftmodfwd      main   "$(read_expected liftmodfwd)"
run liftpreludefwd  main   "$(read_expected liftpreludefwd)"
run liftprelfwdfn   main   "$(read_expected liftprelfwdfn)"
run liftstaycall    main   "$(read_expected liftstaycall)"
run liftdisjoint    main   "$(read_expected liftdisjoint)"
compile_error liftvaluecycle "unknown name: v"
compile_error liftrefuse     "unknown name: a"
# --- S8 round 5: one resolution procedure + a cycle-scoped shadowing census ---
# liftstayfwd pins DEFECT 1: a STAYING declaration's forward reference to a
# module-named sibling keeps the MODULE binding (the staying rewrite must use
# the positional resolver, not a name-keyed one).  liftcycshadows pins DEFECT 2:
# the shadowing census covers the recursive CYCLE, so an unrelated value sibling
# cannot flip a shadowing mutual pair back to the sequential reading.
run liftstayfwd     main   "$(read_expected liftstayfwd)"
run liftcycshadows  main   "$(read_expected liftcycshadows)"
# --- S8 round 6: per-SCC shadowing census + target-scoped forward veto ---
# liftrelaxleak pins BLOCKER B (relaxation over-reach): a cycle member's forward
# reference to a NON-cycle module-named sibling must stay the MODULE binding
# (999), not leak to the local sibling (555).  liftdisjointshadow pins BLOCKER A
# (census union-of-cycles): an unrelated non-shadowing disjoint cycle must not
# flip a fully-shadowing cycle's ratified answer (even 4 stays 0, so 0 + 3 = 3).
run liftrelaxleak    main   "$(read_expected liftrelaxleak)"
run liftdisjointshadow main "$(read_expected liftdisjointshadow)"

# --- osier-natdepth: running out of NATIVE stack must be LOUD.  This arm
# pins the property the interpreter's CALL_STACK_DEPTH cap used to cover —
# a deep non-tail recursion past the C-stack budget must fail with a NAMED
# diagnostic and no stdout value — using the native guard in tools/qbe/rt.zig
# (see the natdepth helper for the three invocations it makes: a control at
# depth 1000 under the check's own 1 MiB budget, a past-boundary run at 20000
# that must exit non-zero with NAT_DEPTH_MSG, and a deep LEGAL run at 100000
# — 25.6 MiB of stack — that must still complete at the driver's RAISED
# 64 MiB limit, proving the guard did not make the runtime refuse work the
# raise exists to allow).
natdepth natcalloverflow main 1000 20000 100000 500500

# ==================== L3-U0: the extreme-Int corners ====================
# The rows the L3 design (§7 U0) puts in FIRST, because they pin what the
# language ALREADY does rather than what it is about to do:
#
#   wrapmul  — `*` wraps in two's complement: 1024^6 * 16 = 2^64 -> 0.
#   truncdiv — `//` truncates TOWARD ZERO: (0 - 7) // 2 = -3, not -4.
#   divzero  — 100 // 0 is SIGFPE (exit 136) TODAY; L3-U2 makes it a named halt.
#   minbyneg — INT64_MIN // -1 is SIGFPE TODAY, for the same reason (the
#              quotient 2^63 is not an i64, so the hardware idiv traps).
#
# The two crash rows are EXPECTED to flip in U2 (exit 136, empty streams ->
# exit 1 + the runtime's named message).  That flip is the proof that the
# pre-check, not the fixture, is what changed.  See the intproc helper for why
# the status and each stream are compared separately.
intproc intcorner wrapmul  0   "0"  ""  1
intproc intcorner truncdiv 0   "-3" ""  7
# The two division corners now HALT BY NAME (L3-U2). These rows were pinned to
# the SIGFPE in U0 and are flipped here — that flip is the asymmetry proof: the
# same row went from green-on-136 to green-on-1-with-a-message, so it is the
# pre-check that changed, not the fixture.  Exit 1 is `Rt.die`'s (the runtime's
# named-error channel), and the message is compared EXACTLY on the program's own
# stderr (see the natproc dispatch arm for why the shell's and timeout's
# notices are kept out of it).
intproc intcorner divzero  1   ""   'qbe-rt: division by zero: `// 0` has no i64 value'  0
intproc intcorner minbyneg 1   ""   'qbe-rt: division overflow: `INT64_MIN // -1` is 2^63, which is not an i64'  1

# ==================== L3-U1: the i64 LITERAL RANGE ====================
# The frontend's accept set is the i64 range now, carried EXACTLY (two-arm
# `Lit`: a host-exact small arm and a validated-digit-string big arm).  Every
# literal in intbig.elm is above the OLD bound (2^53), so before this unit not
# one of these rows could even be written — that is the fail-before half.
#
#   maxi64   INT64_MAX, digit for digit (a double rounds it UP to 2^63).
#   mini64   INT64_MIN, the one value legal only under a unary minus.
#   above53  2^53+1 — the "small but inexact" half of the defect.
#   bigmul   2^60-1, the VR3b2 trap value (a double cannot tell it from 2^60).
#   bigdiff  the same value reached by i64 ADDITION (the general prim path,
#            since the raw-Int fast path does not admit a big literal).
#   hexmax   the same bound in HEX, arriving as canonical decimal digits.
intproc intbig maxi64  0 "9223372036854775807"  ""
intproc intbig mini64  0 "-9223372036854775808" ""
intproc intbig above53 0 "9007199254740993"     ""
intproc intbig bigmul  0 "1152921504606846975"  ""
intproc intbig bigdiff 0 "1152921504606846976"  ""
intproc intbig hexmax  0 "9223372036854775807"  ""
# ... and a big literal in PATTERN position: `MLitEq` carries the digits and
# the runtime compare is an i64 compare, so the test is exact over the range.
# The argv argument goes through the runtime's own parser, which is exact too.
intproc intbig patmatch 0 "1" "" 9223372036854775807
intproc intbig patmatch 0 "0" "" 5
# THE LOUD REFUSALS. Three routes, because the range is decided in three
# places: the parser (> 2^63), and FromAst's negation site for the bare 2^63
# magnitude (decimal and hex), which the parser must accept so that
# -9223372036854775808 parses.
# SINGLE-QUOTED on purpose: the expected text contains BACKTICKS, and a
# backtick inside double quotes is command substitution (it silently ate the
# literal from these three expectations the first time they were written).
intreject inttoobigparse 'parse error at row 16 column 5: integer literal `99999999999999999999` is out of range: this language'"'"'s Int is a signed 64-bit integer'
intreject inttoobig      'integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN'
intreject inttoobighex   'integer literal `9223372036854775808` is out of range: it is the magnitude of INT64_MIN'

# ========== AREA 4 FOLLOW-UP: the BOXED-INT reader pairs (x FLOAT, and
# ========== BOXED+BOXED INTEGER whose sum re-boxes) ==========
# The word arm BOXES an Int outside the i61 fixnum range into a code-13 heap
# cell (`Rt.boxInt`), and `payload(x, 0)` is the unbox.  Every other reader of
# a boxed value was pinned by a row; `Rt.+`'s FLOAT arm was not — and it is the
# one reader that has to unbox a boxed int while its other operand is a float:
#
#   mkflt(fload(asF(a)) f+ fload(asF(bb)))      (Rt.+, runtime.mid)
#   asF = mkflt(itof(payload(x, 0)))            (Rt.asF, runtime.mid)
#
# Nothing in the tree reached that pair, so a regression in it is a SILENT
# wrong double with rc 0 (MEASURED: the one-instruction mutation below).
#
# WHY THE FIXTURE'S 2^60 REALLY BOXES.  `Mid/RtLayout.wordFixnumLimit` is
# 1152921504606846976 (2^60) at this HEAD, EXCLUSIVE in magnitude (`-limit <=
# n < limit`), so 2^60 is the first value that does not fit; the emitted
# `q_Boxfloat_x2ebig` contains `call $q_Rt_x2eboxInt` and no `n * 8` shift.
# It is also above 2^53, so it travels as digits and is rebuilt from limbs.
#
# WHY `Basics.toFloat` DOES NOT CONVERT FIRST: on the word arm an Int and a
# Float are both one word, so `Prelude.basicsToFloat` hands the SAME word on —
# the boxed cell's word reaches `Rt.+`, and the unbox happens in `asF` INSIDE
# the float arm.  The rows therefore pin the unbox, not an adjacent
# conversion.  (Without a genuine float operand the expression falls to
# `Rt.+`'s INT arm instead — `toFloat big + toFloat big` prints the exact i64
# `2305843009213693952`, not a float rendering — which is why every entry in
# boxfloat.elm carries a real float operand.)
#
#   boxadd     boxed on the LEFT of the add.
#   boxaddrev  boxed as the SECOND argument (the two `asF` sites are separate).
#   boxbigsum  the result path at scale: the sum is past INT64_MAX, so it can
#              only be a float — nothing on that path may re-box it.
#
# THE EXPECTATIONS ARE THE VAL ARM'S (the differential oracle, as for every row
# here): the val arm never boxes, so it reaches the same doubles another way.
# FAIL-ABILITY, MEASURED without touching the tree: replacing the `loadl` of
# `asF`'s heap arm in the emitted .ssa with `sar %t20, 3` (no unbox) turns all
# three rows RED at rc 0 — 17567033390210.5 / 17482234317962.5 /
# 10000017582384234000.0 instead of the pinned values.
intproc boxfloat boxadd    0 "1152921504606847000.0"   ""
intproc boxfloat boxaddrev 0 "1152921504606847000.0"   ""
intproc boxfloat boxbigsum 0 "11152921504606847000.0"  ""
#
# THE DOUBLE ROUND TRIP: boxed + boxed INTEGER addition whose SUM RE-BOXES
# (`boxaddint`).  The three rows above pin the UNBOX; none of them says
# anything about the other end of the round trip, because a float result is
# never re-boxed.  Here both operands are code-13 cells, `Rt.+` takes its INT
# arm, unboxes both through `payload(x, 0)`, adds, and the sum (2^61 + 1) is
# itself outside the i61 fixnum range — so `mknum`'s one overflow check must
# take its failure branch and box the result a SECOND time.
#
# WHY THE VALUES BOX (arithmetic, MEASURED in the emit): the fixnum bound is
# `-2^60 <= n < 2^60`, EXCLUSIVE in magnitude, so 2^60 and 2^60+1 are both
# outside it; the emitted `q_Boxfloat_x2ebig` / `q_Boxfloat_x2ebigodd` each
# contain `call $q_Rt_x2eboxInt` and no `n * 8` shift.  The sum
# 2305843009213693953 = 2^61 + 1 is greater than 2^60 (so it cannot be a
# fixnum) and far below INT64_MAX (so the boxed body holds it exactly).  The
# `+ 1` in the second operand is the only bit below 2^60 in the answer, so a
# truncated unbox, a lost low limb or a one-operand unbox prints a different
# number rather than the same one.
#
# BOTH ENDS ARE IN THE EMIT, which is why this row is not pinning something
# adjacent: operand end = the two `q_Rt_x2eboxInt` calls above; result end =
# inside `q_Rt_x2e_x2b`, the int arm's `@pfix_*`/`@pheap_*` unbox pair feeding
# `add`, the `shl`/`sar`/`ceql` round-trip check, and `@fixbox_*`'s
# `call $q_Rt_x2eboxInt`.
#
# THIS USED TO BE A DIFFERENTIAL AGAINST THE VAL ARM and is now a single-arm pin:
# with `QBE_VALREP=val` the same fixture emitted ZERO `q_Rt_x2eboxInt` calls, the
# literal was a plain i64 in a 40-byte Value's payload, and the add was inlined
# as two payload loads and an `add` — it printed the same number, so the two arms
# agreeing was a differential, not a tautology.  VAL-REMOVAL V3 deleted that arm;
# the word-arm end points below are what this row still proves.
#
# FAIL-ABILITY, MEASURED on /tmp copies of this row's own .ssa with the tree
# untouched, one branch each: (1) RESULT end — make `@fixbox_*` fall through to
# the fixnum store instead of calling the seat, and the row prints `1` (the
# sum's low word shifted back down) at rc 0; (2) OPERAND end — store the
# literal raw instead of calling `Rt.boxInt`, and it prints 1297036692682702849
# at rc 0.  Both are SILENT wrong answers with rc 0, which is the signature
# this row exists to catch.
intproc boxfloat boxaddint 0 "2305843009213693953" ""

# THE NEGATIVE POLARITY OF THE SAME RE-BOX (`boxnegint`): (-2^60) + (-2^60)
# = -2^61 = -2305843009213693952.  The row above pins the re-boxing seat with a
# POSITIVE sum; nothing pinned its negative side — the direction the `shl`
# round-trip check overflows in, and the sign arm of whatever prints a boxed
# body.
#
# THE OPERANDS HERE ARE FIXNUMS, and that is the MEASURED point, not a
# simplification.  The bound is EXCLUSIVE IN MAGNITUDE but ASYMMETRIC IN
# SIGN — a fixnum is `-2^60 <= n < 2^60` — so `+2^60` does not fit (2^60 << 3
# overflows) while `-2^60` DOES (-2^60 << 3 is exactly INT64_MIN and
# sar-round-trips).  The emitted `q_Boxfloat_x2ebigneg` therefore builds the
# i64 from limbs and ends `shl %t4, 3` with NO `call $q_Rt_x2eboxInt`, unlike
# `big`/`bigodd` above.  So this row is the OPERAND-is-fixnum shape feeding the
# same result-end seat: `Rt.+`'s int arm takes `@pfix_*` on both sides (`sar
# %t62, 3`), adds to -2^61, the `shl`/`sar`/`ceql` round trip fails in the
# negative direction, and `@fixbox_*` calls `Rt.boxInt` on a NEGATIVE body.
# Both shapes of the seat are now pinned; neither row subsumes the other.
#
# THE VAL ARM WAS THE ORACLE for every row here and the differential was sharper
# than usual: with `QBE_VALREP=val` the same fixture emitted ZERO
# `q_Rt_x2eboxInt` calls, `bigneg` was a plain i64 in a 40-byte Value's payload
# (`storel %t5, %t0`), and the add was inlined as two payload loads and an
# `add`.  It printed the same -2305843009213693952.  V3 deleted that arm.
#
# FAIL-ABILITY: the row is red-able by one character — flipping the leading
# `-` in the expectation reds it with the printed value in the diff (MEASURED,
# see the unit's record) — and the seat it names is the one the row above
# already reds at rc 0 by falling through `@fixbox_*`.
intproc boxfloat boxnegint 0 "-2305843009213693952" ""

# THE OPERAND END OF THE SEAT WITH A NEGATIVE BODY (`boxnegbox`):
# (-(2^60+1)) + (-(2^60+1)) = -(2^61+2) = -2305843009213693954.  The row above
# feeds the result-end re-box from FIXNUM operands; this one is the remaining
# one-liner AREA4-BOXING.md named after those two landed — each operand is
# itself outside the fixnum range on the NEGATIVE side, so `Rt.boxInt` runs on
# the OPERAND side with a negative body as well as on the result side.
#
# WHY -(2^60+1) BOXES AND -2^60 DOES NOT.  The bound is `-2^60 <= n < 2^60`,
# so one more in magnitude than `bigneg` is out: MEASURED, same fixture, the
# two literals emit differently — `q_Boxfloat_x2ebigneg` ends `%t5 =l shl
# %t4, 3` (tagged fixnum, no call), `q_Boxfloat_x2ebignegodd` ends
# `%t5 =:val call $q_Rt_x2eboxInt(l %t4)`.
#
# THE .SSA DIFFERENTIAL, MEASURED: the same boxfloat.elm compiled with entry
# `Boxfloat.boxnegbox` has 964 `call $q_Rt_x2eboxInt`; with entry
# `Boxfloat.boxnegint` it has 963 — the one extra call is `bignegodd`'s
# operand-end box, and `boxnegint`'s emit has no `bignegodd` at all.  So the
# +1 is this row's operand end and not a count that drifts with the entry.
#
# RESULT END: the operands arrive as tag-1 cells, `Rt.+`'s int arm takes
# `@pheap_*` on both (`%t84 =l and %t74, -8` then `%t82 =l loadl %t85`), adds
# to the negative sum, the `shl`/`sar`/`ceql` round trip fails, and
# `@fixbox_34` does `%t90 =:val call $q_Rt_x2eboxInt(l %t86)` on that negative
# body.
#
# THE VAL ARM WAS THE ORACLE: with `QBE_VALREP=val` the same fixture emitted ZERO
# `q_Rt_x2eboxInt` (rg exit 1 over the whole .ssa), the literal was a plain i64
# in a 40-byte Value's payload (`storel %t5, %t0`), and the add was inlined as
# two payload loads and an `add`.  Same printed -2305843009213693954, by a
# different route.  V3 deleted that arm.
#
# FAIL-ABILITY: dropping the expectation's leading `-` reds it with the
# printed value in the diff at rc 0 (MEASURED, see the unit's record) — the
# silent-wrong-answer signature this row exists to catch.
intproc boxfloat boxnegbox 0 "-2305843009213693954" ""

# ========== THE COMPARISON FAMILY'S FIXNUM FAST PATH (handoff-rt1-fixnum) ==========
# `Rt.< <= > >=` open with a fixnum fast path whose block is the slow path's own
# else expression:
#
#     if (mkbool(tagis(a, 0)) && mkbool(tagis(bb, 0))) {
#       return mkbool(payload(a, 0) < payload(bb, 0));
#     }
#
# Every row below is therefore a pin that the guard did not change an answer,
# one per rung of the dispatch.  The rows that DISCRIMINATE are the ones the
# guard must DECLINE — a fast path that read a float word as a fixnum answers a
# number where the slow path answers False:
#
#   ltfix/lefix/gtfix/gefix  both operands fixnums (the block the unit exists for)
#   boolgt                   the result as a printed Boolean VALUE
#   ltfloat                  both operands FLOATS: the guard declines, the
#                            untouched slow path (two Rt.asF + ucomisd) answers
#   boxedlt/boxfix           operands outside i61, i.e. code-13 BOXED Ints.
#                            `tagis(v, 0)` is the NUMERIC predicate (fixnum OR
#                            code-13), so these take the FAST block, and the
#                            block's `payload(a, 0)` is the slow path's own
#                            unbox — the identical answer by the identical
#                            expression.  (This is the divergence from the
#                            brief's "a boxed Int takes the slow path verbatim":
#                            the surface's only fixnum test admits code 13.)
#   nanlt/nanle              NaN < / <= a number: False, twice (ucomisd's
#                            unordered answer, reached through the slow path)
#   inflt/infge              Infinity > 3.0 and Infinity >= Infinity: True
#
# THE EXPECTATIONS ARE THE VAL ARM'S ORACLE, as for the AREA-4 rows above: the
# val arm reaches the same answers through a different encoding (its fixnum is a
# 40-byte Value with a tag word, its `tagis(v, 0)` a single tag compare), so the
# two arms agreeing is a differential and not a tautology.  MEASURED: `1/0.0` is
# Infinity and `sqrt(-1)` is NaN on this host's libm; the printed text is the
# shortest-round-trip form, and a Boolean prints lowercase (`false`).
intproc cmpfast ltfix   0 "1"     ""  1
intproc cmpfast lefix   0 "1"     ""  1
intproc cmpfast gtfix   0 "0"     ""  1
intproc cmpfast gefix   0 "0"     ""  1
intproc cmpfast boolgt  0 "false" ""  1
intproc cmpfast ltfloat 0 "1"     ""  1
intproc cmpfast boxedlt 0 "1"     ""  1
intproc cmpfast boxfix  0 "1"     ""  1
intproc cmpfast nanlt   0 "0"     ""  1
intproc cmpfast nanle   0 "0"     ""  1
intproc cmpfast inflt   0 "1"     ""  1
intproc cmpfast infge   0 "1"     ""  1

# ==================== S4-w U1: RAW Int COMPARES ON THE WORD ARM ====================
# On the word arm an Int Value is ONE tagged word (a fixnum, or a code-13 cell
# holding the i64), so `< <= > >=` and `=` on two Int-PROVEN operands now emit
# untag(a), untag(b), ONE `Cmp` and the tagBoolean writer instead of a call to
# Rt.< / Rt.=. These rows are the BEHAVIOURAL half; TestMain's `cmpProbe` rows
# are the structural half (no Rt call, the two-arm untag present).
#
#   main       ONE native, fourteen comparisons, one per power of ten: the
#              printed digits NAME the cases that fired (see s4w.elm's table).
#              `main 3` -> 11111110110101.
#   bigLt      n - 1 < n            at n = 2^60: fixnum vs CELL (both arms)
#   bigEq      n == 2^60            CELL vs a RAW constant of the same value
#   bigEq2     x == y               two DISTINCT cells, equal payload
#   bigGe      n >= 2^60            the `>=` bigint shape, cell on the left
#   negBig     n < n + 1            at n = -2^60-1: NEGATIVE cells, TRUE
#   wrapCmp    n < n + 1            at n = maxBound: pins TODAY's i64 wrap,
#                                   FALSE (real Elm, whose Int is a JS double,
#                                   says true; this is L3's semantics and the
#                                   unit must not move it)
#   regDiv     7 // -2                    -3  (unchanged route)
#   regMod     modBy -2 7                  1  (THIS Prelude's truncating modBy,
#                                         NOT real Elm's floored -1)
#   regNegDiv  (0 - 7) // 2               -3  (unchanged route)
#
# THE CELL OPERAND ARRIVES AS AN argv PARAMETER: an inline `(2^60 - 1) + 1` is a
# RAW chain (isIntKnown admits `+ - *`), so it never boxes and never exercises
# the untag's heap arm — MEASURED, and it is why these rows pass a value instead.
# The runtime's argv parser is exact for i64 (2^60, 2^60+1, 2^63-1 and -2^60-1
# all round-trip). THE GOLDENS ARE MEASURED on the pre-unit bundle (the Rt.*
# route); each also agrees with exact i64 arithmetic. intproc (not `run`)
# because `run` registers a compile group and the corpus baseline pins the
# artifact set.
intproc s4w main      0 "11111110110101" "" 3
intproc s4w bigLt     0 "true"  "" 1152921504606846976
intproc s4w bigEq     0 "true"  "" 1152921504606846976
intproc s4w bigEq2    0 "true"  "" 1152921504606846976 1152921504606846976
intproc s4w bigGe     0 "true"  "" 1152921504606846976
intproc s4w negBig    0 "true"  "" -1152921504606846977
intproc s4w wrapCmp   0 "false" "" 9223372036854775807
intproc s4w regDiv    0 "-3" "" 0
intproc s4w regMod    0 "1" "" 0
intproc s4w regNegDiv 0 "-3" "" 0

# ==================== S4-w U3: ARITHMETIC, ONE BOXING BOUNDARY ====================
# On the word arm `+ - *` on two Int-PROVEN operands now lower to the raw i64 op
# and the tag/overflow cost is paid ONCE per VALUE by the existing fixnum writer
# (`storeWordCell tagNumber`: `w << 3 >> 3 == w`, failure -> the `Rt.boxInt`
# seat), instead of a call to Rt.+/Rt.-/Rt.* per op.  These rows are the
# BEHAVIOURAL half; TestMain's `addProbe` rows are the structural half.
#
# EVERY GOLDEN IS MEASURED TWICE: exact i64 arithmetic, and the pre-unit bundle
# (the Rt.* route) — the two agree on all of them, including the WRAP row,
# because `Rt.+`'s own `mknum` is the writer this unit reuses.  Where real Elm
# (a JS double) would differ, the row's comment says so.
#
#   addp/subp/mulp    a + b / a - b / a * b on Int PARAMS — each appears TWICE,
#                     once with positives and once with a negative operand
#   chain3            a + b + c           ONE raw tree, no intermediate box
#   mixed             (a + b) * (c - d)   two raw sub-trees, one raw multiply
#   letTwice          let s = a + b in s + s        a raw binder used TWICE
#   letCall           let s = a + b in combine s s  a call ARG
#   letList           let s = a + b in sum [s, s]   a LIST ELEMENT
#   letCapture        let s = a + b in (\_ -> s) 0  a CLOSURE CAPTURE
#   letCase           case a + b of 1 -> .. ; _ -> ..  a CASE SCRUTINEE
#                     (two rows: the 1 arm and the _ arm)
#   appArm            dbl a + dbl b with dbl : Int -> Int   E3b's App arm
#   appCtl            ident a + ident b with ident : a -> a  THE CONTROL: a
#                     polymorphic entry is DENIED, so this keeps Rt.+
#   ovAdd/ovMul/ovSub outside i61 -> the box arm is TAKEN (a missing box arm is
#                     the silent truncation this unit must not ship)
#   ovMax             maxBound + 1: the raw i64 WRAP (L3's semantics, unchanged),
#                     boxed; real Elm would answer 9223372036854775808
#   ovCell            a CELL param minus 1 -> untagged through the heap arm and
#                     RETAGGED as a fixnum
#   ovRound           (n + 1) - 1 at n = 2^60-1: the intermediate is outside i61
#                     but never a VALUE, so nothing boxes and the answer is n
#   wrapAddCmp        n + 1 < 0 at maxBound: a U3 raw chain under U1's raw compare
intproc s4w addp       0 "8"  "" 3 5
intproc s4w addp       0 "-1" "" -4 3
intproc s4w subp       0 "-2" "" 3 5
intproc s4w subp       0 "-1" "" -4 -3
intproc s4w mulp       0 "42" "" 6 7
intproc s4w mulp       0 "-12" "" -3 4
intproc s4w chain3     0 "6"  "" 1 2 3
intproc s4w mixed      0 "15" "" 2 3 4 1
intproc s4w letTwice   0 "14" "" 3 4
intproc s4w letCall    0 "21" "" 3 4
intproc s4w letList    0 "14" "" 3 4
intproc s4w letCapture 0 "7"  "" 3 4
intproc s4w letCase    0 "10" "" 1 0
intproc s4w letCase    0 "20" "" 2 0
intproc s4w appArm     0 "14" "" 3 4
intproc s4w appCtl     0 "7"  "" 3 4
intproc s4w ovAdd      0 "1152921504606846976"   "" 1152921504606846975
intproc s4w ovMul      0 "4611686018427387900"   "" 1152921504606846975
intproc s4w ovSub      0 "-1152921504606846977"  "" -1152921504606846976
intproc s4w ovMax      0 "-9223372036854775808"  "" 9223372036854775807
intproc s4w ovCell     0 "1152921504606846975"   "" 1152921504606846976
intproc s4w ovRound    0 "1152921504606846975"   "" 1152921504606846975
intproc s4w wrapAddCmp 0 "true" "" 9223372036854775807

# ==================== L1: the `^` operator ====================
# `^` was already in the parser (Elm's precedence 8, right-associative); what did
# not exist was a checker row, a lowering row and a runtime prim, so every `^`
# in a program was an unknown-operator error. These rows pin the semantics the
# design decides (§9): exponentiation by squaring, i64 wrap (consistent with
# `*`), `0 ^ 0 = 1`, and a NAMED HALT on a negative exponent rather than a quiet 0.
#
#   powsmall  2 ^ 10            -> 1024
#   powzero   0 ^ 0             -> 1        (the accumulator's start)
#   powwrap   2 ^ 64            -> 0        (i64 wrap, exactly as `*` does)
#   powbig    3 ^ 39            -> 4052555153018976267 (exact, big)
#   powneg    2 ^ (0 - 1)       -> rc 1 + the runtime's message
intproc intpow powsmall 0 "1024"  ""
intproc intpow powzero  0 "1"     ""
intproc intpow powwrap  0 "0"     ""
intproc intpow powbig   0 "4052555153018976267" ""
intproc intpow powneg   1 ""      'qbe-rt: negative exponent: `^` requires an exponent >= 0'  1

# ==================== THE `Basics` FLOAT KERNEL (float-kernel unit) ====================
#
# elm/core's Basics exposes 14 Math functions + `e`/`pi`, and every one of them
# is an Elm.Kernel.Basics JS call.  This tree had NONE of them (Prelude's
# `basicsIsNaN` answered a constant `False`), so a ported module's `sqrt` was an
# unknown name.  The sixteen runtime seats are runtime.mid's float block over
# libm; the fifteen Elm bindings are Prelude.basics*.
#
# EVERY EXPECTED STRING BELOW IS NODE'S OUTPUT for the same expression
# (Math.sqrt / Math.round / `n|0` / Math.log(n)/Math.log(b) / Math.*), computed
# in node and pasted — never an Osier snapshot.  The float printer is
# shortest-round-trip, so the text is the exact double; an integral double takes
# the ".0" suffix (logbasetwo -> 10.0).
#
# The rows that discriminate a plausible-but-wrong body:
#   roundez    round 0.49999999999999994 -> 0   (floor(x+0.5) answers 1)
#   roundneg   round -2.5   -> -2               (libm round() answers -3)
#   roundhalf  round -0.5   -> 0                (libm round() answers -1)
#   logbasten  logBase 10 1000 -> 2.9999999999999996 (a log10/pow shortcut says 3)
#   truncneg   truncate -2.9 -> -2              (`n|0` truncates toward zero)
#   isnannull  isNaN (0.0/0.0) -> 1             (the constant-False stub fails)
#   the four *nan/*inf rows: the Int seats REFUSE by name (rc 1, no stdout)
intproc floatkernel sqrtt     0 "1.5"                 ""
intproc floatkernel sqrttwo   0 "1.4142135623730951"  ""
intproc floatkernel logbasetwo 0 "10.0"               ""
intproc floatkernel logbasten 0 "2.9999999999999996"  ""
intproc floatkernel logbasee  0 "1.6094379124341003"  ""
intproc floatkernel sint      0 "0.8414709848078965"  ""
intproc floatkernel cost      0 "0.5403023058681398"  ""
intproc floatkernel tant      0 "1.5574077246549023"  ""
intproc floatkernel asint     0 "0.5235987755982989"  ""
intproc floatkernel acost     0 "1.0471975511965979"  ""
intproc floatkernel atant     0 "0.7853981633974483"  ""
intproc floatkernel atan2t    0 "0.4636476090008061"  ""
intproc floatkernel et        0 "2.718281828459045"   ""
intproc floatkernel pit       0 "3.141592653589793"   ""
intproc floatkernel degreet   0 "3.141592653589793"   ""
intproc floatkernel degreet60 0 "1.0471975511965976"  ""
intproc floatkernel radianst  0 "1.0"                 ""
intproc floatkernel turnst    0 "3.141592653589793"   ""
intproc floatkernel roundt    0 "3"  ""
intproc floatkernel roundneg  0 "-2" ""
intproc floatkernel roundez   0 "0"  ""
intproc floatkernel roundhalf 0 "0"  ""
intproc floatkernel floort    0 "2"  ""
intproc floatkernel floorneg  0 "-3" ""
intproc floatkernel ceilt     0 "3"  ""
intproc floatkernel ceilneg   0 "-2" ""
intproc floatkernel trunct    0 "2"  ""
intproc floatkernel truncneg  0 "-2" ""
intproc floatkernel isnansq   0 "1"  ""
intproc floatkernel isnanplain 0 "0" ""
intproc floatkernel isnannull 0 "1"  ""
intproc floatkernel isinft    0 "1"  ""
intproc floatkernel isinfplain 0 "0" ""
intproc floatkernel roundnan  1 ""   'qbe-rt: round: NaN or Infinity has no Int value'
intproc floatkernel floorinf  1 ""   'qbe-rt: floor: NaN or Infinity has no Int value'
intproc floatkernel ceilinf   1 ""   'qbe-rt: ceiling: NaN or Infinity has no Int value'
intproc floatkernel truncinf  1 ""   'qbe-rt: truncate: NaN or Infinity has no Int value'

# --- the Int family PAST 2^31 (the f64->Int i64 unit) ---
#
# Every row above stays inside 2^31, where ftoi32 and the i64 seat agree — which
# is why they all passed while `floor`/`ceiling`/`round`/`truncate` still went
# through the 32-bit node.  THESE rows cross the boundary, and each expectation
# is node's (`Math.trunc`/`Math.round`/`Math.floor`/`Math.ceil` on the same
# expression), i.e. real Elm's Int: exact to 2^53, with round's tie going toward
# +Infinity.  RED-FIRST: every one of them answers INT32_MIN (or wraps at 2^32)
# under the old ftoi32 seat.
intproc floatkernel truncbig     0 "3000000000"    ""
intproc floatkernel truncbigneg  0 "-3000000000"   ""
intproc floatkernel roundbig     0 "3000000001"    ""
intproc floatkernel roundpastlog 0 "2147483649"    ""
intproc floatkernel floorbig     0 "4294967296"    ""
intproc floatkernel ceilbigneg   0 "-2147483649"   ""
intproc floatkernel roundbigneg  0 "-2147483649"   ""
intproc floatkernel trunc2p53    0 "9007199254740992"  ""
intproc floatkernel floor2p53neg 0 "-9007199254740992" ""

# --- A1: the BINDING OPERATORS `let*` / `let+ … and+` (handoff letstar) ---
#
# A pure pre-typecheck desugar in the parser: `let* p = e in b` becomes
# `andThen (\p -> b) e` and `let+ p = e1 and+ q = e2 in b` becomes
# `map2 (\p q -> b) e1 e2`, with `andThen`/`map2` resolving in scope as ORDINARY
# names.  The checker and the lowerer never learn the construct, so the
# evidence that it works is ordinary value rows plus the three refusals.
#
# The two POSITIVE fixtures are separate because the desugar emits bare names
# and `Maybe`/`Result` both expose `andThen`/`map2`: one module, one monad —
# OCaml's `( let* )`-per-scope model, enforced by the pre-existing ambiguity
# check (letstar_ambig.elm pins that it FIRES).
letrow letstar        main          "$(read_expected letstar)"
letrow letstar        andplus       "$(read_expected letstar.andplus)"
letrow letstar        shortcircuit  "$(read_expected letstar.shortcircuit)"
letrow letstar_res    main          "$(read_expected letstar_res)"
letrow letstar_res    andplus       "$(read_expected letstar_res.andplus)"
letrow letstar_res    shortcircuit  "$(read_expected letstar_res.shortcircuit)"
# No `andThen` in scope: the synthesized reference fails as any unknown name
# does, POSITIONED AT THE `let*` KEYWORD (line 11 column 5 — the synthesized
# node's range), which is what makes the message name the construct the user
# wrote rather than an invented name they cannot see.
intreject letstar_nobind 'type error at 11:5: unknown name: andThen'
# Mixed monads: Maybe's `map2` applied to a Result value.  A TYPE error, not a
# silent coercion.
intreject letstar_mixed  'cannot unify Prelude.Maybe number with Prelude.Result'
# Two modules exposing `andThen` — the ambiguity error is the FEATURE: it
# forces the one-monad-per-module shape instead of silently picking a row.
intreject letstar_ambig  'is imported via `exposing` from two different modules: Maybe and Result'
# The v1 shape is TWO bindings: an n-ary `and+` chain is not right-nestable
# with `map2` alone, so 3+ is refused by name rather than mis-desugared.
intreject letstar_three  '`let+` takes exactly two bindings'

# --- H1a: THE STAGING SURFACE `.< e >.` (quote) / `.~e.` (splice) ---
#
# A pure pre-typecheck desugar in the parser: `.< a .~x. b >.` becomes
# `Staging.quote [ Staging.text "a ", Staging.splice x, Staging.text " b" ]`,
# with `Staging.*` resolving as ORDINARY qualified names (`import Staging`).  The
# checker and the lowerer never learn the construct, so the evidence is ordinary
# value rows plus the three refusals.
#
# `stagegen` is the generator the surface exists for: it PRINTS a whole module
# and `stageemit` is that module — the `stagesame` row keeps the two
# byte-identical, so the printed text is source this compiler parses, checks and
# runs.  `stagewords` adds the pieces the first row does not reach (a literal `.`
# in the text, two splices in source order, splice bodies that are applications
# over the enclosing scope) and the empty template.
stagerow    stageemit   main  "$(read_expected stageemit)"
stagerow    stagegen    main  "$(read_expected stagegen)"
stagerow    stagewords  main  "$(read_expected stagewords)"
stagerow    stagewords  blank "$(read_expected stagewords.blank)"
stagesame   stageemit stagegen.module
# A splice outside a quote: a named, COMMITTED refusal at the `.~`.
intreject   stagenoq  'a splice `.~e.` is only valid inside a quote'
# An unterminated quote: EOF is a legal end of TEXT, so the closing `>.` is
# checked by name rather than left to a far-away dead end.
intreject   stageopen 'unterminated quote: the template must be closed with `>.`'
# A non-Code splice: `Code` is a NOMINAL type with a private constructor (U1), so
# splicing a NUMBER is a type error, not a silent rendering.  Needs `Staging` in
# scope to reach it.
stagereject stagensp  'cannot unify number with Staging.Code'
# U2: THE NO-STRINGS ROWS.  A raw quote's hole takes `Code`, so a String literal
# is refused by NAME, and so is `++` on a Code value: text is COMPOSED with
# `Staging.quote [...]` and OBSERVED with `Staging.render`, never spliced or
# concatenated as a String.  Both rows are RED on the pre-U1 lib, where
# `type alias Code = String` made both fixtures compile — the words below are
# the measured diagnostics, not predictions.  (`Staging` must be in scope: the
# desugar names it, and an unresolved name would mask the real error.)
stagereject stagenostr  'cannot unify Staging.Code with String'
stagereject stageconcat 'cannot unify appendable with Staging.Code'

# --- H2: THE TYPED QUOTE `.[ e ].` (the staging discipline in the CHECKER) ---
#
# The body is a PARSED EXPRESSION, not a text slice, so the checker can apply
# the calculus's staging rule to it (§9.3): the template's body is typed at the
# AMBIENT store (the store as it was before the nearest enclosing GADT branch),
# the quote's type is `Code τ` (a builtin arity-1 constructor — a bare `Code` is
# still the raw route's `type alias Code = String`, see `stagegen`/`stagewords`),
# and a splice `.~e.` requires `e : Code τ'` at the SITE store while the hole
# stands for a `τ'`.  The EMIT is the raw route's own `Staging.quote`
# application, built at parse time, so these rows are ordinary value rows plus
# the named refusals — and each row's source group carries core-libs/Staging.elm.
#
#   typedquote_clean      the clean cases: outside any branch, over an ambient
#                         variable, and INSIDE a GADT branch whose body does not
#                         need the branch's refinement.
#   typedquote_mini       the plan's typed staged interpreter (`compile : Expr a
#                         -> Code a` over a 2-ctor GADT DSL) — the CHECKER story
#                         end to end: each branch's quote at the ambient store,
#                         each splice's index typing its hole, the branch result
#                         discharging `Code Int` against `Code a`.  Its residual
#                         text names the `Lit` binder, which is the v1 text
#                         route's honest limit (see the fixture).
#   typedquote_residual   a residual SPLICED where its index type is expected,
#                         and the emitted text RUN: `(1) + ((2) + (3))`.
stagerow    typedquote_clean     main  "$(read_expected typedquote_clean)"
stagerow    typedquote_mini      main  "$(read_expected typedquote_mini)"
stagerow    typedquote_residual  main  "$(read_expected typedquote_residual)"
# THE §9.2 COUNTEREXAMPLE, refused IN-LANGUAGE: the template's body reads a field
# only the branch's row refinement licenses, so it fails at the ambient store and
# succeeds under the branch store — the named tier_R escape (a refinement is a
# store FACT with no substitution image).  MetaOCaml prohibits this shape; here
# it is a diagnostic, and this row is what makes the refusal checkable.
stagereject typedquote_escape    'CodeResult tier_R'
# A body ill-typed under BOTH stores is an ORDINARY error, not the escape: the
# gate pins the unifier's own words, so a compiler that classified every failed
# body as tier_R would fail here.
stagereject typedquote_badbody   'cannot unify number with String'
# The splice rule: `.~e.` requires `e : Code τ'`; a plain number is refused.
stagereject typedquote_badsplice 'cannot unify number with Code'
# The type is REAL: a typed quote is `Code Int`, not the text route's `String`
# — and since L1d U2 a `Code` carries its CONTEXT index, so the arity-1 spelling
# is `Code {} Int` (closed code) and that is the type the refusal names.
stagereject typedquote_notstring 'cannot unify Code {} Int with String'
# L1d U1: the LABEL BINDER's SURFACE exists and its RULE does not.  The prefix
# `.\` parses (it starts no expression of its own) and the label TERM reaches
# the checker as site code, so the refusal is BY NAME at the binder rather than
# a silent ordinary lambda — an unchecked binder would be the hole this unit
# must not open.  L1d U2 REPLACES this row with the rule's own rows.
#
# L1d U2: THE RULE EXISTS, so the fixture's verdict MOVED to the rule's own
# answer: the binder makes the quote `Code b (a -> number)` (a residual lambda
# of one argument), which is not the `Code {} Int` the annotation asks for.  The
# fixture's source and comment are U1's and are kept byte-for-byte (the plan's
# "keep the row, update the expectation"); its comment now describes history.
stagereject typedquote_binder_unchecked 'cannot unify a -> number with Int'

# --- L1d U2: THE CONTEXT INDEX, THE REFERENCE, AND THE LABEL BINDER ---
#
# `Code` gained a CONTEXT index (`Code ctx τ`, with `Code τ` = `Code {} τ`), a
# SPLICE of a LABEL TERM is a REFERENCE licensed by that context, and
# `.[ .\( lbl ) -> e ].` is the BINDER that removes one label from it.  The rows
# below are the rule's own negatives (each pinned by NAME, so a rule that
# stopped refusing for the right reason reds here) and its two positives.
#
#   typedquote_openrender      a reference leaves its label in the context, and
#                              `render : Code {} a -> String` takes CLOSED code.
#   typedquote_labelref_rigid  a reference under a RIGID context has no
#                              membership: the licence is the context, not the
#                              spelling (the brief's design (A) would accept it).
#   typedquote_binder_wronglabel  the split is at the BODY's context: a binder
#                              naming a label it does not have is refused.
#   typedquote_binder_dup      a binder must FIND its label: the inner binder
#                              removed `x`, so the outer split has nothing to
#                              remove. (NOT "bound once" — a flex inner tail
#                              accepts a second, vacuous binder.)
#   typedquote_binder_open     one binder does not close a two-label context.
#   typedquote_binder_escape   the §9.2 counterexample THROUGH a binder: the
#                              split resolves through the branch equation at the
#                              SITE store, so the result carries a branch-local
#                              tail and the escape rule still refuses.
#   typedquote_binder_branch   THE REVIEW'S BLOCKER: a REFERENCE-established
#                              context (`{ x : a | b }`, a field + a FLEX tail)
#                              returned at a branch RESULT whose declared type
#                              is the signature's rigid `env`. The rebuild test
#                              must see the equation body FROZEN — unfrozen, the
#                              row unifier pushes `x` into the equation's tail
#                              and the program renders `(\q -> x)`, a free token
#                              from a type-checked program.
#   typedquote_binder_badname  the parser accepts a superset; the checker owns
#                              "not a label term".
#   typedquote_binder_ok       THE RESIDUAL: `(\x -> x + 1)` from a running
#                              program — the reference's token is the label's
#                              string and the binder's pieces are the lambda.
#   typedquote_ref_merge       two references' contexts MERGE through the row
#                              unifier (no label-set index could), and the
#                              splice carries the context out: `(\x -> (\y ->
#                              x + y))`.
#   typedquote_binder_alias    THE ACCEPTANCE HALF of the branch-result rule:
#                              a flex alias of the equation's body (the tail
#                              still `rho`) must still unify through `Code`.
#                              Green on both trees, so it pins a future
#                              OVER-freeze, not this fix.
stagereject typedquote_openrender       'open code cannot be rendered: bind x first'
stagereject typedquote_labelref_rigid   'a label reference needs its label in the code'
stagereject typedquote_binder_wronglabel 'a label binder must name a label the code'
stagereject typedquote_binder_dup       'a label binder must name a label the code'
stagereject typedquote_binder_open      'open code cannot be rendered: bind y first'
stagereject typedquote_binder_escape    'escaping row equation'
stagereject typedquote_binder_branch    'escaping row equation'
stagereject typedquote_binder_badname   'a label binder'
stagerow    typedquote_binder_ok        main  "$(read_expected typedquote_binder_ok)"
stagerow    typedquote_ref_merge        main  "$(read_expected typedquote_ref_merge)"
stagerow    typedquote_binder_alias     main  "$(read_expected typedquote_binder_alias)"

# --- O1: THE FLEX-LITERAL DISCHARGE (a literal at a rigid GADT result index) ---
#
# An INTEGER LITERAL's type is a FLEX `number` variable (`inferExprGo`'s
# `Integer` arm).  At a branch whose result index is RIGID the branch's result
# unify is therefore `number ~ a`, and `unifyVarVar` refuses that pair as
# `FlexConflict` BY DESIGN — it is the same rule that makes
# `f : a -> a / f x = x + 1` red.  R-RESULT-DISCHARGE (the rule that lets a
# branch knowing `a ~ Int` answer an `Int` AT type `a`) was keyed on
# `Err (Uni.RigidVar a t)` only, so a literal never reached it: a CONCRETE `Int`
# (`codeOfInt n`, or `.[ n ].` with `n : Int`) discharged, `.[ 1 ].` did not.
# The fix gives the discharge a SECOND DOOR on `FlexConflict`, reusing the same
# re-check (`replaceVar` the equation's body into both sides, re-unify), so the
# flex marker meets the equation's concrete body and `propagate` VALIDATES it.
#
# The six rows are one property, in both directions:
#
#   flexlit_int      a plain literal at an Int index (`type a. E a -> a`) — the
#                    no-quote shape, so the defect is a UNIFIER one and not a
#                    staging one.  MEASURED before: `cannot unify number with a`.
#   flexlit_float    the SAME literal at a FLOAT index — `number ~ Float` is
#                    legal (a literal IS a Float in a Float context; the run
#                    prints 1.5, so the value is a real float).  This row is
#                    what a DEFAULTING fix would break, and label-variables.md
#                    §15.3 predicted it would refuse; the measurement corrected
#                    the doc.
#   flexlit_quote    the minimal typed-quote reproducer (`.[ 1 ].` in both arms
#                    of a two-index GADT).  MEASURED before: `cannot unify number
#                    with a`.
#   flexlit_flagship the staged typed interpreter's twin with the `Var` arm
#                    answering `.[ 1 ].` — `TestMain`'s typedLiftRows row 8 and
#                    `staging.md`'s "two shape constraints" bullet.  MEASURED
#                    before: `cannot unify Bool with Int` at the `Lt` arm (the
#                    plain path's MASK, not the defect's message).  The residual
#                    is `compile` applied to a `Var`, so the branch RUNS.
#   flexlit_string   MUST STAY RED: a `number` answer at a String index — the
#                    discharge routes the pair through `propagate`, which
#                    refuses.  A fix that dropped the marker to accept it would
#                    turn this row green, which is O1's only unsound direction.
#   flexlit_boolnum  MUST STAY RED: the same at a Bool index.
#
# The two refusals' PINNED WORDS are the plain path's (`cannot unify number with
# a`), not the retry's (`… with String` / `… with Bool`): `orElse (\_ ->
# fail plainErr)` reports the abandoned path's error, which is the SEPARATE
# diagnostics defect label-variables.md §15.6 records and this unit does not
# touch.  The rows pin "still refused" — the marker's own validation is pinned
# by `flexlit_float` compiling beside them.
#
# EVERY row registers NO compile group (`stagerow`/`elmerr`/the `d3row`
# `add_check` shape), so the corpus baseline's artifact set is unchanged:
# 790 + 6 = 796.
stagerow    flexlit_quote             main  "$(read_expected flexlit_quote)"
stagerow    flexlit_flagship          main  "$(read_expected flexlit_flagship)"
add_check natrun flexlit_int main "$(read_expected flexlit_int)" "" "" "$FIX/flexlit_int.elm" "" flexlit_int "$FIX/flexlit_int.elm"
add_check natrun flexlit_float main "$(read_expected flexlit_float)" "" "" "$FIX/flexlit_float.elm" "" flexlit_float "$FIX/flexlit_float.elm"
elmerr      flexlit_string  'cannot unify number with a'
elmerr      flexlit_boolnum 'cannot unify number with a'

# --- D3b: THE ADT-LEVEL KIND FIX, at the language surface ---
#
# `ctorScheme` pre-binds every ADT generic at the kind its own DECLARATION gives
# it (docs/research/label-variables.md §13.1.4), so a parameter that is a row
# tail in ONE constructor is `KRow` in ALL of them.  Before the fix `Lit`'s
# `env` was `KType` while `Let`'s was `KRow`, and the extended-row `Let` over a
# `Lit` body was refused `cannot unify a with a (kind mismatch: a row variable
# vs a value type variable)`.
#
# `d3row` is a native row that registers NO compile group (the `letrow` shape:
# it builds its own binary on demand, so the corpus baseline's artifact set is
# unchanged) — it pins the ACCEPTED program and the VALUE it computes, not just
# the absence of an error.  The refusal direction (a row parameter instantiated
# at `Int`) is pinned in TestMain's D3b rows.
add_check natrun d3row main "$(read_expected d3row)" "" "" "$FIX/d3row.elm" "" d3row "$FIX/d3row.elm"

# --- D4b: `getField` BEHIND A GENERIC ENV (the use-site record discharge) ---
#
# `eval : type env. Expr env Int -> env -> Int` with `Var lbl w -> case w of
# Here _ -> getField lbl r`: the branch's witness refines the SIGNATURE's rigid
# `env` (`env ~ { l : Int | rho' }`), so `r`'s record type lives in the equation
# STORE and the use was refused `is rigid (from the signature)`. The discharge
# re-checks the application with `env` one-way replaced by the equation's body
# and the body's free variables FROZEN — so only the wanted side's fresh
# variables bind and the body's flex tail cannot absorb a field the branch does
# not license.
#
# `labelenvget` registers NO compile group (the `d3row` shape: it builds its own
# binary on demand, so the corpus baseline's artifact set is unchanged) and pins
# the ACCEPTED program and its VALUE: two different labels over ONE record, so a
# wrong-field read moves the sum.
add_check natrun labelenvget main "$(read_expected labelenvget)" "" "" "$FIX/labelenvget.elm" "" labelenvget "$FIX/labelenvget.elm"
# NEGATIVE: no `Here` case -> no equation on `env` -> nothing licenses the read
# (the historical message, unchanged).
intreject labelenv_noeq 'is rigid (from the signature) and cannot be unified with {a:b| c}'
# NEGATIVE (THE FREEZE — the load-bearing row): the body reads a field the
# equation does not name. WITHOUT the freeze this COMPILES and the well-typed
# call TRAPS (`qbe-rt: division by zero`, getField's missing-field arm).
intreject labelenv_absorb 'cannot be unified with {a:Int| b}'
# NEGATIVE: the refined record RETURNED at a signature row var — the RESULT
# rule is untouched, so a use-discharge cannot become a result-discharge.
intreject labelenv_leak 'cannot be unified with {a:Int| b}'
# NEGATIVE: the same through a wildcard sibling and an unconstrained result.
intreject labelenv_wildcard 'cannot be unified with {a:Int| b}'
# NEGATIVE: two DISTINCT rigid labels over one `env` — nothing equates them, so
# the fix must not compare labels modulo the store.
intreject labelenv_twolabels 'cannot be unified with {a:Int| b}'
# NEGATIVE: a KROW-target record equation at a use (`selDisch`'s territory) —
# the KType restriction, byte-identical to today.
intreject labelenv_krow 'cannot be unified with {y:Int| a}'
# NEGATIVE: the typed-quote boundary — the template is checked at the AMBIENT
# store, so the branch's refinement is not visible inside it (tier_R by name).
stagereject labelenv_quote 'CodeResult tier_R'

# --- RANK-2 U2: THE CHECKER (`TForall` in argument position) ---
#
# U1's `rank2_surface_unchecked` row is RETIRED HERE, not edited: it pinned the
# blanket `a \`type\` binder inside a type is not checked yet (A2 U2)` refusal,
# which was U1's placeholder for exactly the work this unit does — the message
# no longer exists in the compiler and U1's fixture (`use : (type a. a -> a) ->
# Int` with `use (\x -> x)`) now CHECKS, so the fixture is deleted with the row.
# Two rows carry the handover instead: TestMain's `rank2SurfaceRows` (the
# argument spelling checks, the tuple and record-field spellings are refused by
# the POSITION rule's name) and this section's `rank2_posrefuse`.
#
# Three native rows (one parameter used at two
# types, the SPEC value argument, the nested argument position) and five
# refusals, one per rule: rigidity, the skolem's rigid-row unselectability, the
# escape check, the position rule and no-shadowing.
#
# Every row registers NO compile group (the `labelenvget` shape: they own their
# compile), so the corpus baseline's artifact set stays at 167 and the
# byte-identity check keeps proving that no existing program's emit moved (no
# existing program writes a `TForall`).
add_check natrun rank2_id main "$(read_expected rank2_id)" "" "" "$FIX/rank2_id.elm" "" rank2_id "$FIX/rank2_id.elm"
add_check natrun rank2_spec main "$(read_expected rank2_spec)" "" "" "$FIX/rank2_spec.elm" "" rank2_spec "$FIX/rank2_spec.elm"
add_check natrun rank2_nested main "$(read_expected rank2_nested)" "" "" "$FIX/rank2_nested.elm" "" rank2_nested "$FIX/rank2_nested.elm"
# The rank-1 wall, reproduced INSIDE a rank-2 callee: the argument is checked
# against a SKOLEM, so `+`'s flex `number` meets a rigid variable.
elmerr rank2_rigid_neg 'cannot unify number with a'
# STAYS RED: the callee may instantiate the binder at a row WITHOUT `x`, so the
# `Here` witness must not license the selection on the skolem.
elmerr rank2_branch_neg 'is rigid (from the signature) and cannot be unified with {x:a| b}'
# The escape check: the skolem reached a variable IN SCOPE that outlives the
# argument (an enclosing lambda's parameter).
elmerr rank2_escape_neg 'the polymorphic argument'"'"'s type variable escapes its argument'
# The RESULT position — A2b U1 legalized it and A2b U2's CHECK SEAT made it
# USABLE, so this row is now a POSITIVE (the plan's "rank2_posrefuse flips to a
# positive"; the name is kept). Before U2 it pinned the refusal the CHECKER
# still gave a legalized position: the clause's body was inferred (`\x -> x` at
# a fresh variable) and then unified with the expected `(type a. a -> a)`, which
# the unifier refuses by name (`a polymorphic type may not be unified`).
add_check natrun rank2_posrefuse main "$(read_expected rank2_posrefuse)" "" "" "$FIX/rank2_posrefuse.elm" "" rank2_posrefuse "$FIX/rank2_posrefuse.elm"
# No shadowing, by name.
elmerr rank2_shadow 'a nested `type` binder may not reuse a name that is used elsewhere in the same annotation (no shadowing)'
# --- RANK-2 U2-FIX: THE TWO SOUNDNESS-REVIEW SHOULD-FIXES ---
#
# `rank2_alpha` is the no-shadowing rule's FALSE POSITIVE: two INDEPENDENT
# argument-position binders reusing one name are alpha-equivalent to distinct
# names and must COMPILE (the U2 rule counted occurrences annotation-wide and
# refused it; `rank2_shadow` above stays red, which is the other side).
#
# `rank2_aliasfield` was the position rule's ALIAS BYPASS: `F` is legal on its
# own, and `type alias R = { g : F }` composed it into a RECORD FIELD with no
# named refusal, which U2 closed with the CONVERTED walk. It is now a POSITIVE:
# A2b U1 makes a record field's type a legal position, so the row keeps its job
# (the alias-composed route into a field, which only the converted walk can see)
# and pins the accept instead of the refusal. `use r = r.g (\x -> x)` reads the
# field and applies the polytyped argument, so the field's whole route is used.
#
# Both register NO compile group, like the rows above.
add_check natrun rank2_alpha main "$(read_expected rank2_alpha)" "" "" "$FIX/rank2_alpha.elm" "" rank2_alpha "$FIX/rank2_alpha.elm"
add_check natrun rank2_aliasfield main "$(read_expected rank2_aliasfield)" "" "" "$FIX/rank2_aliasfield.elm" "" rank2_aliasfield "$FIX/rank2_aliasfield.elm"

# --- A2b U1: THE VALIDATOR WIDENING (the position set + the let walk) ---
#
# A2b legalizes three positions — a record field, an arrow's RESULT, and a
# `let` annotation's own scheme — and CLOSES the `let` walk gap (§9-iii). The
# rows below pin what the rule still refuses BY NAME, plus the let annotation
# it newly sees (legal ones must not start refusing).
#
# `a2b_letsig` is the walk-gap proof: MEASURED on main @898f8ac, that program
# COMPILED, because neither `Env.firstBadBinder` nor `Env.firstBadPolyPosition`
# descended into an expression. `Env.letSignatures` makes both walks reach every
# `let`-embedded signature.
#
# NO row registers a compile group (the rank-2 shape), so the corpus baseline's
# artifact set stays 170 and byte-identity keeps proving no live program moved.
A2B_POSITION_MSG='a `type` binder is allowed only in a function'"'"'s argument or result position, a record field, or a let annotation'
elmerr a2b_tuplepos "$A2B_POSITION_MSG"
elmerr a2b_ctorarg "$A2B_POSITION_MSG"
elmerr a2b_ctorresult "$A2B_POSITION_MSG"
elmerr a2b_aliastop "$A2B_POSITION_MSG"
elmerr a2b_letsig "$A2B_POSITION_MSG"
add_check natrun a2b_letsig_ok main "$(read_expected a2b_letsig_ok)" "" "" "$FIX/a2b_letsig_ok.elm" "" a2b_letsig_ok "$FIX/a2b_letsig_ok.elm"

# --- A2b U2: THE FIELD + RESULT CHECK SEATS ---
#
# U1 legalized three POSITIONS; U2 adds the CHECKS that make two of them usable.
# The result seat: a clause whose expected result zonks to (or contains) a
# `TForall` CHECKs its body against the skolemised body instead of inferring it
# and unifying — which is what `rank2_posrefuse` above pins, flipped. The field
# seat: a record literal meeting an expected record type whose FIELD is a
# `TForall` checks that field's value the same way, and the row built from the
# expected field types still unifies with the expected record (so a missing or
# extra field is refused as before).
#
# SIX POSITIVES, one per route into the seats: the field's TOP binder in a
# literal (`a2b_fieldpos`), the same through a type ALIAS (`a2b_fieldalias` —
# only the converted walk sees the name), the argument position, where the
# domain CONTAINS the binder (`a2b_fieldarg`), the RECORD RESULT position,
# where both seats run in one program (`a2b_resrec`), an UPDATE setter, whose
# base carries the polytyped field (`a2b_fieldupdate`), and the result seat's
# "CONTAINS" half, an arrow domain inside the result (`a2b_resarrow`).
#
# SIX NEGATIVES: the check is a CHECK (a skolem is never bound,
# `a2b_fieldrigid`), it does not absorb the record's SHAPE (`a2b_fieldshape`),
# the escape check runs at BOTH new positions (`a2b_fieldescape` is the scope
# half, `a2b_resescape` is the scope half catching a HOLE variable the
# substitution half cannot see), a type hole whose demand is a POLYTYPE is
# refused by M1's close (`a2b_holepoly`), and the unifier still refuses to
# decompose a polytype (`a2b_polyunify` — the seats are checks, not a widening
# of `Unify.PolyUnify`).
#
# NO row registers a compile group (the rank-2 shape), so the corpus baseline's
# artifact set stays 170 and byte-identity keeps proving no live program moved.
A2B_ESCAPE_MSG='the polymorphic binder'"'"'s type variable escapes its position'
add_check natrun a2b_fieldpos main "$(read_expected a2b_fieldpos)" "" "" "$FIX/a2b_fieldpos.elm" "" a2b_fieldpos "$FIX/a2b_fieldpos.elm"
add_check natrun a2b_fieldalias main "$(read_expected a2b_fieldalias)" "" "" "$FIX/a2b_fieldalias.elm" "" a2b_fieldalias "$FIX/a2b_fieldalias.elm"
add_check natrun a2b_fieldarg main "$(read_expected a2b_fieldarg)" "" "" "$FIX/a2b_fieldarg.elm" "" a2b_fieldarg "$FIX/a2b_fieldarg.elm"
add_check natrun a2b_resrec main "$(read_expected a2b_resrec)" "" "" "$FIX/a2b_resrec.elm" "" a2b_resrec "$FIX/a2b_resrec.elm"
add_check natrun a2b_fieldupdate main "$(read_expected a2b_fieldupdate)" "" "" "$FIX/a2b_fieldupdate.elm" "" a2b_fieldupdate "$FIX/a2b_fieldupdate.elm"
# The result seat's "CONTAINS" half: the binder sits at the DOMAIN of an arrow
# that is itself the clause's result, so the expected type contains a `TForall`
# rather than being one. MEASURED on main @9dd9607: the rank-1 wall
# (`cannot unify Int with String`) — the body was inferred rank-1 before the
# position's polytype could reach the lambda's parameter.
add_check natrun a2b_resarrow main "$(read_expected a2b_resarrow)" "" "" "$FIX/a2b_resarrow.elm" "" a2b_resarrow "$FIX/a2b_resarrow.elm"
elmerr a2b_fieldrigid 'cannot unify number with a'
elmerr a2b_fieldshape 'missing field h'
elmerr a2b_fieldescape "$A2B_ESCAPE_MSG"
elmerr a2b_resescape "$A2B_ESCAPE_MSG"
elmerr a2b_holepoly 'cannot be closed over a shape containing a rigid type variable'
elmerr a2b_polyunify 'a polymorphic type may not be unified'

# --- A2b U3: THE LET SEAT + THE GENERALIZATION GUARD + THE TUPLE-NESTED FIELD ---
#
# U1 legalized three POSITIONS and U2 made two of them usable; U3 does the third
# and settles the split the U1/U2 reviews left open.
#
# THE LET SEAT (`a2b_letpos`): an annotated `let` function's signature is no
# longer dropped. `Env.letSignatureTypes` converts every `let` annotation that
# SPELLS a binder, `inferAnnotatedLet` freshens it, skolemises its top binder,
# checks the RHS against the skolemised body and runs the escape check with the
# LET-BOUND SCHEME'S BODY as the result surface — and the binding's scheme IS
# the annotation. A monomorphic `let` signature is still ignored (the
# pre-existing drop-not-trust behaviour, unchanged).
#
# THE GENERALIZATION GUARD (`a2b_letgen`): an INFERRED `let` whose type IS a
# `TForall` refuses BY NAME before the scheme is stored (the F0 twin). The test
# is `isForall`, NOT `containsForall`: a value whose type merely HAS a polytyped
# field is ordinary (`a2b_fieldupdate` binds one in a `let` and stays green) —
# MEASURED, the wider test refused that landed positive. MEASURED on main
# @8db3d7c: the row's program COMPILED, so it pins a deliberate conservative
# refusal — the annotated form above is the checked way to bind one.
#
# THE TUPLE-NESTED FIELD (`a2b_tuplefield`, `a2b_tupleescape`): the door has
# legalized `( { g : type a. a -> a }, Int )` since U1, but the checker only
# descended into a record literal the expected type reached DIRECTLY, so the
# record inside the tuple was inferred and its field refused by the unifier — a
# door/checker split. `checkAgainst`'s TUPLE arm walks an expected `TTuple` whose
# elements contain a binder element by element, so the record reaches U2's field
# seat (and its escape check) instead.
#
# THE TWO PINNED DIVERGENCES (`a2b_fieldpat`, `a2b_letfieldval` — see each
# fixture's header): a record PATTERN destructuring a polytyped field needs no
# seat (each use instantiates), and a LET-BOUND field value is REFUSED, not
# checked (`checkAgainst` does not descend into a `let` expression). Both were
# MEASURED by the U2 review and pinned by no row.
#
# THE NOT-TOO-GENERAL RE-CHECK (`a2b_letgen_free`, A2b U3-FIX): the let seat
# freshens the annotation's FREE generics FLEXIBLY (only a binder's own
# variables are skolemised), so the RHS check could BIND one while the stored
# scheme stayed the annotation — `let f : (type a. a -> b) -> b; f = \g -> 3`
# COMPILED and printed `3` for a `main : String` (MEASURED on the branch before
# the fix, native binary). The top level has refused exactly this shape since
# OPTION-B soundness (`annotationNotTooGeneral`); `letAnnotationNotTooGeneral`
# runs the same check on the let path before the scheme is stored. A free
# generic the body does NOT pin (it arrives through a domain) stays a generic
# and the binding keeps it — TestMain pins that side.
#
# NO row registers a compile group (the rank-2 shape), so the corpus baseline's
# artifact set stays 170 and byte-identity keeps proving no live program moved.
add_check natrun a2b_letpos main "$(read_expected a2b_letpos)" "" "" "$FIX/a2b_letpos.elm" "" a2b_letpos "$FIX/a2b_letpos.elm"
add_check natrun a2b_tuplefield main "$(read_expected a2b_tuplefield)" "" "" "$FIX/a2b_tuplefield.elm" "" a2b_tuplefield "$FIX/a2b_tuplefield.elm"
add_check natrun a2b_fieldpat main "$(read_expected a2b_fieldpat)" "" "" "$FIX/a2b_fieldpat.elm" "" a2b_fieldpat "$FIX/a2b_fieldpat.elm"
elmerr a2b_letgen 'a binding may not be let-generalized to a polytype'
elmerr a2b_letescape "$A2B_ESCAPE_MSG"
elmerr a2b_tupleescape "$A2B_ESCAPE_MSG"
elmerr a2b_letfieldval 'a polymorphic type may not be unified'
elmerr a2b_letgen_free 'annotation is too general'

# --- A2b U4: THE EXAMPLE (modules as records) ---
#
# `a2b_modrec` is examples/research/a2b-records/Records.elm: a record whose
# FIELDS are polytyped functions, used as a module. The signature is a record
# alias (`Module`) with a `type` binder at each field's top; the implementation
# is a record literal CHECKED against it (the U2 field seat: skolemise → check →
# escape → unmark per field), and the consumer reads each field at two
# instantiations (`twice` at Int and String, `pair` at Int and String). The
# printed line's four quarters are those four uses, so a checker that shared one
# instantiation per field would red the second read with the rank-1 wall.
#
# The two refusals are the two ways to write the example wrong: a field that is
# not as polymorphic as its signature promises (`a2b_modrec_rigid` — the check
# is a CHECK, the same class as `a2b_fieldrigid`), and a module signature
# spelled as a bare polytype instead of a record (`a2b_modrec_alias` — the top
# of a synonym is still refused by name, the same rule as `a2b_aliastop`).
#
# The positive registers NO compile group (the rank-2 shape), so the corpus
# baseline's artifact set stays 170 and byte-identity keeps proving no live
# program moved.
A2BEX="$ROOT/examples/research/a2b-records"
add_check natrun a2b_modrec main "$(read_expected a2b_modrec)" "" "" "$A2BEX/Records.elm" "" a2b_modrec "$A2BEX/Records.elm"
add_check natreject a2b_modrec_rigid "" 'cannot unify number with a' "" "" "$A2BEX/RefuseRigid.elm" "" elmerr
add_check natreject a2b_modrec_alias "" "$A2B_POSITION_MSG" "" "" "$A2BEX/RefuseAlias.elm" "" elmerr

# --- A3f U1: THE PACKAGE / FUNCTOR SEAT (`{ m : S }`, S a record of binders) ---
#
# A2b legalized a nested `type` binder at a record FIELD, an arrow RESULT and a
# `let` annotation, and added the CHECK at each. The functor shape composes
# them: `{ m : S } -> t`, where S is a record whose FIELDS are polytyped, so the
# field's type CONTAINS a binder without BEING one. `checkRecordAgainst`
# dispatched on `isForall`, so such a field was inferred and its literal died in
# the unifier (`a polymorphic type may not be unified` — MEASURED on main
# @860ebf5 for a3f_pkg_inline and a3f_pkg_result, the two RED-FIRST rows). U1
# dispatches on `containsForall` and CHECKS the field's value against the field
# type, so the literal re-enters the record seat one level down and each nested
# binder meets A2b U2's `checkFieldAgainst` (skolemise → check → escape against
# the IMMEDIATE enclosing record type → unmark). Unify.elm is untouched: the fix
# routes around the unifier at check seats only.
#
# FIVE POSITIVES, one per route into the shape: the package as a NAMED value
# (`a3f_pkg_named`, green on main — pinned), written INLINE at the application
# (`a3f_pkg_inline`, RED-FIRST), built as a clause RESULT (`a3f_pkg_result`,
# RED-FIRST), passed as a HIGHER-ORDER argument (`a3f_pkg_hof`), and taken as the
# DOMAIN itself (`a3f_pkg_direct` — A2b U2's one-level seat, the contrast).
#
# THREE NEGATIVES: a package field may not ESCAPE as the functor's result
# (`a3f_pkg_escape` — the sound direction, stays red), the inline package is a
# CHECK and not an inference (`a3f_pkg_rigid` — `cannot unify number with a`,
# where the pre-fix path refused the same program as a PolyUnify), and the
# checked path keeps the record's SHAPE (`a3f_pkg_shape` — `missing field
# extra`, the same refusal the infer-then-unify path gave).
#
# NO row registers a compile group (the rank-2 shape), so the corpus baseline's
# artifact set stays 170 and byte-identity keeps proving no live program moved.
add_check natrun a3f_pkg_named main "$(read_expected a3f_pkg_named)" "" "" "$FIX/a3f_pkg_named.elm" "" a3f_pkg_named "$FIX/a3f_pkg_named.elm"
add_check natrun a3f_pkg_inline main "$(read_expected a3f_pkg_inline)" "" "" "$FIX/a3f_pkg_inline.elm" "" a3f_pkg_inline "$FIX/a3f_pkg_inline.elm"
add_check natrun a3f_pkg_result main "$(read_expected a3f_pkg_result)" "" "" "$FIX/a3f_pkg_result.elm" "" a3f_pkg_result "$FIX/a3f_pkg_result.elm"
add_check natrun a3f_pkg_hof main "$(read_expected a3f_pkg_hof)" "" "" "$FIX/a3f_pkg_hof.elm" "" a3f_pkg_hof "$FIX/a3f_pkg_hof.elm"
add_check natrun a3f_pkg_direct main "$(read_expected a3f_pkg_direct)" "" "" "$FIX/a3f_pkg_direct.elm" "" a3f_pkg_direct "$FIX/a3f_pkg_direct.elm"
elmerr a3f_pkg_escape 'type variable a is rigid (from the signature) and cannot be unified with a -> a'
elmerr a3f_pkg_rigid 'cannot unify number with a'
elmerr a3f_pkg_shape 'missing field extra'

# --- A3f U3: THE RECORD-UPDATE SEAT ---
#
# `Infer.polyFieldOf` (the update seat's peek at the BASE record's field)
# dispatched on `isForall`, so `{ p | m = { twice = ... } }` — a PACKAGE literal
# written into a field whose type CONTAINS a binder without BEING one — was not
# recognised, the value was inferred and the unifier refused it by name
# (`a polymorphic type may not be unified` — MEASURED on main @351c9cc for
# examples/research/a3f-functors/RefuseUpdate.elm and for a3f_upd_inline, the
# RED-FIRST row). U3 dispatches on `containsForall` and CHECKS the value against
# the field type: the literal re-enters `checkRecordAgainst` one level down, so
# each nested binder meets A2b U2's `checkFieldAgainst` (skolemise → check →
# escape against the IMMEDIATE enclosing record type → unmark). Unify.elm is
# untouched — the fix routes around the unifier at check seats only, exactly as
# U1 did at the record-LITERAL seat.
#
# THE POSITIVE uses `twice` at TWO instantiations (Int and String), so a seat
# that shared one instantiation per field would red the second read. THE
# NEGATIVE is the discriminator that separates "the check ran" from "the
# unifier happened to refuse": the pre-fix path refused the same program as a
# PolyUnify, the checked path refuses it as `cannot unify number with a` (the
# binder is skolemised before the lambda is checked).
#
# Neither row registers a compile group, so the corpus baseline's artifact set
# stays 170.
add_check natrun a3f_upd_inline main "$(read_expected a3f_upd_inline)" "" "" "$FIX/a3f_upd_inline.elm" "" a3f_upd_inline "$FIX/a3f_upd_inline.elm"
elmerr a3f_upd_rigid 'cannot unify number with a'

# --- A3f U2: THE EXAMPLE (`examples/research/a3f-functors/`) ---
#
# The keystone shape the A3f seat exists for, as a program rather than a
# fixture: `examples/research/a3f-functors/Functors.elm` is a signature alias
# `S` (a record of polytyped fields), an `impl : S` checked field by field, and
# a FUNCTOR `mk : { m : S } -> String` applied THREE ways — to the named package
# (`{ m = impl }`), to an INLINE package literal (the route U1's dispatch adds),
# and passed as a higher-order argument (`run : ({ m : S } -> String) -> String`).
# The printed line is the same value from all three, so a seat that accepted one
# route and monomorphised another cannot produce it: each read of `twice`/`pair`
# instantiates that field's binder independently (Int and String halves).
#
# The two refusals beside it are the boundaries a reader hits first, both
# measured and quoted in the example's README: `RefuseCapitalM.elm` — WBY's
# capitalised `{ M : S }` is a PARSE refusal (record fields are lowercase-only),
# so the surface is the ordinary record spelling; `RefuseUpdate.elm` — since U3
# the package-valued UPDATE is a CHECK, and what still refuses at that seat is a
# value that only works at one instantiation (the `a3f_upd_rigid` class, ledger
# #844). Neither example file carries its own row: the first refuses before the
# checker, the second is pinned by the fixture row above it.
#
# Like the a3f_* block above, this row registers NO compile group, so the corpus
# baseline's artifact set stays 170 and byte-identity keeps proving no live
# program moved.
A3FEX="$ROOT/examples/research/a3f-functors"
add_check natrun a3f_example main "$(read_expected a3f_example)" "" "" "$A3FEX/Functors.elm" "" a3f_example "$A3FEX/Functors.elm"

# --- RANK-2 U3: THE EXAMPLES (the trout handler + the flagship's rank-2 positive) ---
#
# The two NATIVE rows pin the two programs the paper cites, and the third row
# pins the discipline rank-2 must not disturb.
#
# `rank2_handler` is examples/research/rank2-handler/Handler.elm: a trout-shaped
# handler — a `Desc a` route grammar, a small `Alt r` GADT of alternatives, and
# `apply : (type a. Desc a -> String) -> List (Alt String) -> String` — whose
# callee uses its polymorphic argument at `Desc Int` (the `IntAlt` branch) and
# at `Desc String` (the `StrAlt` branch).  Both halves of the printed line are
# therefore differently-typed payloads, which is the claim a rank-1 signature
# cannot make (P5's `cannot unify Int with String`).  The row is red if either
# instantiation collapses, if the payload evaluator's index disagrees with the
# renderer's, or if the alternative ordering moves.
#
# `rank2_flagship` is examples/research/staged-interp/StagedRank2.elm: the
# flagship's OWN positive — `StagedTypedGen.compile` passed as a rank-2
# argument and used at four `Expr env a` instantiations (`{} Int` twice from
# p1/p2, `{} Bool` from pb, the open row `{ x : Int } Int` from p3 through a
# label binder).  P8's wall was the SPELLING; this row is the program, and it
# compiles out of the same sources the other typed-staging rows build
# (`stagedtypedoracle`'s list plus this module), registering NO compile group.
#
# `rank2_openbinder_neg` is the one-way door unchanged by rank-2: the open p3
# fragment has no binder, so `render` sees `Code { x : Int } Int` and refuses by
# the named rule (the same claim `stagedtypedopen` pins through the hook, here
# at plain compile).
#
# All three register NO compile group (the `labelenvget` shape: they own their
# compile/build), so the corpus baseline's artifact set stays at 167 and the
# byte-identity check keeps proving that no existing program's emit moved.
R2H="$ROOT/examples/research/rank2-handler"

add_check natrun rank2_handler main "$(read_expected rank2_handler)" "" "" "$R2H/Handler.elm" "" rank2_handler "$R2H/Handler.elm"
add_check natrun rank2_flagship main "$(read_expected rank2_flagship)" "" "" "$SI/StagedRank2.elm" "" rank2_flagship \
  "$CDIR/core-libs/Staging.elm $SI/StagedDsl.elm $SI/StagedPrograms.elm $SI/StagedTypedGen.elm $SI/StagedRank2.elm"
elmerr rank2_openbinder_neg 'open code cannot be rendered: bind x first'

# --- RANK-2 RENDER-NAME FIX: the builtin door is RESOLUTION-based ---
#
# `rank2_render_name` is the same rank-2 shape as the two rows above, with the
# one name the checker used to special-case: the parameter IS called `render`,
# it is used at two `Desc` instantiations and passed along on the recursion.
# On main @ 71f2f36 this file was refused verbatim (`err type error at 55:9:
# apply non-function` / `cannot apply (type a. Rank2RenderName.Desc a ->
# String) to an argument`) because `isRenderRef` matched the SURFACE name and
# routed it to `applyTypesPlain`, which has no `TForall` head arm.  The check
# now asks RESOLUTION (a local or top-level `render` is an ordinary variable),
# so the parameter takes `applyTypes` and the program runs natively.
#
# The other half is the two `elmerr` rows above and in the typed-quote block:
# the BUILTIN `render`'s open-code refusal must stay red — a routing that let
# open code through would silence `stagedtypedopen` too.  This row registers NO
# compile group (the `labelenvget` shape: it owns its compile), so the corpus
# baseline's artifact set stays at 167.
add_check natrun rank2_render_name main "$(read_expected rank2_render_name)" "" "" "$FIX/rank2_render_name.elm" "" rank2_render_name "$FIX/rank2_render_name.elm"

# --- F0 (rank-2 U0): LET-GENERALIZATION MUST NOT LAUNDER A BOUND VARIABLE ---
#
# The avoid-set let-generalization filters by was the SCOPE's free variables
# only, read from each in-scope scheme body UN-ZONKED — so a lambda-bound
# parameter's `monoScheme (TVar v)` named `v` while the `let` body named `v`'s
# substitution image, and the image was quantified.  A `type a.` variable was
# worse: the avoid-set never consulted the unifier's rigid set at all, so a
# RIGID variable was quantified too.  Both shapes COMPILED on main and ran the
# ill-typed program natively (`"7|7"`, `[cons "7" . false]`).
#
# Both rows register NO compile group (the `labelenvget` shape: they own their
# compile), so the corpus baseline's artifact set stays at 167.
intreject letgen_rigid_launder 'cannot unify number with a'
intreject letgen_alias_launder 'cannot unify Int with String'

# --- H4: THE COMPILE-TIME STAGING HOOK (`--stage`) ---
#
# The three-part oracle, one row each, plus the fail-ability pair.  `stagehook`
# is the BEHAVIOUR (one invocation: generator -> text -> module -> compile ->
# run), `stagehooktwin` compiles the hand-written twin so the generated text is
# proven to be real source with the same value, `stagetext` pins the hook's
# written module BYTE-IDENTICAL to that twin, `stagedet` pins determinism across
# two runs, and the two `stagerefuse` rows pin the loud refusals (text that does
# not typecheck, text that is not a module).
stagehook     stagehook_main "$(read_expected stagehook.main)"
stagehooktwin stagehook_main stagehookspec main "$(read_expected stagehook.main)"
stagetext     stagehook_main stagehookspec
stagedet      stagehook_main stagehookspec
# The re-check IS the discipline: this generator's text says `broken : Int` and
# then answers a String, so the build must fail with the CHECKER'S OWN WORDS —
# at a position in the GENERATED text, not a crash and not a silent skip.
stagerefuse   stagehook_bad 'type error at 4:1: cannot unify String with Int'
# Text that is not a module has no name to be written under and none for the
# checker to resolve, so the driver refuses it by name instead of guessing one.
stagerefuse   stagehook_nomod 'declares no `module <Name>` header'
# M1 U3: the reporting channel's stage lane. The stage-2 program's hole closes,
# so the driver must write BOTH artifacts, byte-identical to the pinned
# expected files.
stagetypes    m1_stage m1_stage

# --- L1: THE STAGED-INTERPRETER DEMO ---
#
# The three-part oracle over ONE static corpus.  `stagedinterp` is the staged
# path end to end (generator -> residual text -> re-parsed and re-typechecked
# module -> compiled together with a program that knows no DSL), and
# `stagedinterptwin` is the generic interpreter over the SAME values; both are
# required to answer the SAME pinned line, which is the corpus byte-equality
# (A).  `stagedinterpdet` is determinism (C).  The economic half (B) is not a
# pass/fail property — tools/osier-staged-interp.sh prints the .ssa sizes and
# the timed comparison, so the paper cites a re-measurable command.
stagedinterp     stagedinterp_main "$(read_expected stagedinterp.main)"
stagedinterptwin stagedinterp_main "$(read_expected stagedinterp.main)"
stagedinterpdet  stagedinterp_main StagedEmit
# THE ROW-STORY ROW (D): the residual TEXT itself, pinned byte for byte.  The
# corpus line above proves the two paths agree on VALUES; this row proves the
# staged side's variable names are the row labels (`answer5 x y = (x + y)`),
# which is the claim a value comparison cannot see.
stagedinterptext stagedinterp_main StagedEmit stagedinterp.module

# THE TYPED PATH (L1c, whole-flagship since L1d U3): the same flagship through
# `.[ e ].`/`Code ctx τ`.  The values row is the raw route's FULL line; the text
# row pins the typed (lambda-shaped) residual itself; the determinism row pins
# two runs' bytes; the oracle row compares the two routes' text byte for byte
# modulo the binder's lambda; the open row pins the no-binder refusal.
stagedtyped         stagedtyped_main "$(read_expected stagedtyped.main)"
stagedtypedtext     stagedtyped_main StagedTypedEmit stagedtyped.module
stagedtypeddet      stagedtyped_main StagedTypedEmit
stagedtypedoracle   stagedtyped_oracle "$(read_expected stagedtyped.oracle)"
stagedtypedopen     stagedtyped_open "code cannot be rendered: bind x first"

# --- LINKS VIA STAGING U1 (I5): the Links record as STAGED TEXT ---
#
# The generator (`LinksGen.emit`) runs on stage 1 over the route list and the
# hook writes its text as a module; stage 2 compiles the consumer against that
# module, which the compiler re-parsed and re-typechecked first.
#
# `links_main` is the END TO END row: the generated record consumed at a
# literal-label site (`getField (Label "user") links 42` -> `/user/42`) beside
# the rank-2 handler (`apply show alts`, used at `Desc Int` and `Desc String`).
# `links_emit_text` pins the module the hook WROTE, byte for byte, so the field
# names and the residual lambdas are pinned and not just the value.
# `links_det` pins determinism: two runs, two staging dirs, the same bytes (the
# generator is a pure function of the route-list value — no clock, no env, no
# file read).  `links_oracle` is the BEHAVIOURAL ORACLE: one native binary
# comparing every generated field against the hand-written twin record and
# against the generic `link` builder over the same grammar, exact String per
# field (`user=ok:search=ok:link=ok`), so a dropped segment or a reordered field
# cannot pass as "plausible".
linkstab links_main      "$LS/LinksMain.elm"   "$(read_expected links.main)"   ""
linkstab links_emit_text "$LS/LinksMain.elm"   main "text LinksEmit links_emit.module"
linkstab links_det       "$LS/LinksMain.elm"   main "det LinksEmit"
linkstab links_oracle    "$LS/LinksOracle.elm" "$(read_expected links.oracle)" ""

# THE NEGATIVES.  `links_mismatch` is the licence's own test (the plan's §7-v):
# the SAME field-builder with the `IntAlt` name spelled `userz` must FAIL THE
# BUILD at stage 2 (`missing field user`), which is what makes "stage 2 is the
# field-name licence" a measured claim instead of a comment.  `links_notlist`
# pins that the generator admits a route list and nothing else (the ORDINARY
# checker refuses a list of numbers at stage 1).  `links_openrender` and
# `links_rigid` are the two staging walls the example is shaped around: open
# code cannot be rendered (a field body reaches the residual only inside its
# binder) and a generic walk cannot consume its payload (hence per-branch
# helpers at concrete indices).
#
# `links_dup` is the licence's THIRD door and the reason ledger #550 was open:
# two routes with the SAME label generate a record with two fields of that name,
# and stage 2 used to accept it (the first field answered for both routes).  The
# refusal is the checker's duplicate-field one — the same message plain source
# gets — so this row is what makes the staging path's field-name licence hold for
# a DUPLICATE and not only for an absent name.  MEASURED refusal, with the
# generated module's source and the row's expected text, in
# expected/links_dup.txt (the payload is `err type error at 4:74: …`).
linkstab     links_mismatch "$FIX/links_mismatch.elm" "" "refuse missing field user"
linkstab     links_notlist  "$FIX/links_notlist.elm"  "" "refuse cannot unify number with"
linkstab     links_dup      "$FIX/links_dup.elm"      "" 'refuse a record field label must be defined once: `user` is defined twice'
stagereject  links_openrender 'open code cannot be rendered: bind n first'
stagereject  links_rigid      'type variable a is rigid (from the signature) and cannot be unified with String'

# --- ROUTERGEN U1 (M2): the route list as a value, the handlers' holes as the
# checker's report ---
#
# `router_app` is the POSITIVE baseline: `Routes.elm` + `App.elm` compile and
# run with no generated code and no staging, so the handlers and the DSL are
# proven good before any generator reads them (`user 42|index|2` — the handler
# on a literal record, the static route's handler, and the route list's length).
# `router_types` is inv 1 of the two-invocation driver U2 will run: with
# OSIER_TYPES_OUT=1 the group's closed annotation holes are written BOTH as
# `<out>.ssa.types.json` and as `$OSIER_STAGE_DIR/M1Types.elm`, and both are
# pinned byte for byte — the report the generator will parse, with exactly one
# producer (M1's `HoleReport`).  The pinned record is `{id:Int}`: the hole, not
# the scheme, and only the fields the body demanded.
routerstab router_app   "$(read_expected router_app)"   app
routerstab router_types router_types                    types

# --- ROUTERGEN U2 (M2): the generated dispatch, end to end and byte-pinned ---
#
# `router_main` is the END-TO-END row of the two-invocation driver: invocation 1
# writes the report (`$name.s1/M1Types.elm`), invocation 2 runs `RouterGen.emit`
# over it with the flag OFF and stage 2 compiles the generated module WITH
# Routes.elm + App.elm + RouterMain.elm — so the re-parse and re-typecheck of
# the generated text is part of the row, not a comment about it.  The line it
# prints is the dispatch's whole contract: the param'd route
# (`user 42`), the miss (`404`) and the generated table read at a LITERAL label
# (`getField (Label "user") table "42"`, the same `user 42`).
#
# `router_emit_text` pins the module the hook WROTE, byte for byte: the case
# arms, the record construction, the table and its annotation, and the two
# hand-rolled helpers.  A generator whose text is merely plausible reds here.
#
# Both rows drive the SAME two invocations; neither registers a compile group.
routerstab router_main      "$(read_expected router_main)" main
routerstab router_emit_text main "text RouterEmit router_emit.module"


# --- ROUTERGEN U3 (M2): the oracle, determinism, and the three negatives ---
#
# `router_oracle` compiles the hand-written twin (`RouterOracle.elm`) in the SAME
# stage-2 group as the generated module and compares the two per path as exact
# Strings (`verdict got want`, the LinksOracle pattern): the generated dispatch,
# the generated table read at a literal label, the static route and the miss.  A
# generator that dropped a segment or rendered a param with the wrong conversion
# prints `diff:<got>/<want>` there even when each value alone is plausible.
#
# `router_det` runs invocation 2 TWICE (its own two stage dirs, one shared
# report) and requires the two RouterEmit.elm to be byte-identical: emit is a
# pure function of (routes, typesJson), and this is the measurement, not the
# argument.
#
# THE THREE NEGATIVES are ROUTE LISTS under tests/elm-fixtures whose module is
# `Routes` — the name RouterGen imports — paired with the example's App.elm, so
# each defect is in the DATA the generator reads rather than in a hand-written
# emit.  `router_mismatch` (a static route's handler spelled `handleUserz`)
# reaches stage 2 and is refused by `unknown name`; `router_duplabel` (two
# routes labelled `user`) reaches stage 2 and is refused by ledger #550's
# duplicate-field rule on the generated table; `router_badparam` (`Param "id"
# PStr` where the report says `Int`) is refused at STAGE 1 — the generator
# answers its own sentence, the text declares no `module` header, so the driver
# stops with its fixed message and NO generated module exists to compile.  That
# is why the two stage-2 rows and the stage-1 row are different modes: the
# pinned payloads are different doors, and `refuse1` also asserts the absence of
# `$name.s2/RouterEmit.elm`.
routerstab router_oracle   "$(read_expected router_oracle)" oracle
routerstab router_det      main "det RouterEmit"
routerstab router_mismatch main "refuse router_mismatch.elm unknown name: handleUserz"
routerstab router_badparam main "refuse1 router_badparam.elm cannot be written as a module"
routerstab router_duplabel main 'refuse router_duplabel.elm a record field label must be defined once: `user` is defined twice'


# --- THE EXPANSION STEP (handoff expand): Osier-only syntax -> plain Elm ---
#
# The seam that lets `src/` use the tree's own grammar while real elm still
# builds compiler.js.  Every row is an INPUT/EXPECTED text pair; the gate's
# oracle is the expanded text itself, and `noedits` pins byte identity for a
# module with no construct (the property that makes today's build unchanged).
expandrow letstar
expandrow argument
expandrow nesting
expandrow letplus
expandrow quotes
expandrow noedits

# --- HOLESYNTH U1/U2: THE SYNTHESIS HOLE, ITS SURFACE AND ITS SEARCH ---
#
# U1 (landed 743e703) made the bare `_` in expression position PARSE to a
# `HoleExpr` and refused it BY NAME at the checker's Hole arm
# (`a hole is not synthesized yet (holesynth U2)`), so no hole could reach the
# lowering. U2 implements the search, and this block is the handover: the U1
# refusal row MOVES (the same source now refuses for a different, named reason —
# `main = _` has no signature, so the hole's type is undetermined), and the
# positives and negatives below pin the search itself.
#
# NO ROW HERE REGISTERS A COMPILE GROUP (`holerow`/`elmerr`/`stagereject` own
# their compiles, like `labelenvget`/`letrow`), so the corpus baseline's batch
# artifact set stays at 167 BYTE-IDENTICAL groups — no pre-existing program
# spells `_` in expression position, because it was a parse error before U1.
#
# BEFORE (U1, measured on main 743e703) / AFTER (U2) per row: every fixture's
# own header records both, verbatim.

# holerow <name> <fn> <expected> [args...]
#
# THE SYNTHESIZED-HOLE ROW (holesynth U2): the fixture's `_` is filled by the
# checker's bounded search, so the row is an ordinary native value row — the
# compiled program's stdout is pinned against expected/<name>.txt exactly as
# `run` does. It registers NO compile group (see the block comment).
holerow() {
  local name="$1" fn="$2" exp="$3"; shift 3
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" holerow "$FIX/$name.elm"
}

# THE POSITIVES: each one's BEFORE is U1's refusal at the hole's own range; its
# AFTER is the value the synthesized term makes the NATIVE program print, so the
# row pins the TERM's meaning, not merely that the checker accepted it.
holerow hole_synth_adt    main "$(read_expected hole_synth_adt)"
holerow hole_synth_record main "$(read_expected hole_synth_record)"
holerow hole_synth_fun    main "$(read_expected hole_synth_fun)"
holerow hole_synth_deep   main "$(read_expected hole_synth_deep)"
holerow hole_synth_value  main "$(read_expected hole_synth_value)"

# THE U1 ROW, MOVED (the `main = _` half): with no signature there is no type to
# synthesize at, so the refusal is U2's named "not determined by its context"
# instead of U1's "not synthesized yet". A checker that answered a DEFAULT type
# here would accept the program and red the row.
elmerr hole_unchecked 'cannot synthesize a term for a hole whose type is not determined by its context'

# THE NEGATIVES, each a DIFFERENT named refusal (a reader must be able to tell
# them apart): nothing constrains the hole; the hole's type is a signature
# skolem (plan §7-ii); the search ran out of DEPTH (D=3) and says what it tried;
# the type has NO constructors at all (the candidate list is empty); the hole is
# inside a typed quote (parked in v1, plan §4).
elmerr hole_undetermined 'cannot synthesize a term for a hole whose type is not determined by its context'
elmerr hole_rigid        'cannot synthesize a term at the rigid type variable'
elmerr hole_toodeep      'cannot synthesize a term of type HoleToodeep.L1 after depth 3 - candidates tried: MkL1/1'
elmerr hole_never        'cannot synthesize a term of type Never after depth 3 - candidates tried: (none)'
# (stagereject: the quote needs `Staging` in the group for its desugar to
# resolve, exactly like every other typed-quote refusal row.)
stagereject hole_quote   'a synthesis hole inside a quote is not supported yet (holesynth U2)'

# --- M3 U1: THE HOLE MODEL HATCH — TWO-PHASE DRIVER, PARSE-BACK, RE-CHECK ---
#
# `OSIER_HOLE_MODEL=<path>` turns the hatch ON. When a hole's BOUNDED SEARCH
# refuses (and ONLY then — the shape refusals `hole_rigid`/`hole_undetermined`/
# `hole_quote` never consult a model, which is why they are ALSO pinned with the
# hatch ON below; `hole_never` is NOT one of them, because its `Never` is a
# concrete empty ADT, so `Synth.blockOf` answers Nothing, the search runs and
# refuses, and the model IS consulted — that is the `hole_never` row above), the
# checker records a REQUEST and the driver makes a SECOND
# invocation with the model's candidates supplied; each candidate is parsed back
# and run through the SAME re-check (`Type.Infer.recheckTerm`), and the first
# that types wins.
#
# U1's model is `tools/m3-stub.mjs` — a FIXED candidate table, no sampler, no
# weights (U2 swaps it behind the same `answer(requests, opts)` interface). So
# these rows pin the PLUMBING and nothing about a trained model: a fill that
# runs natively, a refusal that names the model's rejected proposals, a
# determinism row, and the hatch-on shape refusals.
#
# NO ROW HERE REGISTERS A COMPILE GROUP (`m3row`/`m3reject`/`m3det` own their
# compiles, like `holerow`/`elmerr`), so the corpus baseline's batch artifact
# set is unchanged and the corpus gate — which never sets the hatch — stays the
# OFF-path oracle.
M3_MODEL="$ROOT/tools/m3-stub.mjs"

# m3row <name> <fn> <expected>: the hatch-ON end-to-end row. Compiles the
# fixture with the model, then qbe + cc + run the .ssa THROUGH `run.js`'s own
# two-phase driver — so the second invocation and the candidate's re-check are
# part of the row, not a comment about it. Pins stdout exactly as `run` does.
m3row() {
  local name="$1" fn="$2" exp="$3"
  add_check m3run "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" m3row
}

# m3reject <name> <expected-substring>: the hatch-ON refusal row. The payload
# must be an `err ` and must contain <expected-substring> (for the extended
# refusal that is ` + model: <the candidate>`).
m3reject() {
  local name="$1" exp="$2"
  add_check m3reject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" m3reject
}

# m3det <name>: THE DETERMINISM ROW. The same fixture compiled TWICE with the
# hatch ON must produce a byte-identical .ssa — the request key, the candidate
# order and the re-check are all pure, so two runs cannot disagree.
m3det() {
  local name="$1"
  # fn rides in the CFN column: the two compiles need an ENTRY KEY like any
  # other compile (an empty one asks qbe for the global `Mod.`).
  add_check m3det "$name" "main" "" "" "" "$FIX/$name.elm" "" m3det
}

# THE FILL: `hole_toodeep`'s hole is FOUR constructors deep — past the search's
# D=3 bound, so the bounded search refuses it every time (the `elmerr` row
# above pins that with the hatch OFF). The stub answers its key with the
# five-deep term, the re-check accepts it, and the program runs: `0`. A driver
# that wrote phase 1's "err ..." beside phase 2 (plan §5-vi), a parse-back that
# rejected a valid application, or a re-check that disagreed with the search
# would each leave this row without a binary or with another value.
m3row hole_toodeep main "$(read_expected hole_toodeep)"

# THE EXTENDED REFUSAL: `m3_refuse`'s hole is the same depth-bound shape, and
# the stub answers it with `0` — an Int at an `L1` target. The re-check refuses
# it, and the diagnostic must LIST it: `+ model: 0`. A model candidate spliced
# without the re-check would compile this program (plan §5-i); one silently
# dropped would leave the pre-M3 text.
m3reject m3_refuse ' + model: 0'

# THE DETERMINISM ROW (plan §5-iv).
m3det hole_toodeep

# THE HATCH-ON SHAPE REFUSALS (plan §5-ii): the model is consulted ONLY from the
# bounded search's own refusal, so the shape refusals must answer EXACTLY what
# they answer with the hatch off — same payload, and NO `+ model:` extension
# (the stub has no entry for their keys, so even a wrongly-consulted model would
# answer nothing; what these rows pin is that the refusal text did not move).
m3reject hole_rigid        'cannot synthesize a term at the rigid type variable'
m3reject hole_undetermined 'cannot synthesize a term for a hole whose type is not determined by its context'

# --- M3 U2: THE REAL RUNNER — .m3bin LOADER, INT8 FORWARD, SEEDED TOP-K ---
#
# `tools/m3-runner.mjs` replaces U1's fixed table behind the SAME
# `answer(requests, opts)` interface, and `run.js` picks between them by the
# model path's EXTENSION: `.m3bin` is a weight file and only the runner can read
# one, so the rows above (which point at `tools/m3-stub.mjs`) are untouched and
# still pass unchanged.
#
# NO ROW HERE DEPENDS ON A TRAINED MODEL (plan R-i). The weights come from
# `m3-runner.mjs --init`, a DETERMINISTIC random-weight model: same `--params`
# and `--seed` give the same bytes, so the rows are reproducible without any
# artifact. What they pin is the LOADER (magic, header, sha256 of the blob), the
# FORWARD (int8 matmul, attention, MLP), the SEED and DETERMINISM. What they
# cannot pin is a FILL: an untrained model's candidate does not type, so every
# `.m3bin` row's artifact is the EXTENDED REFUSAL, and the accept path stays
# U1's (same driver, same re-check, a stub candidate). The result node says so.
#
# The model is 65,536 params (dim 32, 4 layers, 1 head, 64-byte context):
# generated in the row's own scratch, ~65 KiB, and a full forward — small enough
# that k=8 candidates × 16 tokens is milliseconds, so no row pays the 100M cost
# (that is `m3bench`, once, and it measures rather than samples).
M3_RUNNER="$ROOT/tools/m3-runner.mjs"

# m3_model <dir>: write the row's weight file and print its path. Deterministic
# (`--params 65536 --seed 7`), so two rows' models are the same bytes and a
# failure here is the runner's `--init`, not a fixture's.
m3_model() {
  node "$M3_RUNNER" --init "$1/m3-model.m3bin" --params 65536 --seed 7 >/dev/null || return 1
  printf '%s\n' "$1/m3-model.m3bin"
}

# m3rdet <name>: THE REAL RUNNER'S DETERMINISM ROW. The same fixture compiled
# twice with a `.m3bin` model, so the loader, the sha256 check, the forward, the
# seeded sampler, the parse-back and the re-check all run twice — and the two
# artifacts must share one sha256. Unlike `m3det` the artifact may be an `err `
# (an untrained model's candidate does not type): the claim is byte-identity,
# which is STRONGER here than U1's, because it covers the PRNG and the matmul.
m3rdet() {
  add_check m3rdet "$1" "main" "" "" "" "$FIX/$1.elm" "" m3rdet
}

# m3k <name>: K RESPECTED. The same refusal fixture compiled with
# OSIER_HOLE_K=3 and OSIER_HOLE_K=1: the extended refusal must list EXACTLY 3 and
# EXACTLY 1 proposal. The count is exact because the sampler's alphabet excludes
# `,` (`m3-runner.mjs`'s header: a proposal must not be able to forge the
# diagnostic's separator), so every `, ` in the tail IS a separator.
m3k() {
  add_check m3k "$1" "" "" "" "" "$FIX/$1.elm" "" m3k
}

# m3seed <name>: SEED RESPECTED. The same fixture compiled with
# OSIER_HOLE_SEED=0 and =1: the proposals must DIFFER and everything before them
# (the search's own refusal) must be identical — the seed moves the sample, not
# the search. Nothing is accepted either way (an untrained model), so "the same
# accepted term if the first types" is NOT what this row measures; the accept
# path is seed-independent by construction (the re-check types the term, the
# seed only orders the list) and U1's fill row is the accept path's witness.
m3seed() {
  add_check m3seed "$1" "" "" "" "" "$FIX/$1.elm" "" m3seed
}

# m3bad <name>: THE RUNNER-FAILURE FALLBACK (plan §5-vi) — U1's named gap, now
# reachable because the real runner CAN fail. The model path does not exist, so
# the runner throws: run.js must write the PHASE-1 refusal (the pre-M3 text, no
# ` + model:`), name the failure, and exit nonzero — never leave a half-filled
# artifact and never exit 0 on a model that never answered.
m3bad() {
  add_check m3bad "$1" "" "" "" "" "$FIX/$1.elm" "" m3bad
}

# m3bench: THE TIMING ROW (plan R-e). A ~100M-parameter int8 model is generated,
# loaded (magic + header + sha256 over 100 MB) and run for one forward pass, and
# the measurement is PRINTED into the gate's own log — a wall-clock threshold in
# a gate is flaky, so the row asserts that the load and the forward COMPLETE (and
# the bench line has the shape it claims), not how fast the machine is.
m3bench() {
  add_check m3bench "m3bench" "" "" "" "" "" "" m3bench
}

# THE REAL RUNNER'S ROWS. `hole_toodeep` and `m3_refuse` are the two fixtures
# whose holes reach the model seat (the bounded search refuses both — the
# `elmerr` rows above pin that with the hatch off).
m3rdet hole_toodeep
m3k m3_refuse
m3seed m3_refuse
m3bad m3_refuse
m3bench

# --- M1 U1/U2: THE ANNOTATION HOLE — ITS SURFACE, ITS CLOSE, ITS REFUSALS ---
#
# U1 (landed 2141157) made the bare `_` in a TYPE ANNOTATION PARSE (`HoleType`,
# one arm in both `typeAnnotationNoFn*` oneOf lists) and gave it a fresh type
# variable at `Env.convert`, and the unit's door refused EVERY hole by name.
# U2 CLOSES the hole at the clause tail (`Type.Infer.closeTypeHoles` ->
# `Type.Synthesize.closeRow`), rewrites the signature's scheme at SCC end
# (`applyClosedTypeHoles`) and reports the closed record through
# `CheckedUnit.inferredHoles`. This block is the handover: the door now covers
# only the positions with NO clause to close at, so the U1 row MOVES (same
# sentence, a DIFFERENT position — see m1_unchecked.elm's own header), and the
# positives/negatives below pin the close itself.
#
# NO ROW HERE REGISTERS A COMPILE GROUP (`holerow`/`elmerr` own their compiles,
# like `labelenvget`/`letrow`), so the corpus baseline's batch artifact set
# stays at 167 BYTE-IDENTICAL groups — no pre-existing program spells `_` in an
# annotation, because it was a parse error before U1.
#
# BEFORE (U1) / AFTER (U2) per row: every fixture's own header records both,
# verbatim.

# THE POSITIVES: each row is an ordinary native value row — the closed hole's
# TYPE is what makes the program run at all, and the printed value pins that
# the record's fields are the ones the body selected.
holerow m1_handler    main "$(read_expected m1_handler)"
holerow m1_multifield main "$(read_expected m1_multifield)"
holerow m1_nested     main "$(read_expected m1_nested)"

# THE NEGATIVES, each a DIFFERENT named refusal (a reader must be able to tell
# them apart): nothing determines the hole; the shape contains a skolem;
# the demands bound it to a non-record; two holes share a row; the demands
# CONFLICT (the ordinary unifier's words, no bespoke message); and the closed
# record NARROWS a caller (the owner-approved direction).
elmerr m1_undetermined 'an annotation hole `_` is not determined by its definition'"'"'s demands'
elmerr m1_rigid        'an annotation hole `_` cannot be closed over a shape containing a rigid type variable'
elmerr m1_nonrow       'an annotation hole `_` was constrained to a type that is not a record row'
elmerr m1_twohole      'two annotation holes `_` would share a row; the interaction is refused'
elmerr m1_conflicting  'cannot unify Int with String'
elmerr m1_extra_field  'missing field extra'

# THE U1 ROW, MOVED: a `_` in a position with NO clause to close at (here a
# type alias's body) is still refused by the unit's door with U1's sentence. A
# door that admitted every position would leak a free variable into the alias;
# a door that still refused SIGNATURE holes would red every `m1_*` positive.
elmerr m1_unchecked 'an annotation hole `_` is not closed yet (M1 U2)'

# THE DUPLICATE RECORD FIELD (ledger #550) — a plain negative row: `{ user = 1,
# user = 2 }` on its own, no staging involved, refused by the checker's
# record-literal fold by NAME (the staging twin is `links_dup` above). A row
# that accepted the program would pin the shadowing this unit closes; the
# expected text is `expected/dupfield.txt`.
elmerr dupfield 'a record field label must be defined once: `user` is defined twice'
# THE THIRD DOOR to the same duplicate (w254): the free extension `{ base | x
# <- 9 }` on a base that ALREADY carries `x`.  It used to compile and then die
# at run time in the word arm (`(Record.remove "x" r).x` -> "element base of a
# word that is neither a fixnum nor a heap object"), so this row is what makes
# the duplicate refuse at COMPILE time through every door the surface has
# (literal + pattern + insertion).  Overwriting stays legal: the update setter
# (`{ r | x = v }`) is the row that must not move — `insrec` pins it.  The
# expected text is `expected/dupinsert.txt`.
elmerr dupinsert 'a record field label must be defined once: `x` is defined twice'

# ============ THE w32 PRECONDITIONS: THE `unit` SEAT AND THE BOXED LITERAL ====
#
# js/wasm w32 P2.  Two defects the gate's w32 lane had, both SILENT at rc 0 (a
# wrong number, not a trap), so each gets a red-first row whose WRONG answer is
# recorded in its fixture header and whose native twin pins the RIGHT one in the
# same gate run — the js row's oracle is the pin, and the pin is what the native
# row re-verifies:
#
#   * `w32vunit` — the wasm emitter's RawWordLoad/RawWordStore arms ignored the
#     IR's `unit` (Mid.Ir: `UnitMachine` is the host word at every width,
#     `UnitValue` is `layout.wordBytes`: 4 at QBE_WORDWIDTH=32), so a `vload` in
#     a user `.mid` read 8 bytes at an 8-byte stride where the native lane reads
#     4 at 4.  MEASURED BEFORE THE FIX: js-w32 printed 0, both native widths 160.
#   * `w32biglit` — an Int literal in [2^28, 2^31) was emitted as
#     `$wasmEx.__box_int(n)`, whose w32 body is the IDENTITY of its argument, so
#     the raw integer circulated as a value word.  MEASURED BEFORE THE FIX:
#     js-w32 threw `TypeError: Cannot convert 300000000 to a BigInt`, the
#     jsfallback arm printed 37500000 (the fixnum decode), native 300000000.
#
# BOTH PINS ARE WIDTH-INVARIANT BY CONSTRUCTION, which is what lets the ordinary
# w64 native row be the twin: `w32vunit` reads a tuple body unit (one VALUE word
# per element at EACH width), and an Int literal is the same Int at either one.
# MEASURED on the w32 native lane too (cc -no-pie, which the emitter's own cc
# sites pass at w32): 160 for `w32vunit` — the same pin the w64 twin checks.
#
# `runmid` is `run`'s shape with the group's user `.mid` modules appended — the
# xmod rows' source list, but for a program expected to COMPILE.  Like
# `p0_bare_word` it registers NO compile group: the corpus baseline pins the QBE
# batch's artifact set, and a row's binary is built on demand from its own source
# list (PHASE 2.5) whenever `CNAT` is set, so the corpus stays byte-identical.
runmid() {
  skiprow "$1" && return 0
  local name="$1" fn="$2" exp="$3"; shift 3
  local srcs="$FIX/$name.elm" m
  for m in "$@"; do srcs="$srcs $FIX/$m"; done
  add_check natrun "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" runmid "$srcs"
}

runmid w32vunit main "$(read_expected w32vunit)" W32VUnitMid.mid
runmid w32biglit main "$(read_expected w32biglit)"

# --- W3 (js lane): the lifted helper's self-call is a LOOP ---
# `liftselfloop` pins the self-tail rewrite over the shape `Frontend.Lift`
# actually produces: captures threaded as LEADING params, so the call site is
# the curried `$app($app(go, [captures]), [own params])` and not a bare `GRef`.
# The native lane already flattens that spine (`Lower.spine`), so this is the
# NATIVE oracle for the js row beside it in the JSROWS list: the in-place blit
# net (`walk`), a sibling capture (`sibling`) and 50000 iterations with a
# capture (`deep`), which through `$app`/`$part` needs ~46 MiB of JS stack and
# dies on the artifact's own 8192 KiB pin.
#
# WHY A `runmid` ROW (and not a `run` row, as the plan's S1(1) spelled it): the
# row is registered for BOTH lanes, so it must be a no-arg `natrun` twin above
# the JSROWS block — and a `run` row would add a compile group to PHASE 2's
# batch, moving BOTH frozen baselines (the corpus `.ssa` sha256s and the midcval
# frame-contract baseline) for an artifact the native lane already covers.  A
# `runmid` row builds its binary on demand (PHASE 2.5), so the corpus stays at
# its 199 artifacts and the js arm compiles the fixture in its own batch.  Same
# shape, same reason, as the `wasm2string` row above.
runmid liftselfloop main "$(read_expected liftselfloop)"

# ============ THE 64-BIT SHIFT FAMILY (W8) ==================================
#
# `<< >> >>>` are WORD ops, so their operand is the whole 64-bit word and their
# count is the hardware's (modulo 64), not a 32-bit op's modulo 32.  Each row
# below shifts something the 32-bit lowering CANNOT carry — an operand at or
# above 2^32, or a count at or above 32 — and each one is RED FIRST: the wrong
# answer on the pre-lift compiler is recorded in its driver's header and in the
# `.mid`'s probe list (MEASURED: 0, 0, 0, 1), and the pins here are the answer
# after the lift (32768, 1, 8192, 3).  `>>` is the ARITHMETIC shift and `>>>`
# the zero-fill one, so `sh64sign` pins BOTH halves in one number.
#
# LIKE `w32vunit` THESE REGISTER NO COMPILE GROUP: the corpus baseline pins the
# QBE batch's artifact set, and a `runmid` row's binary is built on demand from
# its own source list (PHASE 2.5).  Every pin is < 2^20 on purpose — the same
# expected/<name>.txt is checked at QBE_WORDWIDTH=32 by the js/jsfallback arms
# (the pair lists below), where a printable value is a 4-byte fixnum.
runmid sh64shr main "$(read_expected sh64shr)" Shift64Mid.mid
runmid sh64cnt main "$(read_expected sh64cnt)" Shift64Mid.mid
runmid sh64shl main "$(read_expected sh64shl)" Shift64Mid.mid
runmid sh64sign main "$(read_expected sh64sign)" Shift64Mid.mid

# ============ THE CLOSURE PORT (js/wasm w32 P3) ==============================
#
# A closure that CROSSES the boundary and comes back: the lambdas are boxed by
# `__box_lambda` on their way into a wasm-built `Rt.cons`, and `List.head` reads
# one back out and the JS half applies it.  MEASURED BEFORE THE FIX: the js run
# died at `Rt.cons`'s argument 0 with `SyntaxError: Cannot convert function ...
# to a BigInt`; the native w64 twin (this row) printed 42 throughout, so the pin
# is the ordinary one and the js verdict is transitive through it.
run w32clos main "$(read_expected w32clos)"

# ============ THE DUAL STRING LAYERS AT THE BOX BOUNDARY (W5b) ==============
#
# Box kind STRING with NON-ASCII BYTES: "héllo" is 6 UTF-8 bytes and 5 code
# points, so ONE artifact pins both layers of the dual API — ByteString.length
# reads the cell's byte-length word (the byte copy __box_string makes),
# String.length walks code points — behind `isString`, the tag-1 string? test
# (Lower/Resolve.elm:602).  The pin is `"6:5"` (bytes:code points).
#
# WHY A `runmid` ROW AND NOT A `run` ROW: it is registered for BOTH lanes (it
# joins the JS arm's list below), and a jsrow must resolve against a no-arg
# `natrun` twin registered ABOVE it.  A `run` row would add a compile group to
# the corpus baseline's artifact set; a `runmid` row builds its binary on demand
# (PHASE 2.5) and the js arm compiles it in its own batch, so the corpus stays
# byte-identical.
#
# WHY IT IS REGISTERED AT ALL: W5b left the file orphaned — it pinned
# `String.length "héllo" == 6` (the byte model, which the code-point String
# surface answers 5 for) and no driver referenced it, so the stale pin could not
# go red.  It is re-pinned on both layers and wired here (F5 of
# handoff-dual-string-review).
runmid wasm2string main "$(read_expected wasm2string)"

# ============ THE STREAMREF SEAT (stdin/stdout as VALUES-TABLE NAMES) ======
#
# `stdin`/`stdout` are not prims: `Mid.FromAst` rewrites the names to
# `StreamRef`s, and BOTH backends lower a `StreamRef` the same way — the name as
# a symbol, then the runtime's `value` prim, which reads the values table
# `Rt.boot` installs (*stinput*/*stoutput*/*sterror*).  A stream is then
# consumed by ordinary fd prims (`read-byte`/`write-byte`/`open`/`close`), so
# THE SEAT NEEDS NO EFFECT LOOP and no `Platform.worker`: this fixture is a
# plain `main : Int`.
#
# THE JS HALF USED TO REFUSE IT BY NAME (`js: StreamRef (*stinput*) names the
# runtime's code-11 stream cell [fd, flags], which this half does not lower …`),
# and THAT REASON WAS WRONG on both halves: it said the value is only consumed
# through the effect loop (a plain main consumes one — MEASURED), and the values
# table it needs is built on this lane too, because `__boot` calls
# `Rt.boot(mknil)` (the js-argv unit).  What the seat actually needed was the
# `value` EDGE in the reach walk — without it the emitted boundary call names a
# seat the compile did not emit.
#
# THE FIXTURE: a file stream read in 4-byte chunks (hello.txt's 6 bytes = one
# full chunk + a two-byte tail, sum 542) plus one byte written to `stdout`
# through a StreamRef, so the pin is `S542` and the byte's POSITION proves the
# stream word resolved to fd 1.  MEASURED on the native w64 lane AND at
# `OSIER_BACKEND=js QBE_WORDWIDTH=32` before it was registered here.
#
# WHY `runmid`: the row has to be visible to the JS arm as a no-arg `natrun`
# twin registered above the JSROWS list, and a `run` row would add a compile
# group to the corpus baseline's artifact set (a `runmid` row builds on demand in
# PHASE 2.5 and the js arm compiles it in its own batch), so the corpus stays
# byte-identical.
runmid streamref main "$(read_expected streamref)"

# ==================== THE JS/WASM ARM'S ROWS (J4/J6) ====================
# THE WORD MODEL'S END-TO-END ROWS.  Each row below is a `name fn` PAIR, and
# every pair names a NO-ARG `natrun` row registered ABOVE: the pair's sources
# (the native twin's OWN source list), entry and expected value are INHERITED
# from that row, so the js arm can never drift from the native one — a fixture
# whose expected value moves moves both rows at once, and a pair whose natrun
# row disappears is a hard `exit 2` below.
#
# WHY PHASE 2b AND NOT A COMPILE PER ROW: the js artifacts are built in ONE
# second batch (`OSIER_BACKEND=js QBE_WORDWIDTH=32`), so the corpus is parsed,
# typechecked and lowered once for the whole set; the entry is baked in at
# compile time (`QBE_ENTRY`), so a `jsrun` row runs `node <artifact>` with NO
# argv, exactly the no-arg rows the sweep measures.  NO COMPILE GROUP IS
# REGISTERED IN THE QBE BATCH: the corpus baseline pins the QBE batch's artifact
# set at 167 groups, and the js artifacts come from their own manifest, built
# after ELM_GATE_MANIFEST_ONLY has already exited — so `tools/osier-corpus-ssa.sh`
# still measures exactly the QBE emission and nothing here moves a pinned .ssa.
#
# THE SET IS A MEASURED LIST, NEVER "EVERY NATIVE ROW" (the pre-V3 rule, kept):
# in the js backend a bundle starting `err ` makes the batch process exit 1
# before writing it (run.js: the js lowering refuses a group loudly rather than
# writing a broken .js), so a registered row that REFUSES at compile turns the
# whole batch red and hides every other row's verdict.  A row joins this list by
# being measured green (stdout == its pin, rc 0) at `QBE_WORDWIDTH=32`, never by
# being plausible — that is the sweep `tools/wasm/` owes as the list widens.
#
# WHAT IS NOT REGISTERED, BY NAME, so the frontier is readable here.  THREE
# CLASSES HAVE LEFT THIS LIST.  THE CLOSURE SEATS: `__box_lambda`/`__unbox_lambda`
# and the host-apply arm in both dispatchers landed (w32 P3), and the rows that
# crossing unblocks are registered above (`w32clos`, `dictbasic`, `setops`) —
# each one measured green at w32 at js AND through the wasm2js sidecar.  THE
# EFFECT HOST: the seven effect rows (asyncorder asyncpure dirunit fastexec
# nowunit statplus statunit) used to box their closures and die inside the wasm
# boot (`memory access out of bounds`, no `__host_call` reached); the EFFECT-HOST
# unit fixed that seat, and they are registered in the JSROWS list below, each
# measured green at js (stdout == its own expected/ pin).  THE LIFTED SELF-TAIL:
# `liftself`/`liftselfloop`, registered below after W3's spine flatten made the
# lifted helper's call a loop.  What is left:
#   * 2 more closure-crossing rows (hkt_functor_list hkt_functor_maybe) MEASURE
#     GREEN at js and jsfallback, but their `natrun` twins are registered BELOW
#     this block, so the resolution loop cannot see them: they join the set in the
#     unit that moves this block (or re-registers) — the sweep's business, not a
#     hand edit here;
#   * THE TWELVE `Platform.worker` ROWS (readfile taskattempt taskpure taskseq
#     execpipe execenv execglob execmal execsubchain execchain execbig
#     execnofile) — the LAST class off this list, and now FOUR OF THEM ARE IN
#     IT: `taskpure` (42), `taskseq` (6), `execenv` ("hello|1|/tmp") and
#     `taskattempt` ("boom") are registered above, each MEASURED at
#     `OSIER_BACKEND=js QBE_WORDWIDTH=32` (compile rc 0, `node <artifact>` from
#     $ROOT printing its own expected/ pin byte for byte, three runs each).  The
#     seat that unblocked them is the worker's DRIVER: `Rt.exec-plan` is SERVED
#     now (the exec-host unit), because W8f's process host already provided every
#     import its closure names — `fork` is intercepted into `__osier_spawn`, so
#     the child is real.  NOT A STREAM PROBLEM on any of the twelve: a plain
#     `main` consumes both streams (that is what `streamref` does).
#     THE OTHER EIGHT, each with the verdict the same measurement returned:
#       - execpipe execchain execsubchain execbig execnofile: COMPILE and then
#         REFUSE at the host's NAMED run-time seat — `wasm: the effect loop
#         reached a seat this emitter does not host yet (W8f): … [seat:
#         __osier_spawn]`, rc 1.  Their plans are a PIPELINE, a SUBshell or a
#         REDIRECT, which the synchronous prim runner forks with its own dup2
#         wiring; the exec seam hosts the single-command leaf only.  A refusal
#         row of their own is what this arm should grow when it grows a kind for
#         "refused BY NAME" (today it has `jsrun` = stdout must equal the pin,
#         so a compile-then-refuse fixture has nowhere to sit);
#       - execglob: RUNS TO COMPLETION and DIVERGES — the `.`/`..` dirents are
#         missing from every listing (`"…/?|."` where the native pin is
#         `"…/?|.,.."`), so the host's `readdir` seat is the gap, not exec;
#       - execmal: the malformed-plan HALT is lost — rc 1 with NOTHING on either
#         stream where the native lane prints `qbe-rt: qbe-rt: halt (a Mid prim
#         reached its halt arm)`.  Cause, MEASURED: the decode's halt arm is a
#         `rawcall rt_halt`, which the NATIVE lane retargets to `Rt.halt` (which
#         writes the sentence to fd 2 first) and the js host's seat answers
#         `process.exit(1)` with no write (a traced `fs.writeSync` sees no call
#         at all).  That is a HOST-SEAT gap reachable by every halt arm on this
#         lane (registry/literals/float too), NOT an exec-plan one — its own
#         unit's;
#       - readfile: BOTH STREAMS MATCH the native pin, but the pin is the 2>&1
#         COMBINATION (`runtime: cannot open file for read-file-as-string` on
#         stderr, then stdout) and this arm compares stdout only, so the row
#         cannot be registered without a kind that compares both.  Measured, not
#         guessed: stdout `"hello=[hello\n] missing=[] empty=[] big=70000/tail-ok"`,
#         stderr the one diagnostic line;
#   * the 3 int-literal refusals (arraybasic arraystress bitwise) — MEASURED and
#     NOT the i32 band any more: the fixture spells 4294967295, outside
#     [-2^31, 2^31), which the 4-byte word cannot represent at all;
#   * `fdstream`: compiles and runs at w32 and dies in the host's `write` seat
#     with `EBADF` (a stream word handed to `fs.writeSync` that is not an OS fd) —
#     a host-seat gap at ANY width.
# WIDENING IS A MEASUREMENT: re-run the sweep, register the rows it calls MATCH,
# and keep this paragraph true.
#
# THE TWO `lift*` ROWS (W3, todo #88) joined for a CODE PATH the canary does not
# reach: none of the rows above emits a `Frontend.Lift`-lifted local, and the
# lifted self-call is a curried spine the js emitter had to learn to flatten
# before it was a loop — `liftself` (one capture, a fold) and `liftselfloop`
# (three captures INCLUDING a sibling alias, an in-place-blit net, and 50000
# iterations that die by stack through `$app`) were measured green at
# `QBE_WORDWIDTH=32` before they were registered.
#
# THE SEVEN EFFECT ROWS (the EFFECT-HOST unit) joined in this dispatch: each was
# measured green at `OSIER_BACKEND=js QBE_WORDWIDTH=32` — compile rc 0, and
# `node <artifact>` printing its own `expected/<name>.txt` byte for byte — with
# the REPO ROOT as the working directory, because three of them address their
# inputs repo-relative (`dirunit`: `tests/elm-fixtures/input/dirlist`; `statunit`/
# `statplus`: `.../dirlist/alpha.txt`).  That is why the `jsrun` arm runs the
# artifact from `$ROOT` (the native arm's cwd), not from `$CDIR`.
JGOUT=(); JGSRC=(); JGENTRY=()
jngroup=0
JS_FIRST=-1

# jsrun_register <name> <fn> <natrun-idx>: register the row's js compile group
# (PHASE 2b) and its check.  $8 (COUT) carries the artifact path, which no other
# kind uses except ok/err/cmp.  JS_FIRST remembers the first registered row: the
# `jsrun` case arm runs the w32 boundary probe on it, once per gate run.
jsrun_register() {
  local name="$1" fn="$2" idx="$3"
  local out="$OUT/js/$name.$fn.js" before="$ncheck"
  JGOUT[$jngroup]="$out"
  JGSRC[$jngroup]="${CNAT[$idx]}"
  JGENTRY[$jngroup]="$(module_name "${CFIX[$idx]}").$fn"
  jngroup=$((jngroup+1))
  add_check jsrun "$name" "$fn" "${CEXP[$idx]}" "" "" "${CFIX[$idx]}" "$out" jsrun
  if [ "$JS_FIRST" -lt 0 ] && [ "$ncheck" -gt "$before" ]; then JS_FIRST="$before"; fi
}

while read -r n f; do
  [ -n "$n" ] || continue
  # THE ROW FILTER SELECTS ROWS, NOT LISTS.  `--only`/`--skip` decide which rows
  # are registered at all (`skiprow`), so a pair the filter excluded has no
  # natrun twin to resolve against BY DESIGN — skip it here, and keep the hard
  # `exit 2` below for an UNFILTERED run, where a missing twin means the list
  # went stale (the "re-derive it, do not widen it by hand" rule).
  sel "$n" || continue
  idx=-1
  for ((i=0;i<ncheck;i++)); do
    if [ "${CKIND[$i]}" = natrun ] && [ "${CNAME[$i]}" = "$n" ] && \
       [ "${CFN[$i]}" = "$f" ] && [ "${CARG[$i]}" = "" ]; then
      idx=$i; break
    fi
  done
  if [ "$idx" -lt 0 ]; then
    echo "error: the jsrun set names '$n $f', but no no-arg natrun row registers it" >&2
    echo "       (the set is a MEASURED sweep list: re-derive it, do not widen it by hand)" >&2
    exit 2
  fi
  jsrun_register "$n" "$f" "$idx"
done <<'JSROWS'
nested main
w32vunit main
w32biglit main
w32clos main
dictbasic main
setops main
sh64shr main
sh64cnt main
sh64shl main
sh64sign main
wasm2string main
liftself main
liftselfloop main
asyncorder main
asyncpure main
dirunit main
fastexec main
nowunit main
statplus main
statunit main
streamref main
taskpure main
taskseq main
execenv main
taskattempt main
JSROWS

# ============ THE WASM2JS FALLBACK'S ROW (U4b, a canary since 2026-12-06) ===
# The row below is a `name fn` PAIR.  It IS a `jsrun` row above and is resolved
# THROUGH that twin — same sources, entry, artifact and expected value, so the
# fallback arm can never drift from the js arm.  A pair with no twin resolves to
# tests/elm-fixtures/<name>.elm + expected/<name>.txt and registers a js group
# of its own; a pair that is neither is a hard `exit 2`, so a typo cannot
# silently shrink the arm.
#
# WHY ONE ROW (CANARY, owner decision, 2026-12-06): the fallback proves the
# EMITTER's no-WASM path, not each program's, so ten twins proved nothing beyond
# what one proves while costing 140.6 s of the js lane's 149.8 s (w667
# measured).  Widen only if a new `jsrun` row exercises a code path the canary
# does not (a new marshalling seat, a new host seat), and name which one in the
# commit that does it.
#
# WHY THE ROW REUSES THE js BATCH: a twin pair already compiles this exact
# artifact in PHASE 2b, so the canary costs the sidecar build and its run, not
# one extra corpus parse.  The tail of this block asserts the set IS this canary
# — no row missing, no row added — so neither a hand edit nor a widened jsrun
# list can move the arm silently.
JSFB_FIRST=-1

# jsfallback_register <name> <fn>: register the row's check.  The js compile
# group is registered only for a pair with no `jsrun` twin.
jsfallback_register() {
  local name="$1" fn="$2"
  local i twin=-1
  sel "$name" || return 0   # filtered out: its jsrun twin was skipped too
  for ((i=0;i<ncheck;i++)); do
    if [ "${CKIND[$i]}" = jsrun ] && [ "${CNAME[$i]}" = "$name" ] && \
       [ "${CFN[$i]}" = "$fn" ]; then
      twin=$i; break
    fi
  done
  if [ "$twin" -ge 0 ]; then
    add_check jsfallback "$name" "$fn" "${CEXP[$twin]}" "" "" \
              "${CFIX[$twin]}" "${COUT[$twin]}" jsfallback
  else
    local fx="$FIX/$name.elm" out="$OUT/js/$name.$fn.js"
    if [ ! -f "$fx" ] || [ ! -f "$FIX/expected/$name.txt" ]; then
      echo "error: the jsfallback canary names '$name $fn', but it is no jsrun row and $name has no fixture + expected/$name.txt pin" >&2
      echo "       (the set is ONE canary pair — nested main: re-derive it, do not widen it by hand)" >&2
      exit 2
    fi
    JGOUT[$jngroup]="$out"
    JGSRC[$jngroup]="$fx"
    JGENTRY[$jngroup]="$(module_name "$fx").$fn"
    jngroup=$((jngroup+1))
    add_check jsfallback "$name" "$fn" "$(read_expected "$name")" "" "" "$fx" "$out" jsfallback
  fi
  if [ "$JSFB_FIRST" -lt 0 ]; then JSFB_FIRST=$((ncheck-1)); fi
}

while read -r n f; do
  [ -n "$n" ] || continue
  jsfallback_register "$n" "$f"
done <<'JSFBROWS'
nested main
JSFBROWS

# THE SET IS EXACTLY THE CANARY.  CANARY (owner decision, 2026-12-06): the
# fallback proves the EMITTER's no-WASM path, not each program's; one row proves
# it.  The old mirror-the-jsrun-set invariant cost 140.6 s of the js lane for 9
# redundant rows (w667 measured).  Widen only if a new jsrun row exercises a
# code path the canary does not (a new marshalling seat, a new host seat).
# What is asserted here is therefore BOTH halves: `nested main` has its jsrun
# twin and its jsfallback row (so the survival check above is live, not
# vacuous), and NO other row joined the arm.  A filtered-out canary is not an
# error: the arm is then legitimately empty for that run.
have=0; jstwin=0; stray=""
for ((i=0;i<ncheck;i++)); do
  case "${CKIND[$i]}" in jsrun|jsfallback) ;; *) continue ;; esac
  if [ "${CNAME[$i]}" = nested ] && [ "${CFN[$i]}" = main ]; then
    if [ "${CKIND[$i]}" = jsfallback ]; then have=1; else jstwin=1; fi
  elif [ "${CKIND[$i]}" = jsfallback ]; then
    stray="${CNAME[$i]} ${CFN[$i]}"
  fi
done
if [ -n "$stray" ]; then
  echo "error: jsfallback row '$stray' is outside the canary set" >&2
  echo "       (the arm is ONE row: widen it only for a code path nested does not reach)" >&2
  exit 2
fi
if [ "$jstwin" -eq 1 ] && [ "$have" -eq 0 ]; then
  echo "error: jsrun row 'nested main' has no jsfallback row" >&2
  echo "       (the canary proves the emitter's no-WASM path: add the pair above)" >&2
  exit 2
fi
if [ "$have" -eq 1 ] && [ "$jstwin" -eq 0 ]; then
  echo "error: jsfallback row 'nested main' has no jsrun twin" >&2
  echo "       (the canary must resolve THROUGH the js arm: re-derive it, do not widen it by hand)" >&2
  exit 2
fi
# ==================== A3 U1: THE IMPLICIT-PARAMETER SURFACE ====================
#
# `given` is the modular-implicits marker (A3, one token, TWO seats): the
# instance-declaration prefix on a top-level declaration
# (`given showInt : Show Int` — recorded on `Function.isGiven`) and the
# implicit-parameter prefix inside a parenthesized type (`(given Decode a)` —
# `TypeAnnotation.Given`, the rank-2 `Bound`'s twin).  U1 is the SURFACE: both
# spellings parse, the AST records them, and the checker refuses every
# ANNOTATION constraint BY NAME at the unit's door — the instance table that
# resolves one is U2's, and a `Given` that `Env.convert` erased silently would
# typecheck at the explicit-dictionary reading and then change shape when U2
# inserts the argument at call sites.  The declaration MARKER is not refused:
# its declaration is also the ordinary definition it names.
#
# THE ROW THAT WAS PARKED HERE HAS FLIPPED (A3 P6/U4).  It used to be a gate
# `elmerr` pinning `a `given` constraint inside a polymorphic `type` binder is
# parked (A2b)` — the durable half of U1, because the other position refusals
# were U2's to move.  The parked seat is now IMPLEMENTED, so the row is the
# positive it was parked for: `a3_given_parked.elm` carries both binder seats
# (a signature-level `type f.` binder, whose constraint is DEFERRED to the
# instantiation site, and a nested binder whose body's arrow domains are
# dictionary positions again) and the native binary prints 15.  WHAT STAYS
# REFUSED: `a3_given_rank2` (a binder INSIDE the constraint's class argument)
# and `given_codec_parametric` (a constraint over a GADT index, rigid).  The
# positive row is registered with the OTHER `givenrow` positives below (it
# needs that helper) and registers NO compile group, so the registry count is
# unchanged: the elmerr is removed and the givenrow added.

# ======================= A3 U2: THE INSTANCE TABLE =======================
# U2 lands the table, the clause-level RESOLUTION and the three named
# refusals.  The rows below pin the resolution's OUTCOMES; the table itself
# (Env.instances, the scoped candidate list) and the stored choice are pinned
# in TestMain's `a3GivenU2Rows`, where the choice can be READ.
#
# WHY NO COMPILE GROUP (the `letrow` shape, and it matters here): the corpus
# baseline pins the gate's batch artifact set, and a `run` row would add an
# artifact — so the two POSITIVES build their own binaries on demand
# (`givenrow`) and the refusals own their compiles (`elmerr`/`givenreject`).
# The arithmetic from main's 598 registered checks (U1's parked row included)
# is 598 + 7 = 605.
givenrow() {
  local name="$1" fn="$2" exp="$3"; shift 3
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" givenrow "$FIX/$name.elm"
}

givenreject() {
  local name="$1" aux="$2" exp="$3"
  add_check givenreject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" givenreject "$FIX/$aux.elm $FIX/$name.elm"
}
# midrefuse <name> <expected> <elm> <src>...
#
# `givenreject`'s twin for a group whose extra sources are USER `.mid` files
# instead of an `.elm` module (the xmod rows, handoff-midc-xmod-types): the
# source list is the Osier driver plus its mid-c modules, classified by
# extension inside run.js — the same list `tools/qbe/qbe-mk.sh` hands it for a
# `run_mid` row. The payload must be an `err ` carrying <expected> (a LITERAL
# substring: the messages spell `*Mod.S`, so the case's quoted expansion is
# what makes the `*` a star).
#
# It registers NO compile group: a row whose compile is EXPECTED to fail must
# not add an artifact to the corpus baseline's set.
midrefuse() {
  local name="$1" exp="$2" elm="$3"; shift 3
  add_check midrefuse "$name" "" "$exp" "" "" "$elm" "" midrefuse "$elm $*"
}

# midrefuse32 <name> <expected> <elm> <src>... — the same row at
# `QBE_WORDWIDTH=32` (the width twin the xmod plan's F1w asks for: it must
# refuse at the SAME seat, because no declaration may carry a width).
midrefuse32() {
  local name="$1" exp="$2" elm="$3"; shift 3
  add_check midrefuse32 "$name" "" "$exp" "" "" "$elm" "" midrefuse32 "$elm $*"
}

# midrun <name> <expected-stdout> <elm> <src>... — the GREEN xmod rows: the
# group compiles, the binary runs `<Mod>.main` (the module scanned from the
# driver header) and stdout must equal <expected>, on the DEFAULT heap AND under
# the churn arm (QBE_HEAP_MB=16) where an unrooted reference reads stale instead
# of crashing (the F7c row's whole point).
#
# It registers NO compile group and builds its own binary: the shared PHASE 2.5
# pool builds every row with ONE environment, and `midrun32` has to hand qbe-mk
# `QBE_WORDWIDTH=32` — a per-row env the pool cannot express.
midrun() {
  local name="$1" exp="$2" elm="$3"; shift 3
  add_check midrun "$name" "main" "$exp" "" "" "$elm" "" midrun "$elm $*"
}

# midrun32 — the same group at `QBE_WORDWIDTH=32` (plan §B7 (i): the imported
# layout is width-INVARIANT, so the SAME value must come out; a declaration can
# carry no width-dependent form, so there is nothing to differ).
midrun32() {
  local name="$1" exp="$2" elm="$3"; shift 3
  add_check midrun32 "$name" "main" "$exp" "" "" "$elm" "" midrun32 "$elm $*"
}


givenrow a3_given_show   main "$(read_expected a3_given_show)"
givenrow a3_given_decode main "$(read_expected a3_given_decode)"
givenrow a3_given_here   main "$(read_expected a3_given_here)"

# A3 P6/U4: the PARKED seat, flipped (the U1 comment block above records what
# moved and what stays refused).  It is a positive here because `givenrow` is
# the helper for a run row that adds no compile group.
givenrow a3_given_parked main "$(read_expected a3_given_parked)"
givenreject a3_given_ambig a3_given_ambiglib 'ambiguous instance for A3GivenAmbiglib.Show a: A3GivenAmbig, A3GivenAmbiglib'
elmerr a3_given_none  'no instance for A3GivenNone.Decode a'
elmerr a3_given_wrong 'no instance for A3GivenWrong.Show Bool matches A3GivenWrong.showInt : A3GivenWrong.Show Int'
elmerr a3_given_rank2 'a `type` binder is allowed only in a function'"'"'s argument or result position, a record field, or a let annotation'

# ======================= A3 U4: THE EXAMPLES + THE WILDCARD PIN =============
# U4 adds NO compiler behaviour: the rows below pin what U2/U3 already do, in
# the two shapes the paper cites and in the one gap the U2 review found
# unpinned.  Every row registers NO compile group (the `givenrow`/`elmerr`
# shape), so the corpus baseline's artifact set stays at 170.
#
# (1) THE WILDCARD PIN (the U2 review's should-fix; plan §10-ii).  An instance
# reachable ONLY through `import X exposing (..)` is not a candidate: the
# scoped table is built from each import's EXPLICITLY bare-exposed names, and
# a wildcard/absent exposing list contributes none.  The refusal is the SOUND
# direction — a MISSING instance, never a silently chosen wrong one — and it
# was measured but unpinned, so a regression that let a wildcard populate the
# table (or that dropped the refusal) passed 605/605.  The row MOVES when the
# M3 wildcard-import limitation is lifted; the fixture says so.
#
# (2) THE TROUT-ALTERNATIVE EXAMPLE (examples/research/given-alternative/):
# the `Alt`-shaped class, one `given` instance, a PARAMETRIC consumer
# (`(given Alt a) -> List a -> a`) resolved to it and run natively.  It pins
# the class-shaped half of trout's Alternative; the HKT half is A5 (parked)
# and the SECOND-instance case is the documented ambiguity (measured in the
# example's README, not pinned here — an ambiguity row already exists).
#
# (3) THE I7 TIER-2 CODEC (examples/research/given-codec/): the dictionary the
# resolver passes IS the Tier-1 `Codec a` GADT value — two instances of one
# class coexisting because the constraints are CONCRETE, the resolver's
# insertion visible in the emitted `main`, and a decode/encode round trip that
# runs.  `given_codec_parametric` is the design's PARAMETRIC spelling, which
# the checker refuses because the GADT index is rigid; it is pinned as a
# boundary with teeth (the row goes RED the day the gap closes).
#
# The arithmetic from main's 605 registered checks is 605 + 4 = 609.
# P0_BARE's fail-closed value arm MOVED this row's message, and the move is
# recorded rather than papered over: under a wildcard import the class name is
# what the type table cannot resolve (TODOS 2026-11-24 (9) — `exposing (..)`
# does not populate the bare tables), so the converter SELF-QUALIFIES it to
# `A3GivenWildcard.Show`, which no arity table keys. The value arm used to admit
# that name ("no arity, no information") and the refusal arrived later as the
# missing instance; it is now fail-closed, so the same bind is refused first as
# a kind error. Still a REFUSAL, never a silently chosen instance — and the
# missing-instance path itself stays pinned by `a3_given_none` below. Lifting
# the wildcard-import limitation makes this row move back (the name would
# resolve and the instance refusal would win again).
givenreject a3_given_wildcard a3_given_wildcardlib 'cannot unify a with A3GivenWildcard.Show a'

GA="$ROOT/examples/research/given-alternative"
GC="$ROOT/examples/research/given-codec"

add_check natrun given_alt main "$(read_expected given_alt)" "" "" "$GA/GivenAlt.elm" "" given_alt "$GA/GivenAlt.elm"
add_check natrun given_codec main "$(read_expected given_codec)" "" "" "$GC/GivenCodec.elm" "" given_codec "$GC/GivenCodec.elm"
add_check natreject given_codec_parametric "" 'no instance for GivenCodecParametric.Codec a' "" "" "$GC/GivenCodecParametric.elm" "" elmerr

# ==================== A5 U2: KIND INFERENCE + THE UNIFIER ====================
#
# A5 U2 is the unit that OPENS the door A5 U1 closed. U1 made `f a` PARSE (a
# non-committing same-line peek), added `Type.TApp` + `Kind.KArrow`, gave
# `zonk` its reduction, and refused every lower-head application BY NAME. U2
# kinds the constructor variable (a syntactic PRESCAN — `VarId.kind` is
# immutable, so kinds cannot flow through the unifier), gives the unifier its
# two `TApp` rules, and keeps only the refusals v1 deliberately does not admit.
#
# RED-FIRST (MEASURED on the base, main @ 2a929e7 = A5 U1 landed, a compiler.js
# built from that tree): every POSITIVE below answers
#   err type error at <n>:<m>: a type constructor variable is applied to
#   arguments — higher-kinded types are checked from A5 U2; this unit only
#   parses them …
# and every NEGATIVE below, which on the base answers that same U1 sentence,
# answers ITS OWN named rule after U2. That flip is the unit's proof.
#
# The positives are `run` rows (a natrun builds the binary and diffs
# expected/<name>.txt), so each registers a compile group; the negatives are
# `elmerr` (natreject — it owns its compile and registers no group, so the
# corpus baseline's artifact set moves by exactly the five positives).
#
# `hkt_door` (U1) is RETIRED here, not re-pinned: its fixture became `hkt_id`.
#
# P8 (the KArrow pretty-printer) MOVED three of these expected texts, and
# nothing else: `Rep.pretty` now names a constructor variable from the
# CONSTRUCTOR series (`f`, `g`, …) instead of the value series, so
# `hkt_binder_rigid` says `type variable f is rigid …`, `hkt_partial_overapply`
# says `cannot unify f with …`, and `hkt_functor_ambig`'s class parameter
# renders `Functor f`. The refusals themselves are unchanged — only the
# letter the SAME rule prints (docs/hkt.md §8).
run hkt_id main "$(read_expected hkt_id)"
run hkt_wrap main "$(read_expected hkt_wrap)"
run hkt_param main "$(read_expected hkt_param)"
run hkt_flip main "$(read_expected hkt_flip)"
run hkt_alias main "$(read_expected hkt_alias)"

# THE NEGATIVES, each pinning ONE rule of `Env.firstHigherKinded` (or the
# unifier behind it) that v1 does not admit.
elmerr hkt_arity 'f is applied to 1 argument and to 2'
elmerr hkt_role 'type Bad gives f two kind roles: it is applied as a type constructor and used as a record tail'
elmerr hkt_typepos 'f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type'
elmerr hkt_domain 'a type constructor variable may not take a constructor variable as an argument'
# A4 U1 — THE BODY-KINDED BINDER. `hkt_binder` FLIPS: the refusal it used to
# pin `a type constructor variable cannot be bound by a nested `type` binder`
# is retired, and the same fixture shape now RUNS. The four negatives below pin
# the rules that still keep a binder's body sound, and `hkt_binder_arity2` pins
# that the binder's kind is the body's first arity, not a fixed `Type -> Type`.
run hkt_binder main "$(read_expected hkt_binder)"
elmerr hkt_binder_arity 'f is applied to 1 argument and to 2'
elmerr hkt_binder_typepos 'f is applied as a type constructor elsewhere in this annotation and cannot also be used as a type'
elmerr hkt_binder_rigid 'type variable f is rigid (from the signature) and cannot be unified with List'
elmerr hkt_binder_escape "the polymorphic binder's type variable escapes its position"
run hkt_binder_arity2 main "$(read_expected hkt_binder_arity2)"
elmerr hkt_wrongarg "Int is a type, not a type constructor: Wrapped's parameter f expects Type -> Type"
elmerr hkt_overapply 'f has kind Type -> Type but is applied to 2 arguments'
elmerr hkt_mismatch 'cannot unify Prelude.Maybe with List'

# ==================== A5 U3: THE GIVEN-FUNCTOR COMPOSITION ==================
#
# A5 U3 is the PROVE unit (plan §6 U3, "EXPECT ZERO src change"): HKT (U1's
# `TApp`, U2's kinds and unifier rules) composed with A3's `given` instances —
# a class over a TYPE CONSTRUCTOR, an instance, one parametric consumer, run.
# The unit wrote NO checker code: the A5 U2 worker measured the D6 program
# compiling and printing `1,2` on the U2 tree already (handoff-a5-u2-result
# F8), so these rows are NOT red-first. They are the pins that make a
# regression in the kind prescan, the TApp rules or the resolver LOUD, and the
# two rows at the end are the U2 review's missing pins (handoff-a5-u2-review,
# findings 1 and 2).
#
# The two positives are separate MODULES for a measured reason (plan §0 P19):
# resolution runs ONCE per callee clause against the scoped table, so two
# `Functor` instances in one module make the parametric consumer refuse
# (`hkt_functor_ambig`) — one instance per parametric consumer per module is
# v1's rule, and the pair pins both halves of it.
#
# The `run` rows register a compile group each, so the corpus baseline's
# artifact set gains three groups (list/maybe/peruse); the negatives are
# `elmerr` (natreject — they own their compile and register no group).
run hkt_functor_list main "$(read_expected hkt_functor_list)"
run hkt_functor_maybe main "$(read_expected hkt_functor_maybe)"
elmerr hkt_functor_wrongarity "Map has kind Type -> Type -> Type but Functor's parameter f expects Type -> Type"
elmerr hkt_functor_wrongtype 'cannot unify List Int with Prelude.Maybe number'
elmerr hkt_functor_ambig 'ambiguous instance for HktFunctorAmbig.Functor f: HktFunctorAmbig, HktFunctorAmbig'
run hkt_peruse main "$(read_expected hkt_peruse)"
elmerr hkt_noarity 'cannot unify number with List Int Int'

# --- P10: THE PARTIALLY APPLIED CONSTRUCTOR (the Const route) ---
#
# P10 admits a PARTIALLY APPLIED constructor (`Const a`, kind `Type -> Type`) at
# a constructor variable, which is what lets `view` be derived from `run`
# (`lens_view_const`, further down). The two negatives are the soundness bars
# the opening must keep: a SATURATED application (`List Int`) is still a value
# type at a `Type -> Type` parameter, and an OVER-APPLIED one
# (`Const Int String Int`) is still not a constructor, so a constructor
# variable is not bound to a prefix of it. Both were measured on the base (the
# arity and kind-mismatch messages quoted in the fixtures' headers); the arity
# the guard needs is `Env.ctorArities` -> `Unify.State.ctorArities`.
elmerr hkt_partial_saturated 'List is a type, not a type constructor: Functor'"'"'s parameter f expects Type -> Type'
elmerr hkt_partial_overapply 'cannot unify f with HktPartialOverapply.Const Int String'

# --- P0_BARE: a VALUE-type variable does not hold a partially applied CONSTRUCTOR ---
#
# The other side of P10's arity table: `kindAdmitsBinding`'s `KType` arm used to
# admit ANYTHING, so a `type f.` binder that nothing head-applies — kinded
# `Type`, since prescan clause (1) has no arity for it and clause (2) sees only
# a class parameter — bound `f := Const c` freely. A value type is a COMPLETE
# type, and a `TCon n args` is one exactly when `n` is SATURATED, so the arm now
# asks the same table the constructor arm asks. The fixture compiled on the base
# (the accept this unit closes); a name NEITHER table knows was initially left
# admitted there (no arity read as no information), and the row below closes
# that residual class — fail-closed, see P0_BARE_UNDECL. The table is the merged
# environment's arities UNIONED with `Builtins.typeConstructorArities`, so a
# builtin spelling (`List`, which no unit declares) is answered instead of
# falling into that fallback.
elmerr p0_bare 'cannot unify a with P0Bare.Const a'

# --- P0_BARE_BUILTIN: the builtin spelling of the same hole ---
#
# `List` has no declaring type, so `Env.ctorArities` (qualified result names)
# omits it and the "unknown name" fallback admitted a bare `List` at a
# value-type variable — the same partial application as `p0_bare`, through the
# table's key gap. Seeding the builtin arities (`Builtins.typeConstructorArities`,
# arity 1) closes it; a SATURATED `List c` is a complete type and stays a legal
# accept (`P0_BARE (j)` in TestMain pins that side).
elmerr p0_bare_builtin 'cannot unify a with List'

# --- P0_BARE_UNDECL: a name NOBODY declares — the residual class, closed ---
#
# The two rows above are answered by the arity TABLE; this one is the class
# the table cannot answer at all. A name no unit declares (`Foo`) has no
# constructor scheme, so `Env.ctorArities` cannot key it and the builtin table
# has no entry — before this row the value arm read "no arity" as "no
# information" (`Nothing -> True`) and admitted the bind, which is why the
# reviewer's `Foo` probe compiled on the previous arm. The arm is now
# fail-closed over an AUTHORITATIVE table (non-empty: the checker's seed),
# which is sound only because that seed also carries the builtin AND primitive
# spellings — `Int` is a `TCon` with arity 0 and an ordinary value bind must
# still answer. An empty table stays the historical "no table" reading.
elmerr p0_bare_undecl 'cannot unify a with P0BareUndecl.Foo'

# --- P0_BARE_JSARRAY: the reviewer's F2 falsifier ---
#
# `JsArray`/`Stream` are opaque VM types with no declaring unit, so
# `Builtins.typeConstructorArities` carries them (arity 1 / 0) alongside the
# primitives. The probe that motivated the entry is REFUSED — but note HOW: the
# converter self-qualifies an unresolvable spelling (`P0BareJsArray.JsArray`,
# `qualifyTypeName` has no JsArray special case), so the refusal arrives through
# the fail-closed fallback above rather than through the table row. The row is
# still the truthful data and answers the U1 seat (`Env.kindOfName` dequalifies
# before its lookup), which is why it is pinned rather than dropped.
elmerr p0_bare_jsarray 'cannot unify a with P0BareJsArray.JsArray'

# --- P0_BARE_WORD: the `.mid` `Word` opaque is a COMPLETE value type (ACCEPT) ---
#
# The reviewer's F2 (w592): the `.mid` export path emits a bare `TCon "Word" []`
# (`QbeModule.otyToElm`'s `OWord` arm) that NO arity table keyed, so the
# fail-closed fallback above refused a legal value bind — `a` bound to a
# complete, arity-0 type. The fix is ONE row, `( "Word", 0 )` in
# `Builtins.typeConstructorArities`, and this row is its positive pin: the
# bind must COMPILE, not refuse.
#
# WHY IT IS A `natrun` AND NOT `compile_clean`: a compile group would move the
# corpus baseline's artifact set (197 groups) for a type-level claim. This row
# registers NO group — its binary is built on demand — so the corpus stays
# byte-identical. WHY THE FIXTURE HOLDS THE BIND IN AN UNREACHED DEFINITION: the
# typechecker's acceptance is the claim; emitting a raw word in a VALUE position
# is a separate, correct refusal (`qbe: raw WORD node in a value position …`),
# and an unreached top-level defun is pruned before lowering (MEASURED: the same
# fixture with the bind at a reachable position typechecks and then refuses at
# emit). The row therefore proves the typecheck bind, and runs `main` = 0.
#
# RED-FIRST, MEASURED on the branch's own compiler.js with the `Word` row
# removed: `err type error at 43:13: cannot unify a with Word` — this exact
# fixture. The `.mid` (`P0BareWordMid.mid`, same directory) is what puts the
# bare `Word` in the scheme; a source-spelled `Word` self-qualifies instead.
add_check natrun p0_bare_word main "$(read_expected p0_bare_word)" "" "" "$FIX/p0_bare_word.elm" "" p0_bare_word "$FIX/p0_bare_word.elm"

# ========== CROSS-MODULE TYPE IMPORTS — P2 THE RESOLVER + P3 `OPtr` ========
#
# handoff-midc-xmod-types.  The FIXTURES live in tools/qbe/fixtures/ (with the
# other user `.mid` groups) and the plan §4 (D) enumerates them; THIS
# registration is the dev-loop oracle (`--only 'xmod-'`), and
# tools/qbe/qbe-check.sh carries the same rows in the runner where the 19
# `run_mid` rows live. Both point at ONE copy of each fixture, so they cannot
# disagree about what is measured.
#
# THE ROWS FLIPPED, one seat at a time, and each green row's VALUE is the
# evidence (measured on this unit's tree, not asserted): the resolver injects
# the exporter's declaration under the qualified name, so an importer's field
# reads, `sizeof`, casts and exported-signature calls work unchanged and the
# layout question never arises (the offsets ARE the exporter's, re-derived from
# its own declaration by the same functions).
#
#   xmod-use      34  F1  a foreign `*Shapes.Pt` binder + field reads
#   xmod-use-w32  34  F1w the SAME at QBE_WORDWIDTH=32 (§B7 i: width-invariant)
#   xmod-shadow   12  F2  two structs with ONE spelling (the S1a silent case:
#                         a bare-name injection would print 4, silently)
#   xmod-pass      3  F3  an exported defun whose signature spells `*Geo.Pt`
#                         (P3's `OPtr`, the de-qualification rule, a nominal call)
#   xmod-mutual    7  F6  the module CYCLE, resolved header-first; the importer
#                         body spells `Ma.A` and the injected decl's `*Mb.B`
#                         arrives as bare `*B` (the view-dependent rename)
#   xmod-valslocal 1  F7c THE §S4 DETECTOR: a LOCAL of an imported ROOTABLE
#                         struct with a `val` field, read after a churning
#                         allocation. It prints 1 only when the five tables that
#                         decide rooting see the EFFECTIVE decls — the row is
#                         run on the default heap AND at QBE_HEAP_MB=16.
#
# AND THE REFUSALS, each BY NAME (the message is the row — an `err` with any
# other fragment fails):
#   xmod-mismatch       no structural coercion across namespaces (S1/B1)
#   xmod-private        the privacy boundary: `does not export` (B2/S10)
#   xmod-mutual-byvalue the by-value cycle chain `contains itself BY VALUE` (S7)
#   xmod-union-param    J18 by the IMPORTED name, at the importer's local
#   xmod-union-local    J18 by the imported name (the unrootable set reads the
#                       effective decls)
#   xmod-dup            two modules exporting one name (S1c/R4)
#   xmod-unexp          the export closure at the OWNER (S8)
#   xmod-dotted         a dotted declaration name (S1b)
#   xmod-fptr           a signature naming ANOTHER module's type (S2/R10)
#   xmod-privsig        a signature naming its OWN private type (S2/R10)
#
# `midrefuse` is `givenreject`'s twin for a group whose extra sources are USER
# `.mid` files rather than an `.elm` module: qbe-mk/run.js classify by
# extension (the `run_mid` lanes' rule), so the source list is the driver plus
# its mids. It registers NO compile group — the corpus artifact set does not
# move for a row whose compile is EXPECTED to fail.
XMOD="$ROOT/tools/qbe/fixtures"
midrun   xmod-use      34 "$XMOD/xmod-use.elm" "$XMOD/xmod-shapes.mid" "$XMOD/xmod-use.mid"
midrun32 xmod-use-w32  34 "$XMOD/xmod-use.elm" "$XMOD/xmod-shapes.mid" "$XMOD/xmod-use.mid"
midrun   xmod-shadow   12 "$XMOD/xmod-shadow.elm" "$XMOD/xmod-base.mid" "$XMOD/xmod-shadow.mid"
midrun   xmod-pass      3 "$XMOD/xmod-pass.elm" "$XMOD/xmod-geo.mid" "$XMOD/xmod-pass.mid"
midrun   xmod-mutual    7 "$XMOD/xmod-mutual.elm" "$XMOD/xmod-ma.mid" "$XMOD/xmod-mb.mid"
midrun   xmod-valslocal 1 "$XMOD/xmod-valslocal.elm" "$XMOD/xmod-vals.mid" "$XMOD/xmod-valslocal.mid"
midrefuse xmod-mismatch "needs *LinkBase.Link, got *Link"            "$XMOD/xmod-mismatch.elm" "$XMOD/xmod-linkbase.mid" "$XMOD/xmod-mismatch.mid"
midrefuse xmod-private  "which module Priv does not"                 "$XMOD/xmod-snoop.elm" "$XMOD/xmod-priv.mid" "$XMOD/xmod-snoop.mid"
midrefuse xmod-mutual-byvalue "contains itself BY VALUE (A -> CycB.B -> A)" "$XMOD/xmod-mneg.elm" "$XMOD/xmod-cyc-a.mid" "$XMOD/xmod-cyc-b.mid"
midrefuse xmod-union-param "'U.Box b' — a struct local whose reference field sits in a union block" "$XMOD/xmod-uparam.elm" "$XMOD/xmod-u.mid" "$XMOD/xmod-uparam.mid"
midrefuse xmod-union-local "'U.Box b' — a struct local whose reference field sits in a union block" "$XMOD/xmod-ulocal.elm" "$XMOD/xmod-u.mid" "$XMOD/xmod-ulocal.mid"
midrefuse xmod-dup      "is exported by two modules"                 "$XMOD/xmod-dup.elm" "$XMOD/xmod-dup1.mid" "$XMOD/xmod-dup2.mid"
midrefuse xmod-unexp    "which module Unex does not export"          "$XMOD/xmod-unexp.elm" "$XMOD/xmod-unexp.mid"
midrefuse xmod-dotted   "is dotted"                                  "$XMOD/xmod-dotted.elm" "$XMOD/xmod-dotted.mid"
midrefuse xmod-fptr     "is not a type of module"                    "$XMOD/xmod-fptr.elm" "$XMOD/xmod-fptr.mid"
midrefuse xmod-privsig  "but module Privsig does"                    "$XMOD/xmod-privsig.elm" "$XMOD/xmod-privsig.mid"
# ---- THE RUNTIME AS AN EXPORTER (mid-c modules S2) ----
#
# The runtime is a MEMBER of the resolver's group, so `runtime.mid`'s header can
# claim a struct the way a user module does. It claims ONE (`export type
# Rt.Region`) and these three rows are that line's proof:
#   xmod-rt       741  the type USED — a `*Rt.Region` binder in a param-shaped
#                      defun, a field write and a field read through the
#                      RUNTIME's field order (magic 0, cursor word 3), plus
#                      `sizeof(Rt.Region)` from the same layout table. The
#                      number is the claim: no injected declaration means J11,
#                      a different field order prints a different value.
#   xmod-rt-w32   741  the same group at QBE_WORDWIDTH=32 (the layout is
#                      width-invariant: a declaration carries no width form).
#   xmod-rtpriv        the PRIVACY half — `Rt.FrameHdr` is declared and NOT
#                      exported, so the refusal is `which module Rt does not
#                      export` and NOT `no module 'Rt' is in this compile`
#                      (the message a pre-S2 compile produced; the difference is
#                      the row).
midrun   xmod-rt      741 "$XMOD/xmod-rt.elm" "$XMOD/xmod-rt.mid"
midrun32 xmod-rt-w32  741 "$XMOD/xmod-rt.elm" "$XMOD/xmod-rt.mid"
midrefuse xmod-rtpriv "which module Rt does not export" "$XMOD/xmod-rtpriv.elm" "$XMOD/xmod-rtpriv.mid"
# ---- THE LEFTOVERS THE MODULES ARC NAMED (mid-c modules S4b/S4c) ----
#
# S4b) THE ENUM-CONSTANT FORM `E.c`. The declaration and its table have existed
# since A1 ("no use site yet"); the expression form is the leftover. Three rows:
#   enumconst     1801  a LOCAL enum, `RootKind.big * 2 + RootKind.value`
#                       (900*2 + 1) — the entry's number by name.
#   xmod-enum      453  an IMPORTED enum (`export type Shapes.Kind`) read as
#                       `Shapes.Kind.big`: 400 + 3 + rank(green)=50. The two-dot
#                       chain is the importer's spelling, and the constant passed
#                       as an ARGUMENT proves it lowers as a word.
#   enum-noconst        the refusal: a constant the enum does not declare says
#                       `enum 'RootKind' has no constant 'pt'` — not the J5
#                       `unbound name 'RootKind'` a pre-S4b compile printed.
midrun   enumconst    1801 "$XMOD/enumconst.elm" "$XMOD/enumconst.mid"
midrun   xmod-enum     453 "$XMOD/xmod-enum.elm" "$XMOD/xmod-enum-shapes.mid" "$XMOD/xmod-enum-use.mid"
midrefuse enum-noconst "enum 'RootKind' has no constant 'pt'" "$XMOD/enum-noconst.elm" "$XMOD/enum-noconst.mid"
# S4c) THE RUNTIME'S EXTERNS ARE THE GROUP'S. `xmod-rtext` calls `rawcall
# sqrt(81.0)` WITHOUT declaring it: the declaration comes from runtime.mid's own
# `extern sqrt(x : f64) -> f64;` (injected into the user module's `decls`), so
# the site checks against the runtime's widths — an `f64` argument would refuse
# under any all-word table. The value 909 = 9 + 900.
midrun   xmod-rtext    909 "$XMOD/xmod-rtext.elm" "$XMOD/xmod-rtext.mid"

# ============ THE WIDTH-VARIANT MECHANISM'S OWN PAIR (width phase 1) ========
#
# Sub-phase 1 of the width port adds `W32`/`W64` to the `@flag` variant
# system: ONE key, TWO checked defuns, selected by the checker's J8 law from
# the driver's QBE_WORDWIDTH — instead of the `// >>> QBE_W32-ONLY` text
# regions that blank an arm before the parse.  The pair's witness must be a
# width pair that PRINTS, so `WidthSel.mid` answers the value word's width in
# bytes: 8 at 64, 4 at 32.  The two rows are the same two sources compiled
# twice; the number is the selection.
#
# THE ROW'S TEETH (both directions measured): with the prune REMOVED from
# `checkLowerUserModuleAt`, the group is refused — `err -- NAMING PROBLEM /
# key 'WidthSel.probe' is defined by two modules / -- NS` — so a prune that
# keeps the inactive twin fails this pair loudly; a prune that drops both
# would be J8's "no active defun for key 'WidthSel.probe'".  Only a selection
# that picks at the wrong width can still print a number, and then it is the
# other row's number.
midrun   widthsel     8 "$XMOD/widthsel.elm" "$XMOD/WidthSel.mid"
midrun32 widthsel-w32 4 "$XMOD/widthsel.elm" "$XMOD/WidthSel.mid"

# ==================== A5 U4: THE EXAMPLE (examples/research/a5-hkt/) =======
#
# The arc's program, as a program rather than a fixture:
# `examples/research/a5-hkt/Functor.elm` is the WBY/Kmett `Functor` shape at
# v1's size — the class ADT `type Functor f = Functor { fmap : (a -> b) -> f a
# -> f b }` (its parameter is a `Type -> Type` constructor), the instance
# `given functorList : Functor List`, the parametric consumer
# `fmap : (given Functor f) -> (a -> b) -> f a -> f b`, and THREE uses at two
# element types, one of them NESTED (`fmap String.fromInt (fmap double [ 3, 4
# ])`) — so a seat that shared one instantiation per clause, or that resolved
# the dictionary per branch, would red the printed line.
#
# The twin `FunctorMaybe.elm` is the SAME class over `Maybe` in its own module:
# v1 allows one instance per parametric consumer per MODULE, because resolution
# runs once per callee clause against the scoped table (`hkt_functor_ambig`
# pins the refusal of the two-instance module). It carries its own `main` and
# is not a row — the directory's README quotes its measured line.
#
# Like `a3f_example` this is an `add_check natrun` over a file OUTSIDE
# tests/elm-fixtures: it registers NO compile group, so the corpus baseline's
# artifact set stays 189 and byte-identity keeps proving no live program moved.
A5HKT="$ROOT/examples/research/a5-hkt"
add_check natrun hkt_example main "$(read_expected hkt_example)" "" "" "$A5HKT/Functor.elm" "" hkt_example "$A5HKT/Functor.elm"

# ==================== A4 U2: THE LENS LIBRARY (examples/research/lenses/) ===
#
# `examples/research/lenses/Lens.elm` is van Laarhoven's lens at the size the
# LANDED checker admits: `Lens s t a b = { run : (type f. Functor f -> (a -> f
# b) -> s -> f t), get : s -> a }`, the Identity instance, a `lens` BUILDER,
# `view`/`over`/`set` and `compose` (inner lens first). `LensExample.elm` is the
# program: two lenses, a pair lens, a composition, the SEVEN laws, and one
# TYPE-CHANGING use — it prints `"36|7|37|36|jo!|TTTTTTT|n=36"`, where `37` is
# an Int and `jo!` a String computed through the SAME `run`, so a checker that
# shared one instantiation of the field would red the line.
#
# The shape is the MEASURED boundary, not the plan's scratch shape (handoff-a4-
# u1-review F2): EVERY dictionary case lives in `mapD` — a plain top-level
# function whose `f` is a flexible variable — and the field is an APPLICATION of
# `runFor`. That was forced while a case inside the polytype record field
# refused; the existential payload seat (A4: `Env.quantifyPayloadFields`) now
# admits the DIRECT spelling too, and the two rows below are that flip.
#
# Like `a3f_example`/`hkt_example` this registers NO compile group (it owns its
# native build), so the corpus baseline's artifact set is unchanged and
# byte-identity keeps proving no existing program's emit moved.
LEX="$ROOT/examples/research/lenses"
add_check natrun lens_example main "$(read_expected lens_example)" "" "" "$LEX/LensExample.elm" "" lens_example "$LEX/Lens.elm $LEX/LensExample.elm"

# ==================== A4: THE EXISTENTIAL PAYLOAD SEAT ====================
#
# THE WALL, AND ITS FLIP. On the rank-1 reading of a ctor's payload a PROJECTION
# TAKEN INSIDE A `case` could not be used at a concrete type: the dictionary's
# `a`/`b` were quantified at the CONSTRUCTOR and the branch bound them as rigid
# existentials (`fmapI : Functor Identity -> (Int -> Int) -> Identity Int ->
# Identity Int` refused `type variable a is rigid (from the signature) and
# cannot be unified with Int` at the projection, with NO binder and NO record
# field in sight). `Env.quantifyPayloadFields` quantifies a variable PRIVATE to
# one FUNCTION-typed field of a record argument AT THAT FIELD, so the branch
# binds a record whose field is a POLYTYPE and each projection instantiates it.
#
# `lens_dict_proj` is the smallest wall (the concrete `Functor Identity`, no
# binder, no alias) and ALSO pins per-use instantiation: it projects the SAME
# captured field twice in one branch, at `Int -> Int` and at `Int -> String`, so
# a checker that shared one instantiation reds the line. `lens_dict_case` is the
# library's own shape with the dictionary CASED inside the polytype record field
# — the exact refusals A4 U2 pinned (`err type error at 55:21: type variable a
# is rigid (from the signature) and cannot be unified with {name:String, age:a}`)
# — and prints the same value the library's helper spelling prints.
#
# Both register NO compile group (like `lens_example`), so the corpus baseline's
# artifact set is unchanged.
add_check natrun lens_dict_proj main "$(read_expected lens_dict_proj)" "" "" "$FIX/lens_dict_proj.elm" "" lens_dict_proj "$FIX/lens_dict_proj.elm"
add_check natrun lens_dict_case main "$(read_expected lens_dict_case)" "" "" "$FIX/lens_dict_case.elm" "" lens_dict_case "$FIX/lens_dict_case.elm"

# P10 — `view` DERIVED FROM `run` (the Const functor), the row that flips the
# Const limit `docs/lenses.md` §8 published as parked. `f := Const a` is a
# partially applied constructor: the application rule binds the head to the
# constructor's PREFIX and the kind guard admits it because the arity table says
# `Const` is 2 and one argument is given. Registers NO compile group (like
# `lens_example`), so the corpus baseline's artifact set is unchanged.
add_check natrun lens_view_const main "$(read_expected lens_view_const)" "" "" "$FIX/lens_view_const.elm" "" lens_view_const "$FIX/lens_view_const.elm"

# ==================== A4 PATTERN SEATS: the record-ALIAS constructor =======
#
# THE WALL THIS CLOSES. `type alias C = { f : Int }` registers a CONSTRUCTOR
# (`C : Int -> C`), and elm/parser's sources call `C 7` — but the alias's VALUE
# has no tag: it IS the record. Two seats assumed it had one, and both were
# measured red on the base build (`aliassador_*` probes, both arms):
#
#   (1) COVERAGE — `Type.Exhaustive.specializeRecord` dropped a constructor-headed
#       row over a record column, so a `case` over an alias-typed scrutinee was
#       refused `type error at 15:5: non-exhaustive case: missing _`, EVEN for
#       this fully concrete alias with no type variable in sight.
#   (2) THE LOWERED TEST NEVER MATCHED — the arm's tests were `MVector` +
#       `MTagEq` on payload word 0, which no record satisfies. `use (W v) = v`
#       COMPILED and then DIED AT RUNTIME (`non-exhaustive case`, rc=1), and with
#       a wildcard arm the alias arm was DEAD CODE and the wildcard's answer
#       printed. That is a soundness hole, not a missing feature: a compiled
#       program that always dies, or that silently skips an arm it type-checked.
#
# THE SEAT. An alias-constructor's pattern is the alias's FIELD LIST, bound by
# name with NO test: `W v` binds `v` to field `f`. `Mid.FromAst.aliasCtorMatch`
# emits the `VField` binds (the same read `{ f }` and `.f` use), and
# `Mid.Module.aliasCtorTable` hands the pattern compiler every unit's alias
# field lists, so an IMPORTED alias resolves exactly as an imported tag does.
# `Type.Exhaustive` keeps such a row (`specializeRecord`), because it matches
# every value of the column.
#
# THE REFUSAL THAT REMAINS. A field can only be BOUND: `C (Just v)` would need a
# second test on the field's value, and the pattern path a field bind carries
# (`VField`) has no continuation (the record-pattern seat `{ f }` cannot nest
# either). `aliassador_nest` pins the NAMED sentence — before the seat the same
# program was refused `non-exhaustive case`, which named the wrong wall.
#
# NO COMPILE GROUP IS REGISTERED (the `stagehooktwin` shape): the corpus
# baseline pins the batch artifact set, and every row here builds its own binary
# from its own sources in PHASE 2.5, so no pinned .ssa byte moves.
aliasrun() {
  local name="$1" fn="$2" exp="$3"; shift 3
  add_check natrun "$name" "$fn" "$exp" "$*" "" "$FIX/$name.elm" "" aliasrun "$FIX/$name.elm"
}

# aliasrun2 <name> <auxname> <fn> <expected>: the CROSS-MODULE row — <aux>.elm is
# compiled together with <name>.elm, no compile group.
aliasrun2() {
  local name="$1" aux="$2" fn="$3" exp="$4"; shift 4
  add_check natrun2 "$name" "$fn" "$exp" "" "" "$FIX/$name.elm" "" aliasrun2 "$FIX/$aux.elm $FIX/$name.elm"
}

# aliasreject <name> <expected-substring>: the loud refusal, from the PATTERN
# COMPILER (a named sentence, not `non-exhaustive case`).
aliasreject() {
  local name="$1" exp="$2"
  add_check natreject "$name" "" "$exp" "" "" "$FIX/$name.elm" "" aliasreject
}

aliasrun aliassador_case main "$(read_expected aliassador_case)"
aliasrun aliassador_funarg main "$(read_expected aliassador_funarg)"
aliasrun aliassador_wild main "$(read_expected aliassador_wild)"
aliasrun aliassador_poly main "$(read_expected aliassador_poly)"
aliasrun2 aliassador_xmod aliassador_xaux main "$(read_expected aliassador_xmod)"

# S2 (the A4 review's pin-that-cannot-fail): the QUALIFIED token is pinned END
# TO END, not just in TestMain. A plain non-exposing import with the defining
# module IN the program — `AliassadorXaux.W v` — must print 5, which it cannot
# if `aliasCtorFields` falls back to the tag test (the compile-then-die class)
# or the qualified token is dropped from its list (the review's own falsifier).
aliasrun2 aliassador_xqualrun aliassador_xaux main "$(read_expected aliassador_xqualrun)"

aliasreject aliassador_nest 'the record-alias constructor `C` carries no tag to test'

# THE IRREFUTABLE `as` INSIDE A FIELD BIND (the A4 review's N2): `C (v as x)` is
# a BIND of the field's own value under a second name, not a nested test, so the
# seat accepts it and the binder is the FIELD. Refutable sub-patterns stay
# refused by the row above.
aliasrun aliassador_as main "$(read_expected aliassador_as)"

aliasreject aliassador_xqual 'unknown name: AliassadorXaux.W'
aliasreject aliassador_xas 'unknown name: Y.W'

# S1 (the A4 review's soundness hole, the compile-then-die class the seat
# itself opened): a GADT constructor whose per-ctor RESULT is not the ADT it
# belongs to has no tag for the lowering to test. MEASURED red on 77e5312 on
# native AND interp (`non-exhaustive case` rc=1) for BOTH fixtures below — the
# bare record and its alias spelling — so the refusal is at the DECLARATION
# (`Env.firstForeignCtorResult`), not merely at a record literal.
elmerr gadtrec       'the result type of constructor `Mk` is not `T`'
elmerr gadtrec_alias 'the result type of constructor `Mk` is not `T`'

# ==================== ELM_GATE_MATRIX: dump the registry ====================
# ELM_GATE_MATRIX=1 prints every REGISTERED check as TSV (one row per check, in
# declaration order) and exits WITHOUT compiling or running anything; with any
# other value (a path) it writes the same TSV to that file.  It is the
# generator input for tests/elm-fixtures/MATRIX.md (see
# tools/gen-fixture-matrix.sh); the registration above is the only source of
# truth, so the matrix cannot drift from the gate.
if [ "${ELM_GATE_MATRIX:-0}" != "0" ]; then
  # An expected value may span lines (ioecho, iofile, unhandledtask).  Every
  # read_expected value carries a trailing newline that the gate's own "$( )"
  # comparison strips; strip it here too, and escape any remaining tab/newline
  # so each check stays exactly one row.
  esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/\t/\\t/g' -e ':a;N;$!ba;s/\n/\\n/g'; }
  dump_matrix() {
    printf 'helper\tname\tentry\tkind\texpected\targs\tstdin\tfixture\n'
    for ((i=0;i<ncheck;i++)); do
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "${CHLP[$i]}" "${CNAME[$i]}" "${CFN[$i]}" "${CKIND[$i]}" \
        "$(esc "${CEXP[$i]%$'\n'}")" "${CARG[$i]}" "${CSTDIN[$i]}" \
        "$(basename "${CFIX[$i]}")"
    done
  }
  if [ "$ELM_GATE_MATRIX" = "1" ]; then
    dump_matrix
  else
    dump_matrix > "$ELM_GATE_MATRIX"
  fi
  rm -rf "$OUT"
  exit 0
fi

# ============================ PHASE 2: batch compile ============================
# Build the manifest {groups:[{sources:[...],output:"..."}]} and run.js ONCE.
# ONE COMPILE PER GROUP: two registrations whose (output, sources, ENTRY) are
# identical ARE the same compile — today that is `sub`'s two `run` rows (the
# same argv-less module compiled once and run twice, `10 3` then `3 10`), which
# used to appear twice in the manifest so the batch emitted the same bytes to
# the same path TWICE (two writers on one file under --jobs; the collision
# tools/osier-corpus-ssa.sh documents at its own dedupe).  A group differing in
# ANY of the three keys is NOT deduped: defuncv/affinev register one output
# under many entries, and each entry emits its own bytes.
declare -A GSEEN=()
: > "$OUT/groups.jsonl"
for ((i=0;i<ngroup;i++)); do
  gkey="${GOUT[$i]}|${GSRC[$i]}|${GENTRY[$i]:-}"
  [ -z "${GSEEN[$gkey]:-}" ] || continue
  GSEEN[$gkey]=1
  read -r -a srcs <<< "${GSRC[$i]}"
  jq -n --arg out "${GOUT[$i]}" \
        --arg entry "${GENTRY[$i]:-}" \
        --argjson srcs "$(printf '%s\n' "${srcs[@]}" | jq -R . | jq -s .)" \
        '{sources: $srcs, output: $out, entry: $entry}' >> "$OUT/groups.jsonl"
done
jq -s '{groups: .}' "$OUT/groups.jsonl" > "$OUT/manifest.json"

# ELM_GATE_MANIFEST_ONLY=1: stop after building the manifest (debugging / the
# byte-identical bundle diff) — print its path and leave $OUT in place.
if [ "${ELM_GATE_MANIFEST_ONLY:-0}" = "1" ]; then
  echo "$OUT/manifest.json"
  exit 0
fi

node "$CDIR/run.js" --batch "$OUT/manifest.json" --jobs "$JOBS" 2>/dev/null
if [ $? -ne 0 ]; then
  echo "FAIL: node run.js --batch failed" >&2
  rm -rf "$OUT"
  exit 1
fi

# ---- THE ARTIFACTS PHASE 2.5 MAY REUSE (handoff gate-dual-emit) -------------
# The native rows used to pay TWO emits each: this batch emitted the group's
# .ssa (for the corpus and the midcval sweep) and then PHASE 2.5's qbe-mk.sh
# emitted the SAME group again inside its own outdir (w667 MEASURED: of the
# native lane's 21.4 s, 11.0 s was this batch and 10.3 s was those re-emits).
# A native row that names the same (sources, entry) as a group THIS batch
# emitted can build from that artifact instead — qbe + cc only — so the emit
# happens once.  GREUSE keys the map; the plan line at PHASE 2.5 carries the
# path and qbe-mk.sh's QBE_MK_REUSE_SSA consumes it.
#
# ONE OUTPUT UNDER MANY ENTRIES IS NOT REUSABLE: defuncv/affinev/affince
# register one output path from many entries, each emitting DIFFERENT bytes
# (run.js's shardGroups sends one output's groups to ONE shard so the LAST
# declared entry wins, deterministically, and that is what the corpus pins).  A
# row whose entry is not that last one would be handed the wrong program, so an
# output claimed by more than one (sources, entry) is left to re-emit.
declare -A GOWN=() GSMULTI=() GREUSE=()
for ((i=0;i<ngroup;i++)); do
  gk="${GSRC[$i]}|${GENTRY[$i]:-}"; go="${GOUT[$i]}"
  if [ -z "${GOWN[$go]:-}" ]; then GOWN[$go]="$gk"
  elif [ "${GOWN[$go]}" != "$gk" ]; then GSMULTI[$go]=1; fi
done
for ((i=0;i<ngroup;i++)); do
  [ -n "${GENTRY[$i]:-}" ] || continue
  [ -z "${GSMULTI[${GOUT[$i]}]:-}" ] || continue
  GREUSE["${GSRC[$i]}|${GENTRY[$i]}"]="${GOUT[$i]}"
done

# ====================== PHASE 2b: the js/wasm batch ======================
# The `jsrun` rows' artifacts, compiled in ONE second batch exactly like PHASE
# 2: the corpus is parsed+typechecked+lowered once more and every js group is
# compiled against it, at the lane's ONE value model (`OSIER_BACKEND=js
# QBE_WORDWIDTH=32` — `QBE_VALREP=val` is refused by run.js, and there is no
# other width).  SHARDED WITH PHASE 2'S OWN KNOB: `--jobs "$JOBS"` is the same N
# that sizes the QBE batch, the native build pool and the row pool, so ONE knob
# still sizes every pool, and `--serial` (--jobs 1) is the single process, byte
# for byte.
#
# EACH SHARD RE-PARSES THE CORPUS, which is the price of sharding — and it is
# small: the corpus parse is not this phase's bottleneck.  MEASURED at the
# pre-V3 cut (121 groups): ONE group alone costs 1.2 s wall, so the parse is
# ~1 s of a 51 s single-process batch and the js LOWERING of the 121 groups is
# the rest; same manifest at N=1 51.2 s / N=4 16.4 s / N=8 12.6 s, and all 121
# artifacts `cmp`-identical pairwise across N — run.js splits round-robin over
# the first occurrence of each output path, so a group is compiled from the same
# sources with the same entry whatever shard owns it.
#
# A group the FRONT END refuses has `err <msg>` written into its .js (the
# ok/err rows' convention) and the `jsrun` arm reports it BY NAME; a group the
# js LOWERING refuses makes run.js exit non-zero — it never writes an "err "
# bundle to a .js, because a broken .js would read as a SyntaxError far from
# the compiler error — and that is the loud failure below.  Under `--jobs N`
# the verdict is per SHARD, so run.js's own stderr (one line per group, naming
# the output path and the shard that died) is kept in $OUT/js-batch.err and
# printed by the failure: the FAIL line alone would not say WHICH group.
if [ "${jngroup:-0}" -gt 0 ]; then
  mkdir -p "$OUT/js"
  : > "$OUT/js-groups.jsonl"
  for ((i=0;i<jngroup;i++)); do
    read -r -a srcs <<< "${JGSRC[$i]}"
    jq -n --arg out "${JGOUT[$i]}" \
          --arg entry "${JGENTRY[$i]}" \
          --argjson srcs "$(printf '%s\n' "${srcs[@]}" | jq -R . | jq -s .)" \
          '{sources: $srcs, output: $out, entry: $entry}' >> "$OUT/js-groups.jsonl"
  done
  jq -s '{groups: .}' "$OUT/js-groups.jsonl" > "$OUT/js-manifest.json"
  OSIER_BACKEND=js QBE_WORDWIDTH=32 node "$CDIR/run.js" --batch "$OUT/js-manifest.json" \
      --jobs "$JOBS" 2> "$OUT/js-batch.err"
  if [ $? -ne 0 ]; then
    echo "FAIL: node run.js --batch (OSIER_BACKEND=js QBE_WORDWIDTH=32) failed" >&2
    if [ -s "$OUT/js-batch.err" ]; then
      echo "--- js batch: run.js stderr ---" >&2
      grep -F 'FAILED' "$OUT/js-batch.err" | head -n 40 >&2
      # the child's OWN diagnostic (a lowering refusal, or the stack of a shard
      # that died), i.e. everything that is not a per-group verdict line
      grep -v -F 'run.js: batch ' "$OUT/js-batch.err" | head -n 20 >&2
    fi
    rm -rf "$OUT"
    exit 1
  fi
fi

# ============================ PHASE 2.5: native builds ============================
# Every registered native row (CNAT non-empty) builds HERE, in parallel, so
# PHASE 3 only RUNS binaries: the transcript stays in declaration order, and a
# build failure is a per-row FAIL carrying the build error — never a silently
# missing row.  THE SERIAL WARM-UP IS GONE (ZIGHOST Z6), and why it was there:
# the first build used to run ALONE because qbe-mk could rebuild the shared
# runtime object tools/qbe/rt.o (rt-o.sh -> `zig build-obj`), and two
# concurrent writes to that ONE path raced — after the serial build every
# parallel job found it fresh.  rt.o, rt-o.sh, hostshim.zig and every zig
# invocation are DELETED; what qbe-mk writes now all lives under the job's OWN
# outdir ($OUT/nat/<idx>/: <base>.ssa, <base>.s, <base>), run.js writes only
# the .ssa path it is handed (osier-compiler/run.js:488/529/550), and
# vendor/qbe/qbe is a prebuilt binary nothing writes.  There is no shared
# output path left, so every row goes straight into the pool.
#
# A ROW WHOSE GROUP PHASE 2 JUST EMITTED BUILDS FROM THAT ARTIFACT (the fifth
# plan field, handed to qbe-mk.sh as QBE_MK_REUSE_SSA), so the emit happens
# once per group instead of twice; a row with no reusable artifact (no compile
# group at all — `runmid`/`natdepth`/`natreject` — or an entry sharing its
# output with another entry) carries "-" and qbe-mk emits as it always did.
{
  mkdir -p "$OUT/nat"
  : > "$OUT/nat.plan"
  for ((i=0;i<ncheck;i++)); do
    [ -n "${CNAT[$i]}" ] || continue
    mod="$(module_name "${CFIX[$i]}")"
    reuse="${GREUSE["${CNAT[$i]}|$mod.${CFN[$i]}"]:-}"
    if [ -n "$reuse" ]; then
      # An artifact the batch REFUSED ("err ...") is not a compile the row may
      # build from, and a missing one is no artifact at all.
      [ -s "$reuse" ] && [ "$(head -c 4 "$reuse")" != "err " ] || reuse=""
    fi
    printf '%d|%s|%s.%s|%s|%s\n' "$i" "${CNAT[$i]}" "$mod" "${CFN[$i]}" "$OUT/nat/$i" "${reuse:--}" >> "$OUT/nat.plan"
  done
  cat > "$OUT/nat-one.sh" <<'EOJ'
#!/usr/bin/env bash
# One native build (spawned by the gate's PHASE 2.5 via xargs).
# $1 = "<idx>|<src...>|<Entry.key>|<outdir>|<reuse-ssa|->".  Success writes the
# binary's path to <outdir>.binpath; failure leaves .builderr for the check.
IFS='|' read -r idx srcs entry outdir reuse <<< "$1"
if bin="$( { [ "$reuse" = "-" ] || export QBE_MK_REUSE_SSA="$reuse"
            "$OSIER_ROOT/tools/qbe/qbe-mk.sh" $srcs "$entry" "$outdir"; } 2>"$outdir.builderr" )"; then
  printf '%s\n' "$bin" > "$outdir.binpath"
else
  rm -f "$outdir.binpath"
fi
EOJ
  chmod +x "$OUT/nat-one.sh"
  cp "$OUT/nat.plan" "$OUT/nat.jobs"
  # -r: an empty jobs file (only one native row) is legal, not an error.
  OSIER_ROOT="$ROOT" xargs -r -P "$NATJ" -I{} "$OUT/nat-one.sh" "{}" < "$OUT/nat.jobs" 2>/dev/null || :
}

# ================== PHASE 2.9: the midcval sweep (additive) ==================
# The Lean frame-contract validator (lean/Midcval, `lake exe midcval`) over EVERY
# .ssa the batches just emitted, at each artifact's own word width — the GC /
# frame contracts checked on the IL the gate is about to build — AND the
# hand-written fixture pins (tools/midcval/fixture-check.sh against each
# fixture's own `# expect:` header line).
#
# WHY IT SWEEPS $OUT AND NOT A FRESH EMIT: PHASE 2's batch already produced the
# artifacts, they are exactly the set the corpus baseline pins, and re-emitting
# them would double the gate's emit cost for no new information.
#
# IT IS NOT A NUMBERED ROW.  A regression increments `fail` (so the gate exits
# non-zero and the transcript carries the validator's own violation lines) but a
# clean sweep prints ONE phase line and leaves PASS at the row count — the
# MATRIX count is the row count, and this phase is not a row.
#
# THE BASELINE IS FROZEN AND EXPLAINED in tools/midcval/gate-sweep.sh's header:
# every row it holds is named in its unit's triage table, and a row whose class
# the analysis units clear disappears from the file in the unit that clears it.
# THE PHASE WAS SILENTLY REVERTED ONCE (added by 4ac8dd9, dropped by d3be8ad's
# whole-file take, restored here as hunks — ledger #1023): if this block is ever
# missing from the file, `rg -n 'midcval-sweep' tests/elm-fixtures/run-elm-gate.sh`
# is the falsifier.
MIDCVAL_SKIP="${MIDCVAL_SKIP:-0}"
if [ "$MIDCVAL_SKIP" = "1" ]; then
  echo "SKIP midcval-sweep (MIDCVAL_SKIP=1)"
elif ! compgen -G "$OUT/*.ssa" > /dev/null 2>&1; then
  echo "SKIP midcval-sweep (no .ssa artifacts in this run: PHASE 2 was skipped)"
else
  MIDCVAL_BIN="$ROOT/lean/.lake/build/bin/midcval"
  # BUILD ONCE, CACHED: the binary is rebuilt only when a Midcval source (or the
  # lakefile) is newer than it.  `lake` comes from the toolchain the Lean lane
  # records (ELAN_HOME); a missing toolchain is a phase FAIL, not a skip.
  need=0
  if [ ! -x "$MIDCVAL_BIN" ]; then need=1
  elif [ -n "$(find "$ROOT/lean/Midcval" "$ROOT/lean/lakefile.lean" -newer "$MIDCVAL_BIN" -print -quit 2>/dev/null)" ]; then need=1
  fi
  if [ "$need" = "1" ]; then
    ( cd "$ROOT/lean" && ELAN_HOME="${ELAN_HOME:-/agent-home/.elan}" PATH="${PATH}:/agent-home/.elan/bin" lake build midcval ) \
      > "$OUT/midcval-build.txt" 2>&1 \
      || { echo "FAIL midcval-sweep: lake build midcval failed:"; tail -n 20 "$OUT/midcval-build.txt"; fail=$((fail+1)); need=2; }
  fi
  if [ "$need" != "2" ]; then
    # THE REGISTERED GROUP OUTPUTS, and nothing else: PHASE 2.5 also leaves
    # <name>.nat.ssa (the natdepth rows' raised-limit variant) in $OUT, and a
    # directory glob would drag those in as artifacts the corpus never pinned.
    # A path may repeat here (defuncv/affinev/affince register one output under
    # many entries); gate-sweep reads the list through `sort -u`, so validating
    # one file once is its own job, not this loop's.
    : > "$OUT/midcval-list.txt"
    for ((i=0;i<ngroup;i++)); do
      [ -f "${GOUT[$i]}" ] || continue
      printf '%s\n' "${GOUT[$i]}" >> "$OUT/midcval-list.txt"
    done
    if MIDCVAL_BIN="$MIDCVAL_BIN" bash "$ROOT/tools/midcval/gate-sweep.sh" \
         --list "$OUT/midcval-list.txt" --jobs "$JOBS" > "$OUT/midcval-sweep.txt" 2>&1; then
      echo "PASS midcval-sweep $(sed -n '1p' "$OUT/midcval-sweep.txt" | sed 's/^midcval-sweep: //')"
      sed -n '2,3p' "$OUT/midcval-sweep.txt" | sed 's/^/  /'
    else
      echo "FAIL midcval-sweep (frame-contract validator: a regression, a REFUSED shape, a stale baseline, or a fixture off its pin)"
      sed 's/^/  /' "$OUT/midcval-sweep.txt" | head -n 120
      fail=$((fail+1))
    fi
  fi
fi

# ============================ PHASE 3: checks ============================
# dispatch <kind> <idx> — runs ONE row.  It is called in a SUBSHELL (see
# `run_row`), so its `pass`/`fail` counters are the row's own verdict and the
# parent never sees them; everything it WRITES goes under $ROW, the row's
# private scratch dir, so two rows in flight cannot collide on a path.
dispatch() {
  local kind="$1" i="$2"
  local ROW="$OUT/rows/$i"
  local name fn exp args stdin fixfile outfile mod qname got out
  mkdir -p "$ROW"
  name="${CNAME[$i]}"; fn="${CFN[$i]}"; exp="${CEXP[$i]}"
  args="${CARG[$i]}"; stdin="${CSTDIN[$i]}"; fixfile="${CFIX[$i]}"; outfile="${COUT[$i]}"
  case "$kind" in
    cmp)
      if cmp -s "$FIX/out/$outfile" "$FIX/expected/$outfile.txt"; then
        echo "PASS $name out-file cmp"; pass=$((pass+1))
      else
        echo "FAIL $name out-file cmp: out/$outfile != expected/$outfile.txt"; fail=$((fail+1))
      fi
      ;;
    ok)
      if head -c 4 "$outfile" | grep -q '^err '; then
        echo "FAIL $name: compile error: $(cat "$outfile")"; fail=$((fail+1))
      else
        echo "PASS $name (compiles clean)"; pass=$((pass+1))
      fi
      ;;
    err)
      out=$(cat "$outfile")
      case "$out" in
        err*"$exp"*) echo "PASS $name: $out"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$out]"; fail=$((fail+1));;
      esac
      ;;
    natdepth)
      # See the natdepth helper: the out-of-stack check.  Builds its own
      # binary via qbe-mk (no compile group), owns the budget with
      # QBE_NO_RLIMIT=1 + its own `ulimit -s 1024`, and asserts on the
      # PROCESS like `depth` does — the defect class is a bare fault with no
      # diagnostic, which `run` cannot see.
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      # qbe-mk joins "$ROOT/<fixture>", so hand it the path RELATIVE to the
      # repo root ($fixfile is absolute here); a doubled absolute path is
      # what its node step ENOENTs on.
      rel_fix="${fixfile#"$ROOT"/}"
      bin="$("$ROOT/tools/qbe/qbe-mk.sh" "$rel_fix" "$qname" "$ROW/$name.nat" 2>/dev/null)" || {
        echo "FAIL $name: native build failed (tools/qbe/qbe-mk.sh $rel_fix $qname)"
        fail=$((fail+1)); return
      }
      read -r ctl past deep <<< "$args"
      deep_exp=$(( deep * (deep + 1) / 2 ))
      # (1) control: a legal depth under the 1 MiB budget must print the sum.
      ( ulimit -c 0; ulimit -s 1024; QBE_NO_RLIMIT=1 "$bin" "$qname" "$ctl" \
          >"$ROW/$name.ctl.out" 2>"$ROW/$name.ctl.err" ); ctl_rc=$?
      ctl_out="$(cat "$ROW/$name.ctl.out")"
      if [ "$ctl_rc" -ne 0 ] || [ "$ctl_out" != "$exp" ]; then
        echo "FAIL $name $qname $ctl (native control @1MiB): exp rc=0 out[$exp], got rc=$ctl_rc out[$ctl_out]"
        fail=$((fail+1)); return
      fi
      # (2) past the boundary: non-zero exit, the named diagnostic on stderr,
      # and NO value on stdout.  Same shell-stderr discipline as the retired
      # VM `depth` check had: the
      # guard exits cleanly, but a REGRESSED guard dies by signal and bash
      # would print a PID-bearing line on the SHELL's own stderr.
      ulimit -c 0 2>/dev/null || true
      exec 3>&2
      exec 2>"$ROW/$name.past.shellstderr"
      ( ulimit -s 1024; QBE_NO_RLIMIT=1 "$bin" "$qname" "$past" \
          >"$ROW/$name.past.stdout" 2>"$ROW/$name.past.stderr" )
      past_rc=$?
      exec 2>&3 3>&-
      if [ "$past_rc" -eq 0 ]; then
        echo "FAIL $name $qname $past (past the 1MiB stack budget): exit 0 — stdout=$(head -c 80 "$ROW/$name.past.stdout")"
        fail=$((fail+1)); return
      fi
      if [ "$past_rc" -ne 139 ]; then
        echo "FAIL $name $qname $past (past the 1MiB stack budget): exit $past_rc, want 139 (SIGSEGV — the SEGV net that used to print [$NAT_DEPTH_MSG] is DELETED at B4): $(head -c 200 "$ROW/$name.past.stderr" | tr '\n' ' ')"
        fail=$((fail+1)); return
      fi
      if [ -s "$ROW/$name.past.stdout" ]; then
        echo "FAIL $name $qname $past (past the 1MiB stack budget): exit $past_rc with a value on stdout: $(head -c 80 "$ROW/$name.past.stdout")"
        fail=$((fail+1)); return
      fi
      # (3) deep LEGAL work at the driver's RAISED limit (no QBE_NO_RLIMIT,
      # no ulimit): $deep levels of stack must still complete with the exact
      # sum — the guard must not refuse work the raise exists to allow.  This
      # arm needs the raise to actually reach 64 MiB (a hard limit below
      # $deep * 256 B fails here for a different reason than the guard).
      "$bin" "$qname" "$deep" >"$ROW/$name.deep.out" 2>"$ROW/$name.deep.err"; deep_rc=$?
      deep_out="$(cat "$ROW/$name.deep.out")"
      if [ "$deep_rc" -ne 0 ] || [ "$deep_out" != "$deep_exp" ]; then
        echo "FAIL $name $qname $deep (raised-limit deep control): exp rc=0 out[$deep_exp], got rc=$deep_rc out[$deep_out] err[$(head -c 80 "$ROW/$name.deep.err")]"
        fail=$((fail+1)); return
      fi
      echo "PASS $name ($qname native: $ctl -> $exp @1MiB, $past -> SIGSEGV exit $past_rc, $deep -> $deep_exp @raised)"
      pass=$((pass+1))
      ;;
    natreject)
      # The loud-refusal row (see the intreject helper): the compile's error
      # payload must be an `err ` and must contain the expected text.
      mod=$(module_name "$fixfile")
      rel_fix="${fixfile#"$ROOT"/}"
      ( cd "$CDIR" && QBE_ENTRY="$mod.main" timeout 120 node run.js "$fixfile" "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      got="$(cat "$ROW/$name.reject.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got]"; fail=$((fail+1));;
      esac
      ;;
    m3reject)
      # THE HATCH-ON REFUSAL ROW (see m3reject): the SAME loud-refusal contract
      # as `natreject`, with `OSIER_HOLE_MODEL` in the compile's environment.
      mod=$(module_name "$fixfile")
      ( cd "$CDIR" && OSIER_HOLE_MODEL="$M3_MODEL" QBE_ENTRY="$mod.main" \
          timeout 120 node run.js "$fixfile" "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      got="$(cat "$ROW/$name.reject.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got]"; fail=$((fail+1));;
      esac
      ;;
    m3run)
      # THE HATCH-ON END-TO-END ROW (see m3row): `run.js` with the model, then
      # qbe + cc + run on the artifact THAT invocation produced — so what runs
      # is the model-filled program, not a hand-built one.
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && OSIER_HOLE_MODEL="$M3_MODEL" QBE_ENTRY="$qname" \
          timeout 300 node run.js "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the hatch-on invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the hatch-on compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
        echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
      fi
      if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
        echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
      fi
      got="$(timeout 60 "$ROW/$name.bin" "$qname" 2>&1)"
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (hatch on, $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (hatch on, $qname): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    m3det)
      # THE DETERMINISM ROW (see m3det): the SAME fixture compiled twice with the
      # hatch on; the two .ssa must share a sha256. A request key that drifted,
      # a candidate order that came from a set, or a seed leaking into the
      # re-check would red here.
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      for r in 1 2; do
        ( cd "$CDIR" && OSIER_HOLE_MODEL="$M3_MODEL" QBE_ENTRY="$qname" \
            timeout 300 node run.js "$fixfile" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
        rc=$?
        case "$(head -c 4 "$ROW/$name.$r.ssa" 2>/dev/null)" in
          "err "*) echo "FAIL $name: run $r refused (exit $rc): $(cat "$ROW/$name.$r.ssa")"; fail=$((fail+1)); return;;
          "") echo "FAIL $name: run $r wrote nothing (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"; fail=$((fail+1)); return;;
        esac
      done
      s1="$(sha256sum "$ROW/$name.1.ssa" | cut -d' ' -f1)"
      s2="$(sha256sum "$ROW/$name.2.ssa" | cut -d' ' -f1)"
      if [ "$s1" = "$s2" ]; then
        echo "PASS $name: two hatch-on compiles share sha256 $s1"; pass=$((pass+1))
      else
        echo "FAIL $name: two hatch-on compiles DISAGREE ($s1 vs $s2)"; fail=$((fail+1))
      fi
      ;;
    m3rdet)
      # THE REAL RUNNER'S DETERMINISM ROW (see m3rdet): the same fixture twice
      # with a `.m3bin`, one sha256 required. The artifact is an extended
      # refusal (the model is untrained), and that is the point: the sampled
      # proposals — PRNG, matmul, sampler — must be the same bytes twice.
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      model="$(m3_model "$ROW")" || { echo "FAIL $name: could not write the weight file"; fail=$((fail+1)); return; }
      for r in 1 2; do
        ( cd "$CDIR" && OSIER_HOLE_MODEL="$model" QBE_ENTRY="$qname" \
            timeout 300 node run.js "$fixfile" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
        rc=$?
        if [ ! -s "$ROW/$name.$r.ssa" ]; then
          echo "FAIL $name: run $r wrote nothing (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"; fail=$((fail+1)); return
        fi
      done
      s1="$(sha256sum "$ROW/$name.1.ssa" | cut -d' ' -f1)"
      s2="$(sha256sum "$ROW/$name.2.ssa" | cut -d' ' -f1)"
      if [ "$s1" = "$s2" ]; then
        echo "PASS $name: two .m3bin compiles share sha256 $s1"; pass=$((pass+1))
      else
        echo "FAIL $name: two .m3bin compiles DISAGREE ($s1 vs $s2)"; fail=$((fail+1))
      fi
      ;;
    m3k)
      # K RESPECTED (see m3k): OSIER_HOLE_K=3 and =1, and the extended refusal
      # must list exactly that many proposals. One verdict for the row (the
      # gate's PASS total is the registry's count).
      mod=$(module_name "$fixfile")
      model="$(m3_model "$ROW")" || { echo "FAIL $name: could not write the weight file"; fail=$((fail+1)); return; }
      ok=1; counts=""
      for k in 3 1; do
        ( cd "$CDIR" && OSIER_HOLE_K="$k" OSIER_HOLE_MODEL="$model" QBE_ENTRY="$mod.main" \
            timeout 300 node run.js "$fixfile" "$ROW/$name.k$k.ssa" ) >"$ROW/$name.k$k.log" 2>&1
        got="$(cat "$ROW/$name.k$k.ssa" 2>/dev/null || true)"
        case "$got" in
          *"+ model: "*)
            tail_txt="${got#*+ model: }"
            n=$(( $(printf '%s' "$tail_txt" | grep -o ', ' | wc -l) + 1 ))
            counts="$counts K=$k:${n}"
            [ "$n" -eq "$k" ] || ok=0
            ;;
          *) counts="$counts K=$k:no-extended-refusal"; ok=0;;
        esac
      done
      if [ "$ok" = 1 ]; then
        echo "PASS $name: proposals per K =$counts"; pass=$((pass+1))
      else
        echo "FAIL $name: expected K proposals, got$counts (artifact: $(head -c 200 "$ROW/$name.k3.ssa" 2>/dev/null))"; fail=$((fail+1))
      fi
      ;;
    m3seed)
      # SEED RESPECTED (see m3seed): SEED=0 vs =1 must move the PROPOSALS and
      # leave the search's own refusal untouched.
      mod=$(module_name "$fixfile")
      model="$(m3_model "$ROW")" || { echo "FAIL $name: could not write the weight file"; fail=$((fail+1)); return; }
      for s in 0 1; do
        ( cd "$CDIR" && OSIER_HOLE_SEED="$s" OSIER_HOLE_MODEL="$model" QBE_ENTRY="$mod.main" \
            timeout 300 node run.js "$fixfile" "$ROW/$name.s$s.ssa" ) >"$ROW/$name.s$s.log" 2>&1
        got="$(cat "$ROW/$name.s$s.ssa" 2>/dev/null || true)"
        case "$got" in
          *"+ model: "*) : ;;
          *) echo "FAIL $name (seed $s): expected an extended refusal, got [$got]"; fail=$((fail+1)); return;;
        esac
        # NOT `eval`: a proposal is arbitrary printable text, so the split is
        # done per seed into named variables.
        case "$s" in
          0) t0="${got#*+ model: }"; p0="${got%%+ model: *}";;
          1) t1="${got#*+ model: }"; p1="${got%%+ model: *}";;
        esac
      done
      if [ "$p0" != "$p1" ]; then
        echo "FAIL $name: the SEARCH's refusal moved with the seed (seeds must only move the proposals)"; fail=$((fail+1)); return
      fi
      if [ "$t0" = "$t1" ]; then
        echo "FAIL $name: seeds 0 and 1 proposed the SAME list [$t0] — the seed is not reaching the sampler"; fail=$((fail+1)); return
      fi
      echo "PASS $name: seed 0 -> [$t0] / seed 1 -> [$t1] (same search prefix)"; pass=$((pass+1))
      ;;
    m3bad)
      # THE RUNNER-FAILURE FALLBACK (see m3bad): a model path that does not
      # exist. run.js must name the failure, keep the PHASE-1 refusal (no
      # ` + model:`) and exit nonzero.
      mod=$(module_name "$fixfile")
      ( cd "$CDIR" && OSIER_HOLE_MODEL="$ROW/absent.m3bin" QBE_ENTRY="$mod.main" \
          timeout 300 node run.js "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      got="$(cat "$ROW/$name.ssa" 2>/dev/null || true)"
      if [ "$rc" -eq 0 ]; then
        echo "FAIL $name: a missing model must exit nonzero, got 0"; fail=$((fail+1)); return
      fi
      case "$got" in
        err*"+ model: "*)
          echo "FAIL $name: the fallback wrote a model-extended refusal, but the model never answered"; fail=$((fail+1));;
        err*"cannot synthesize a term of type"*)
          if grep -q 'the hole model runner failed' "$ROW/$name.log"; then
            echo "PASS $name: exit $rc, phase-1 refusal kept, failure named"; pass=$((pass+1))
          else
            echo "FAIL $name: exit $rc, but the log does not name the runner failure: $(tail -c 200 "$ROW/$name.log")"; fail=$((fail+1))
          fi
          ;;
        *) echo "FAIL $name: expected the phase-1 refusal, got [$got]"; fail=$((fail+1));;
      esac
      ;;
    m3bench)
      # THE TIMING ROW (see m3bench): generate ~100M int8 params, load them,
      # run one forward pass, print the numbers. No wall-clock threshold — a
      # timing bound in a gate is flaky; the assertions are that the load (magic,
      # header, 100 MB sha256) and the forward COMPLETE.
      init_line="$(node "$M3_RUNNER" --init "$ROW/m3-bench.m3bin" --params 100000000 --seed 0 2>&1)"
      if [ $? -ne 0 ]; then
        echo "FAIL $name: --init failed: $init_line"; fail=$((fail+1)); return
      fi
      bench="$(node "$M3_RUNNER" --bench "$ROW/m3-bench.m3bin" --reps 3 2>&1)"
      if [ $? -ne 0 ]; then
        echo "FAIL $name: --bench failed: $bench"; fail=$((fail+1)); return
      fi
      rm -f "$ROW/m3-bench.m3bin"
      case "$bench" in
        *"params=99"*"forward="*"ms"*) echo "PASS $name:${bench#m3bench:}"; pass=$((pass+1));;
        *) echo "FAIL $name: unexpected bench line [$bench]"; fail=$((fail+1));;
      esac
      ;;
    stagereject)
      # The loud-refusal row for a STAGING fixture (see the stagereject helper):
      # `core-libs/Staging.elm` is compiled WITH the fixture, because the desugar
      # names `Staging.splice` and an unresolved name would mask the real error.
      mod=$(module_name "$fixfile")
      ( cd "$CDIR" && QBE_ENTRY="$mod.main" timeout 120 node run.js "$CDIR/core-libs/Staging.elm" "$fixfile" "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      got="$(cat "$ROW/$name.reject.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got]"; fail=$((fail+1));;
      esac
      ;;
    givenreject)
      # The loud-refusal row for an A3 fixture that needs an AUX module in the
      # SAME group (see the givenreject helper): the source list is the row's
      # own ${CNAT[$i]} — the `letrow` plumbing — compiled TOGETHER, because
      # the ambiguity refusal names TWO modules and one file cannot hold two.
      mod=$(module_name "$fixfile")
      ( cd "$CDIR" && QBE_ENTRY="$mod.main" timeout 120 node run.js ${CNAT[$i]} "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      got="$(cat "$ROW/$name.reject.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got]"; fail=$((fail+1));;
      esac
      ;;
    midrun|midrun32)
      # The GREEN xmod rows (see the midrun helper): the group compiles, the
      # binary runs `<Mod>.main`, and stdout must equal the expected value on
      # the default heap AND under the churn arm. `midrun32` builds the same
      # group at QBE_WORDWIDTH=32, so the row proves the imported layout does
      # not move with the value width.
      local srcs="" s
      for s in ${CNAT[$i]}; do
        srcs="$srcs ${s#"$ROOT"/}"
      done
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      local midbin
      if [ "$kind" = midrun32 ]; then
        midbin="$( QBE_WORDWIDTH=32 "$ROOT/tools/qbe/qbe-mk.sh" $srcs "$qname" "$ROW/$name.mid" \
                    2>"$ROW/$name.builderr" )" || midbin=""
      else
        midbin="$( "$ROOT/tools/qbe/qbe-mk.sh" $srcs "$qname" "$ROW/$name.mid" \
                    2>"$ROW/$name.builderr" )" || midbin=""
      fi
      if [ -z "$midbin" ] || [ ! -x "$midbin" ]; then
        echo "FAIL $name (mid build): $(tail -c 300 "$ROW/$name.builderr" 2>/dev/null)"
        fail=$((fail+1)); return
      fi
      got="$(timeout 60 "$midbin" "$qname" 2>&1)"
      if [ "$got" != "$exp" ]; then
        echo "FAIL $name (mid $qname): exp[$exp] got[$got]"; fail=$((fail+1)); return
      fi
      local churn
      churn="$(QBE_HEAP_MB=16 timeout 60 "$midbin" "$qname" 2>&1)"
      if [ "$churn" != "$exp" ]; then
        echo "FAIL $name (mid churn QBE_HEAP_MB=16): exp[$exp] got[$churn]"; fail=$((fail+1)); return
      fi
      echo "PASS $name (mid $qname) -> $got (churn identical)"; pass=$((pass+1))
      ;;
    midrefuse|midrefuse32)
      # The xmod rows' loud-refusal check (see the midrefuse helper): the
      # group is the Osier driver plus its user `.mid` modules, and the payload
      # must be an `err ` carrying the row's expected fragment. `midrefuse32`
      # compiles the SAME group at QBE_WORDWIDTH=32 — the width twin — so a
      # seat that moved with the word width would fail the row instead of
      # passing it.
      mod=$(module_name "$fixfile")
      if [ "$kind" = midrefuse32 ]; then
        ( cd "$CDIR" && QBE_WORDWIDTH=32 QBE_ENTRY="$mod.main" timeout 120 node run.js ${CNAT[$i]} "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      else
        ( cd "$CDIR" && QBE_ENTRY="$mod.main" timeout 120 node run.js ${CNAT[$i]} "$ROW/$name.reject.ssa" >/dev/null 2>&1 )
      fi
      got="$(cat "$ROW/$name.reject.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got]"; fail=$((fail+1));;
      esac
      ;;
    samefile)
      # The re-parseability row (see the stagesame helper): the fixture's SOURCE
      # must be byte-identical to expected/<exp>.txt.
      if cmp -s "$fixfile" "$FIX/expected/$exp.txt"; then
        echo "PASS $name: $(basename "$fixfile") is byte-identical to expected/$exp.txt"; pass=$((pass+1))
      else
        echo "FAIL $name: $(basename "$fixfile") differs from expected/$exp.txt"; fail=$((fail+1))
      fi
      ;;
    stagehook)
      # THE END-TO-END ROW (see the stagehook helper): one `--stage` invocation
      # produces the .ssa, then qbe + cc + run on THAT artifact — the value is
      # the staged program's behaviour, with the generator having run at compile
      # time inside the same process.
      read -r gen genfix <<< "$args"
      genfix="$FIX/$genfix.elm"
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$gen" "$CDIR/core-libs/Staging.elm" "$genfix" \
            -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
        echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
      fi
      if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
        echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
      fi
      got="$(timeout 60 "$ROW/$name.bin" "$qname" 2>&1)"
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (--stage $gen -> $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (--stage $gen -> $qname): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    stagetext)
      # THE TEXTUAL ROW (see the stagetext helper): the module the hook WROTE is
      # byte-identical to the hand-written twin.  The compile must ALSO have
      # succeeded, so this row cannot be green while the program it wrote is
      # broken.
      read -r gen genfix <<< "$args"
      genfix="$FIX/$genfix.elm"
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      twinmod=$(module_name "$FIX/$exp.elm")
      ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$gen" "$CDIR/core-libs/Staging.elm" "$genfix" \
            -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      staged="$ROW/$name.stage/$twinmod.elm"
      if [ ! -f "$staged" ]; then
        echo "FAIL $name: the hook wrote no $twinmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if cmp -s "$staged" "$FIX/$exp.elm"; then
        echo "PASS $name: the hook's $twinmod.elm is byte-identical to $exp.elm"; pass=$((pass+1))
      else
        diff -u "$FIX/$exp.elm" "$staged" >"$ROW/$name.diff" 2>&1 || true
        echo "FAIL $name: the hook's $twinmod.elm differs from $exp.elm (diff: $ROW/$name.diff)"; fail=$((fail+1))
      fi
      ;;
    stagedet)
      # THE DETERMINISM ROW (see the stagedet helper): two --stage runs, two
      # staging dirs, the same bytes (§9.7's obligation, now a gate row).
      read -r gen genfix <<< "$args"
      genfix="$FIX/$genfix.elm"
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      twinmod=$(module_name "$FIX/$exp.elm")
      for r in 1 2; do
        ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage$r" \
            timeout 300 node run.js --stage "$gen" "$CDIR/core-libs/Staging.elm" "$genfix" \
              -- "$fixfile" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
        rc=$?
        if [ ! -f "$ROW/$name.stage$r/$twinmod.elm" ]; then
          echo "FAIL $name: run $r wrote no $twinmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"
          fail=$((fail+1)); return
        fi
      done
      if cmp -s "$ROW/$name.stage1/$twinmod.elm" "$ROW/$name.stage2/$twinmod.elm"; then
        echo "PASS $name: two --stage runs wrote byte-identical $twinmod.elm"; pass=$((pass+1))
      else
        echo "FAIL $name: two --stage runs DISAGREE on $twinmod.elm"; fail=$((fail+1))
      fi
      ;;
    stagerefuse)
      # THE LOUD-REFUSAL ROW (see the stagerefuse helper): the fixture's own
      # `.emit` answers text the build must refuse, and the payload must carry
      # the expected words.  The stage-2 program is the trivial
      # stagehook_plain.elm, so the only error in the group is the generated
      # text's.
      gen="$(module_name "$fixfile").emit"
      ( cd "$CDIR" && QBE_ENTRY=StageHookPlain.main OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$gen" "$CDIR/core-libs/Staging.elm" "$fixfile" \
            -- "$FIX/stagehook_plain.elm" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      got="$(cat "$ROW/$name.ssa" 2>/dev/null || true)"
      case "$got" in
        err*"$exp"*) echo "PASS $name: $got"; pass=$((pass+1));;
        *) echo "FAIL $name: expected err containing [$exp], got [$got] (exit $rc)"; fail=$((fail+1));;
      esac
      ;;
    stagetypes)
      # THE REPORTING ROW (see the stagetypes helper): one `--stage` invocation
      # with the flag ON writes the sidecar AND the stage dir's M1Types.elm; both
      # are pinned byte for byte, so the JSON text has exactly one producer.
      read -r gen genfix <<< "$args"
      genfix="$FIX/$genfix.elm"
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && OSIER_TYPES_OUT=1 QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$gen" "$CDIR/core-libs/Staging.elm" "$genfix" \
            -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if [ ! -f "$ROW/$name.ssa.types.json" ]; then
        echo "FAIL $name: OSIER_TYPES_OUT=1 wrote no $name.ssa.types.json"; fail=$((fail+1)); return
      fi
      if [ ! -f "$ROW/$name.stage/M1Types.elm" ]; then
        echo "FAIL $name: the hook wrote no M1Types.elm in the stage dir"; fail=$((fail+1)); return
      fi
      if ! cmp -s "$ROW/$name.ssa.types.json" "$FIX/expected/$exp.types.json"; then
        diff -u "$FIX/expected/$exp.types.json" "$ROW/$name.ssa.types.json" >"$ROW/$name.types.diff" 2>&1 || true
        echo "FAIL $name: the sidecar differs from expected/$exp.types.json (diff: $ROW/$name.types.diff)"; fail=$((fail+1)); return
      fi
      if cmp -s "$ROW/$name.stage/M1Types.elm" "$FIX/expected/$exp.M1Types.elm"; then
        echo "PASS $name: the sidecar and the stage dir's M1Types.elm are byte-identical to expected/$exp.*"; pass=$((pass+1))
      else
        diff -u "$FIX/expected/$exp.M1Types.elm" "$ROW/$name.stage/M1Types.elm" >"$ROW/$name.m1types.diff" 2>&1 || true
        echo "FAIL $name: M1Types.elm differs from expected/$exp.M1Types.elm (diff: $ROW/$name.m1types.diff)"; fail=$((fail+1))
      fi
      ;;
    stageinterp)
      # THE STAGED PATH END TO END (see the stagedinterp helper): one `--stage`
      # invocation over the DSL and the static programs, then qbe + cc + run on
      # the .ssa it produced.  The stage-2 program is the fixture, which imports
      # only the generated module; the stage-1 list is the DSL, the programs and
      # the generator (plus H1a's lib, which the generator imports).
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$SI_GEN" "$CDIR/core-libs/Staging.elm" \
            "$SI/StagedDsl.elm" "$SI/StagedPrograms.elm" "$SI/StagedGen.elm" \
            -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
        echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
      fi
      if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
        echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
      fi
      got="$(timeout 120 "$ROW/$name.bin" "$qname" 2>&1)"
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (--stage $SI_GEN -> $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (--stage $SI_GEN -> $qname): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    stageinterpdet)
      # THE DETERMINISM ROW (see the stagedinterpdet helper): two `--stage` runs,
      # two staging dirs, the same generated bytes (§9.7's obligation).
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      genmod="$exp"
      for r in 1 2; do
        ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage$r" \
            timeout 300 node run.js --stage "$SI_GEN" "$CDIR/core-libs/Staging.elm" \
              "$SI/StagedDsl.elm" "$SI/StagedPrograms.elm" "$SI/StagedGen.elm" \
              -- "$fixfile" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
        rc=$?
        if [ ! -f "$ROW/$name.stage$r/$genmod.elm" ]; then
          echo "FAIL $name: run $r wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"
          fail=$((fail+1)); return
        fi
      done
      if cmp -s "$ROW/$name.stage1/$genmod.elm" "$ROW/$name.stage2/$genmod.elm"; then
        echo "PASS $name: two --stage runs wrote byte-identical $genmod.elm"; pass=$((pass+1))
      else
        echo "FAIL $name: two --stage runs DISAGREE on $genmod.elm"; fail=$((fail+1))
      fi
      ;;
    stageinterptext)
      # THE ROW-STORY ROW (see the stagedinterptext helper): the module the hook
      # WROTE must be byte-identical to expected/<expfile>.txt.  This is the
      # residual text itself, so a variable that stopped being named by its row
      # label is a RED row even when both paths still agree on values.
      read -r genmod expfile <<< "$args"
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$SI_GEN" "$CDIR/core-libs/Staging.elm" \
            "$SI/StagedDsl.elm" "$SI/StagedPrograms.elm" "$SI/StagedGen.elm" \
            -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      staged="$ROW/$name.stage/$genmod.elm"
      if [ ! -f "$staged" ]; then
        echo "FAIL $name: the hook wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if cmp -s "$staged" "$FIX/expected/$expfile.txt"; then
        echo "PASS $name: the hook's $genmod.elm is byte-identical to expected/$expfile.txt (the residual's variable names are the row labels)"; pass=$((pass+1))
      else
        diff -u "$FIX/expected/$expfile.txt" "$staged" >"$ROW/$name.diff" 2>&1 || true
        echo "FAIL $name: the hook's $genmod.elm differs from expected/$expfile.txt (diff: $ROW/$name.diff)"; fail=$((fail+1))
      fi
      ;;
    stagedtyped)
      # THE TYPED PATH (L1c).  One `--stage` invocation of the TYPED generator
      # over the same DSL and programs; $args selects the property:
      #   (empty)              end to end: the staged module's values
      #   text <mod> <exp>     the residual module is pinned byte for byte
      #   open <substr>        an OPEN program is refused at stage 1, and the
      #                        payload carries the generator's own words
      mode="${args%% *}"
      rest="${args#"$mode"}"; rest="${rest# }"
      gen="$SI_TYPED_GEN"
      srcs="$SI_TYPED_SRC"
      if [ "$mode" = "open" ]; then
        gen="$SI_TYPED_OPEN_GEN"
        srcs="$srcs $SI/StagedTypedOpenGen.elm"
      fi
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      # `det` runs its OWN two invocations below (the shape the raw
      # `stageinterpdet` row has): this unconditional run writes a staging dir
      # det never reads, so running it there would be a third `--stage` per gate.
      if [ "$mode" != "det" ]; then
        ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
            timeout 300 node run.js --stage "$gen" $srcs \
              -- "$fixfile" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
        rc=$?
      fi
      if [ "$mode" = "open" ]; then
        got="$(cat "$ROW/$name.ssa" 2>/dev/null || true)"
        case "$got" in
          err*"$rest"*) echo "PASS $name: $got"; pass=$((pass+1));;
          *) echo "FAIL $name: expected an err containing [$rest], got [$got] (exit $rc)"; fail=$((fail+1));;
        esac
        return
      fi
      # `det` comes BEFORE the rc/`.ssa` checks: it made no unconditional run,
      # so neither `rc` nor `$name.ssa` exists for it (and `set -u` would take
      # the row out with no verdict at all).
      if [ "$mode" = "det" ]; then
        read -r genmod <<< "$rest"
        for r in 1 2; do
          ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage$r" \
              timeout 300 node run.js --stage "$gen" $srcs \
                -- "$fixfile" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
          rc=$?
          if [ ! -f "$ROW/$name.stage$r/$genmod.elm" ]; then
            echo "FAIL $name: run $r wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"
            fail=$((fail+1)); return
          fi
        done
        if cmp -s "$ROW/$name.stage1/$genmod.elm" "$ROW/$name.stage2/$genmod.elm"; then
          echo "PASS $name: two --stage runs wrote byte-identical $genmod.elm"; pass=$((pass+1))
        else
          echo "FAIL $name: two --stage runs DISAGREE on $genmod.elm"; fail=$((fail+1))
        fi
        return
      fi
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the typed staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if [ "$mode" = "text" ]; then
        read -r genmod expfile <<< "$rest"
        staged="$ROW/$name.stage/$genmod.elm"
        if [ ! -f "$staged" ]; then
          echo "FAIL $name: the hook wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.log")"
          fail=$((fail+1)); return
        fi
        if cmp -s "$staged" "$FIX/expected/$expfile.txt"; then
          echo "PASS $name: the typed residual $genmod.elm is byte-identical to expected/$expfile.txt"; pass=$((pass+1))
        else
          echo "FAIL $name: the typed residual $genmod.elm differs from expected/$expfile.txt (diff: $ROW/$name.text.diff)"; fail=$((fail+1))
          diff -u "$FIX/expected/$expfile.txt" "$staged" >"$ROW/$name.text.diff" 2>&1 || true
        fi
        return
      fi
      if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
        echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
      fi
      if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
        echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
      fi
      got="$(timeout 120 "$ROW/$name.bin" "$qname" 2>&1)"
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (--stage $gen -> $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (--stage $gen -> $qname): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    linksstage)
      # LINKS VIA STAGING U1 (see the linkstab helper): the route list generates
      # the Links record through the `--stage` hook and stage 2 re-typechecks it.
      # $args selects the property:
      #   (empty)              end to end: the staged program's values
      #   text <mod> <exp>     the residual module is pinned byte for byte
      #   det <mod>            two runs write byte-identical text
      #   refuse <substr>      the build is refused, payload carries <substr>
      mode="${args%% *}"
      rest="${args#"$mode"}"; rest="${rest# }"
      # `refuse` rows drive the FIXTURE's own `.emit` (a deliberately wrong
      # generator) and compile the ordinary consumer as stage 2, so the refusal
      # is measured at the licence's door, not at the example's.
      if [ "$mode" = "refuse" ]; then
        gen="$(module_name "$fixfile").emit"
        srcs="$LS_SRC $fixfile"
        stage2="$LS/LinksMain.elm"
        qname="$(module_name "$LS/LinksMain.elm").$fn"
      else
        gen="$LS_GEN"
        srcs="$LS_SRC"
        stage2="$fixfile"
        qname="$(module_name "$fixfile").$fn"
      fi
      # `det` runs its OWN two invocations below (the shape the raw and typed
      # determinism rows have): this unconditional run writes a staging dir det
      # never reads, so running it there would be a third `--stage` per gate.
      if [ "$mode" != "det" ]; then
        ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage" \
            timeout 300 node run.js --stage "$gen" $srcs \
              -- "$LS/LinksDsl.elm" "$stage2" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
        rc=$?
      fi
      if [ "$mode" = "refuse" ]; then
        got="$(cat "$ROW/$name.ssa" 2>/dev/null || true)"
        case "$got" in
          err*"$rest"*) echo "PASS $name: $got"; pass=$((pass+1));;
          *) echo "FAIL $name: expected an err containing [$rest], got [$got] (exit $rc)"; fail=$((fail+1));;
        esac
        return
      fi
      # `det` comes BEFORE the rc/.ssa checks: it made no unconditional run, so
      # neither `rc` nor `$name.ssa` exists for it (and `set -u` would take the
      # row out with no verdict at all).
      if [ "$mode" = "det" ]; then
        read -r genmod <<< "$rest"
        for r in 1 2; do
          ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.stage$r" \
              timeout 300 node run.js --stage "$gen" $srcs \
                -- "$LS/LinksDsl.elm" "$stage2" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
          rc=$?
          if [ ! -f "$ROW/$name.stage$r/$genmod.elm" ]; then
            echo "FAIL $name: run $r wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"
            fail=$((fail+1)); return
          fi
        done
        if cmp -s "$ROW/$name.stage1/$genmod.elm" "$ROW/$name.stage2/$genmod.elm"; then
          echo "PASS $name: two --stage runs wrote byte-identical $genmod.elm"; pass=$((pass+1))
        else
          echo "FAIL $name: two --stage runs DISAGREE on $genmod.elm"; fail=$((fail+1))
        fi
        return
      fi
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the links staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if [ "$mode" = "text" ]; then
        read -r genmod expfile <<< "$rest"
        staged="$ROW/$name.stage/$genmod.elm"
        if [ ! -f "$staged" ]; then
          echo "FAIL $name: the hook wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.log")"
          fail=$((fail+1)); return
        fi
        if cmp -s "$staged" "$FIX/expected/$expfile.txt"; then
          echo "PASS $name: the generated $genmod.elm is byte-identical to expected/$expfile.txt"; pass=$((pass+1))
        else
          diff -u "$FIX/expected/$expfile.txt" "$staged" >"$ROW/$name.text.diff" 2>&1 || true
          echo "FAIL $name: the generated $genmod.elm differs from expected/$expfile.txt (diff: $ROW/$name.text.diff)"; fail=$((fail+1))
        fi
        return
      fi
      if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
        echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
      fi
      if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
        echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
      fi
      got="$(timeout 120 "$ROW/$name.bin" "$qname" 2>&1)"
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (--stage $gen -> $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (--stage $gen -> $qname): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    routerstage)
      # ROUTERGEN U1 (see the routerstab helper): `Routes.routes` is a value and
      # the handlers' request records come from the checker's report.  $args:
      #   app    plain compile of Routes.elm + App.elm, then qbe + cc + run —
      #          NO `--stage`, NO compile group (the corpus set stays put).
      #   types  inv 1 of the two-invocation driver: OSIER_TYPES_OUT=1 over the
      #          same two sources writes `<out>.ssa.types.json` AND
      #          `$OSIER_STAGE_DIR/M1Types.elm`; both pinned byte for byte, and
      #          the stage-2 program is the trivial stagehook_gen's twin.
      #   main   BOTH invocations, then qbe + cc + run (U2's end-to-end row).
      #   text <mod> <exp>  both invocations, then the generated module pinned
      #          byte for byte against expected/<exp>.txt.
      mode="${args%% *}"
      rest="${args#"$mode"}"; rest="${rest# }"
      if [ "$mode" = "app" ]; then
        ( cd "$CDIR" && QBE_ENTRY=App.main \
            timeout 300 node run.js $RSA_APP "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
        rc=$?
        if [ "$rc" -ne 0 ]; then
          echo "FAIL $name: the plain compile exited $rc: $(tail -c 300 "$ROW/$name.log")"
          fail=$((fail+1)); return
        fi
        case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
          "err "*) echo "FAIL $name: the compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
        esac
        if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
          echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
        fi
        if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
          echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
        fi
        got="$(timeout 120 "$ROW/$name.bin" App.main 2>&1)"
        if [ "$got" = "$exp" ]; then
          echo "PASS $name (App.main) -> $got"; pass=$((pass+1))
        else
          echo "FAIL $name (App.main): exp[$exp] got[$got]"; fail=$((fail+1))
        fi
        return
      fi
      if [ "$mode" = "refuse" ] || [ "$mode" = "refuse1" ]; then
        # THE NEGATIVE ROWS: the fixture is a ROUTE LIST whose module is
        # `Routes` (the name RouterGen imports), paired with the example's
        # App.elm, so the defect is in the data the generator reads.  Invocation
        # 1 is the ordinary report; invocation 2 runs RouterGen over the fixture
        # and stage 2 re-parses whatever it emitted.  `refuse1` is the stage-1
        # door (the generator answered a sentence, not a module), so it also
        # requires that NO generated module exists.
        read -r rfix want <<< "$rest"
        rfile="$FIX/$rfix"
        ( cd "$CDIR" && OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR="$ROW/$name.s1" \
            timeout 300 node run.js --stage "$STAGE_GEN" "$CDIR/core-libs/Staging.elm" "$FIX/stagehook_gen.elm" \
              -- "$rfile" "$RSA/App.elm" "$ROW/$name.inv1.ssa" ) >"$ROW/$name.inv1.log" 2>&1
        rc=$?
        if [ "$rc" -ne 0 ] || [ ! -f "$ROW/$name.s1/M1Types.elm" ]; then
          echo "FAIL $name: the report invocation failed (exit $rc): $(tail -c 300 "$ROW/$name.inv1.log")"
          fail=$((fail+1)); return
        fi
        ( cd "$CDIR" && QBE_ENTRY=App.main OSIER_STAGE_DIR="$ROW/$name.s2" \
            timeout 300 node run.js --stage "$RSA_GEN" "$CDIR/core-libs/Staging.elm" "$ROW/$name.s1/M1Types.elm" \
              "$rfile" "$RSA/RouterGen.elm" \
              -- "$rfile" "$RSA/App.elm" "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
        rc=$?
        got="$(cat "$ROW/$name.ssa" 2>/dev/null || true)"
        case "$got" in
          err*"$want"*)
            if [ "$mode" = "refuse1" ] && [ -f "$ROW/$name.s2/RouterEmit.elm" ]; then
              echo "FAIL $name: stage 1 should have stopped before writing a module, but $name.s2/RouterEmit.elm exists"
              fail=$((fail+1)); return
            fi
            if [ "$mode" = "refuse" ] && [ ! -f "$ROW/$name.s2/RouterEmit.elm" ]; then
              echo "FAIL $name: the refusal is not stage 2's — no $name.s2/RouterEmit.elm was written"
              fail=$((fail+1)); return
            fi
            echo "PASS $name: $got"; pass=$((pass+1));;
          *) echo "FAIL $name: expected an err containing [$want], got [$got] (exit $rc)"; fail=$((fail+1));;
        esac
        return
      fi
      if [ "$mode" = "det" ]; then
        # DETERMINISM: ONE report, TWO invocation-2 runs into their own stage
        # dirs, then the two generated modules compared byte for byte.  Emit
        # reads no clock, no environment and no file, so any difference here is
        # a generator that is not a pure function of its two inputs.
        read -r genmod <<< "$rest"
        ( cd "$CDIR" && OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR="$ROW/$name.s1" \
            timeout 300 node run.js --stage "$STAGE_GEN" "$CDIR/core-libs/Staging.elm" "$FIX/stagehook_gen.elm" \
              -- "$RSA/Routes.elm" "$RSA/App.elm" "$ROW/$name.inv1.ssa" ) >"$ROW/$name.inv1.log" 2>&1
        rc=$?
        if [ "$rc" -ne 0 ] || [ ! -f "$ROW/$name.s1/M1Types.elm" ]; then
          echo "FAIL $name: the report invocation failed (exit $rc): $(tail -c 300 "$ROW/$name.inv1.log")"
          fail=$((fail+1)); return
        fi
        for r in a b; do
          ( cd "$CDIR" && QBE_ENTRY=RouterMain.main OSIER_STAGE_DIR="$ROW/$name.s2$r" \
              timeout 300 node run.js --stage "$RSA_GEN" "$CDIR/core-libs/Staging.elm" "$ROW/$name.s1/M1Types.elm" \
                "$RSA/Routes.elm" "$RSA/RouterGen.elm" \
                -- "$RSA/Routes.elm" "$RSA/App.elm" "$RSA/RouterMain.elm" "$ROW/$name.$r.ssa" ) >"$ROW/$name.$r.log" 2>&1
          rc=$?
          if [ "$rc" -ne 0 ] || [ ! -f "$ROW/$name.s2$r/$genmod.elm" ]; then
            echo "FAIL $name: run $r wrote no $genmod.elm (exit $rc): $(tail -c 300 "$ROW/$name.$r.log")"
            fail=$((fail+1)); return
          fi
        done
        if cmp -s "$ROW/$name.s2a/$genmod.elm" "$ROW/$name.s2b/$genmod.elm"; then
          echo "PASS $name: two --stage runs wrote byte-identical $genmod.elm"; pass=$((pass+1))
        else
          echo "FAIL $name: two --stage runs DISAGREE on $genmod.elm"; fail=$((fail+1))
        fi
        return
      fi
      if [ "$mode" = "main" ] || [ "$mode" = "text" ] || [ "$mode" = "oracle" ]; then
        # THE TWO-INVOCATION DRIVER (D3), and the reason it is two: M1Types.elm
        # is written AFTER stage 1 has typechecked its source list, so importing
        # it in the invocation that produces it is refused.  Invocation 1 writes
        # the report with the dummy generator and the flag ON; invocation 2 runs
        # RouterGen.emit over that report with the flag OFF, and its stage 2
        # re-parses and re-typechecks the generated module beside the consumer.
        ( cd "$CDIR" && OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR="$ROW/$name.s1" \
            timeout 300 node run.js --stage "$STAGE_GEN" "$CDIR/core-libs/Staging.elm" "$FIX/stagehook_gen.elm" \
              -- $RSA_APP "$ROW/$name.inv1.ssa" ) >"$ROW/$name.inv1.log" 2>&1
        rc=$?
        if [ "$rc" -ne 0 ]; then
          echo "FAIL $name: invocation 1 (the report) exited $rc: $(tail -c 300 "$ROW/$name.inv1.log")"
          fail=$((fail+1)); return
        fi
        case "$(head -c 4 "$ROW/$name.inv1.ssa" 2>/dev/null)" in
          "err "*) echo "FAIL $name: the report invocation refused: $(cat "$ROW/$name.inv1.ssa")"; fail=$((fail+1)); return;;
        esac
        if [ ! -f "$ROW/$name.s1/M1Types.elm" ]; then
          echo "FAIL $name: invocation 1 wrote no M1Types.elm"; fail=$((fail+1)); return
        fi
        if [ "$mode" = "oracle" ]; then
          # The oracle row compiles the hand-written twin in the SAME stage-2
          # group as the generated module, so `RouterOracle` can import it and
          # compare the two derivations in one binary.
          qname="RouterOracle.main"
          stage2="$RSA/Routes.elm $RSA/App.elm $RSA/RouterOracle.elm"
        else
          qname="RouterMain.main"
          stage2="$RSA/Routes.elm $RSA/App.elm $RSA/RouterMain.elm"
        fi
        ( cd "$CDIR" && QBE_ENTRY="$qname" OSIER_STAGE_DIR="$ROW/$name.s2" \
            timeout 300 node run.js --stage "$RSA_GEN" "$CDIR/core-libs/Staging.elm" "$ROW/$name.s1/M1Types.elm" \
              "$RSA/Routes.elm" "$RSA/RouterGen.elm" \
              -- $stage2 "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
        rc=$?
        if [ "$rc" -ne 0 ]; then
          echo "FAIL $name: invocation 2 exited $rc: $(tail -c 300 "$ROW/$name.log")"
          fail=$((fail+1)); return
        fi
        case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
          "err "*) echo "FAIL $name: the generated module was refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
        esac
        if [ "$mode" = "text" ]; then
          read -r genmod expfile <<< "$rest"
          staged="$ROW/$name.s2/$genmod.elm"
          if [ ! -f "$staged" ]; then
            echo "FAIL $name: the hook wrote no $genmod.elm: $(tail -c 300 "$ROW/$name.log")"
            fail=$((fail+1)); return
          fi
          if cmp -s "$staged" "$FIX/expected/$expfile.txt"; then
            echo "PASS $name: the generated $genmod.elm is byte-identical to expected/$expfile.txt"; pass=$((pass+1))
          else
            diff -u "$FIX/expected/$expfile.txt" "$staged" >"$ROW/$name.text.diff" 2>&1 || true
            echo "FAIL $name: the generated $genmod.elm differs from expected/$expfile.txt (diff: $ROW/$name.text.diff)"; fail=$((fail+1))
          fi
          return
        fi
        if ! "$ROOT/vendor/qbe/qbe" "$ROW/$name.ssa" > "$ROW/$name.s" 2>"$ROW/$name.qbeerr"; then
          echo "FAIL $name: qbe: $(head -c 200 "$ROW/$name.qbeerr")"; fail=$((fail+1)); return
        fi
        if ! cc "$ROW/$name.s" -o "$ROW/$name.bin" -lc 2>"$ROW/$name.ccerr"; then
          echo "FAIL $name: cc: $(head -c 200 "$ROW/$name.ccerr")"; fail=$((fail+1)); return
        fi
        got="$(timeout 120 "$ROW/$name.bin" "$qname" 2>&1)"
        if [ "$got" = "$exp" ]; then
          echo "PASS $name (--stage $RSA_GEN -> $qname) -> $got"; pass=$((pass+1))
        else
          echo "FAIL $name (--stage $RSA_GEN -> $qname): exp[$exp] got[$got]"; fail=$((fail+1))
        fi
        return
      fi
      # `types`: ONE `--stage` invocation, flag ON, its own stage dir.  The
      # stage-1 generator is the dummy `StageHookGen.emit` (it emits an unrelated
      # module), so the only thing this invocation is FOR is the report the
      # stage-2 group's holes close into.
      ( cd "$CDIR" && OSIER_TYPES_OUT=1 QBE_ENTRY=App.main OSIER_STAGE_DIR="$ROW/$name.stage" \
          timeout 300 node run.js --stage "$STAGE_GEN" "$CDIR/core-libs/Staging.elm" "$FIX/stagehook_gen.elm" \
            -- $RSA_APP "$ROW/$name.ssa" ) >"$ROW/$name.log" 2>&1
      rc=$?
      if [ "$rc" -ne 0 ]; then
        echo "FAIL $name: the --stage invocation exited $rc: $(tail -c 300 "$ROW/$name.log")"
        fail=$((fail+1)); return
      fi
      case "$(head -c 4 "$ROW/$name.ssa" 2>/dev/null)" in
        "err "*) echo "FAIL $name: the staged compile refused: $(cat "$ROW/$name.ssa")"; fail=$((fail+1)); return;;
      esac
      if [ ! -f "$ROW/$name.ssa.types.json" ]; then
        echo "FAIL $name: OSIER_TYPES_OUT=1 wrote no $name.ssa.types.json"; fail=$((fail+1)); return
      fi
      if [ ! -f "$ROW/$name.stage/M1Types.elm" ]; then
        echo "FAIL $name: the hook wrote no M1Types.elm in the stage dir"; fail=$((fail+1)); return
      fi
      if ! cmp -s "$ROW/$name.ssa.types.json" "$FIX/expected/$exp.types.json"; then
        diff -u "$FIX/expected/$exp.types.json" "$ROW/$name.ssa.types.json" >"$ROW/$name.types.diff" 2>&1 || true
        echo "FAIL $name: the sidecar differs from expected/$exp.types.json (diff: $ROW/$name.types.diff)"; fail=$((fail+1)); return
      fi
      if cmp -s "$ROW/$name.stage/M1Types.elm" "$FIX/expected/$exp.M1Types.elm"; then
        echo "PASS $name: the sidecar and the stage dir's M1Types.elm are byte-identical to expected/$exp.*"; pass=$((pass+1))
      else
        diff -u "$FIX/expected/$exp.M1Types.elm" "$ROW/$name.stage/M1Types.elm" >"$ROW/$name.m1types.diff" 2>&1 || true
        echo "FAIL $name: M1Types.elm differs from expected/$exp.M1Types.elm (diff: $ROW/$name.m1types.diff)"; fail=$((fail+1))
      fi
      ;;
    expand)
      # The expansion-step row (see the expandrow helper): expand ONE fixture and
      # require the text to match expected/.  stdout goes to a FILE, not to a
      # command substitution, because `$( )` would strip the trailing newlines
      # the byte comparison is about.
      if "$ROOT/tools/elm-make-expanded.sh" print "$CDIR" "$fixfile" \
          >"$ROW/$name.expand.out" 2>"$ROW/$name.expand.err"; then
        if cmp -s "$ROW/$name.expand.out" "$EXPAND_FIX/$exp"; then
          echo "PASS $name: $(basename "$fixfile") expands to $exp byte-identically"; pass=$((pass+1))
        else
          echo "FAIL $name: expanded text differs from $exp (diff: $ROW/$name.expand.diff)"; fail=$((fail+1))
          diff -u "$EXPAND_FIX/$exp" "$ROW/$name.expand.out" >"$ROW/$name.expand.diff" 2>&1 || true
        fi
      else
        echo "FAIL $name: the expansion step failed: $(head -c 300 "$ROW/$name.expand.err" 2>/dev/null)"; fail=$((fail+1))
      fi
      ;;
    natproc)
      # The PROCESS-shaped native row (see the intproc helper): exit status and
      # the two streams compared SEPARATELY, so a row can pin a signal death.
      bin="$(cat "$OUT/nat/$i.binpath" 2>/dev/null || true)"
      if [ -z "$bin" ] || [ ! -x "$bin" ]; then
        echo "FAIL $name (native build): $(head -c 200 "$OUT/nat/$i.builderr" 2>/dev/null || echo 'no build output')"
        fail=$((fail+1)); return
      fi
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      want_st="${exp%%|*}"
      rest="${exp#*|}"
      want_out="${rest%%|*}"
      want_err="${rest#*|}"
      ulimit -c 0 2>/dev/null || true
      exec 3>&2
      exec 2>"$ROW/$name.shellstderr"
      ( timeout 60 "$bin" "$qname" $args >"$ROW/$name.out" 2>"$ROW/$name.err" )
      got_st=$?
      exec 2>&3 3>&-
      got_out="$(cat "$ROW/$name.out")"
      # timeout(1) reports the CORE-DUMP bit on ITS OWN stderr ("the monitored
      # command dumped core").  The kernel sets WCOREDUMP for any death by a
      # coredump signal even under `ulimit -c 0`, so a row that pins a signal
      # death would otherwise be comparing timeout's notice, not the program's
      # stream.  Drop exactly that one line — timeout never writes any other.
      got_err="$(sed -e '/^timeout: the monitored command dumped core$/d' "$ROW/$name.err")"
      if [ "$got_st" = "$want_st" ] && [ "$got_out" = "$want_out" ] && [ "$got_err" = "$want_err" ]; then
        echo "PASS $name (native $qname $args) -> rc $got_st out[$got_out] err[$got_err]"; pass=$((pass+1))
      else
        echo "FAIL $name (native $qname $args): exp rc $want_st out[$want_out] err[$want_err], got rc $got_st out[$got_out] err[$got_err]"; fail=$((fail+1))
      fi
      ;;
    nat*)
      # The native row (P7; the ONLY execution model since P8): the binary
      # PHASE 2.5 built from this row's own sources must produce the pinned
      # expected value.  `timeout` guards the
      # run exactly like qbe-check.sh: a miscompile that loops must fail
      # loudly here, not wedge the gate.
      bin="$(cat "$OUT/nat/$i.binpath" 2>/dev/null || true)"
      if [ -z "$bin" ] || [ ! -x "$bin" ]; then
        echo "FAIL $name (native build): $(head -c 200 "$OUT/nat/$i.builderr" 2>/dev/null || echo 'no build output')"
        fail=$((fail+1)); return
      fi
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      if [ "$kind" = natpipe ]; then
        # A SLOW PRODUCER, not a file: the pipe is empty on the first read, so
        # the readFile leaf suspends on EAGAIN and completes on the poll.  The
        # producer writes "he" at once and holds its end open >= 50 ms, so the
        # reader cannot see EOF before data (see `readpipe`'s header).
        got="$( ( printf 'he'; sleep 0.05; printf 'llo' ) | timeout 60 "$bin" "$qname" 2>&1)"
      elif [ "$kind" = natio ]; then
        got="$(timeout 60 "$bin" "$qname" < "$FIX/input/$stdin" 2>&1)"
      else
        got="$(timeout 60 "$bin" "$qname" $args 2>&1)"
      fi
      if [ "$got" = "$exp" ]; then
        echo "PASS $name (native $qname $args) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (native $qname $args): exp[$exp] got[$got]"; fail=$((fail+1))
      fi
      ;;
    jsrun)
      # THE JS/WASM ARM'S ROW (J4/J6): the artifact PHASE 2b compiled from this
      # row's own sources at `OSIER_BACKEND=js QBE_WORDWIDTH=32`, run by node,
      # must print the SAME pinned expected value its natrun twin checks.  The
      # entry is baked into the artifact at compile time (QBE_ENTRY), so there is
      # no argv — this arm pins exactly the no-arg rows the sweep measured.  A
      # front-end refusal left "err <msg>" in the .js: report it here rather
      # than letting `node` answer a SyntaxError.  stdout is compared (the
      # sweep's verdict) and stderr is shown on a FAIL, where the js host's
      # named no-wasm/depth diagnostics land.
      jsfile="$outfile"
      if [ ! -f "$jsfile" ]; then
        echo "FAIL $name (js build): no artifact at $jsfile"; fail=$((fail+1)); return
      fi
      if head -c 4 "$jsfile" | grep -q '^err '; then
        echo "FAIL $name (js compile): $(cat "$jsfile")"; fail=$((fail+1)); return
      fi
      # THE ARM'S OWN INSTRUMENT, once per gate run on its first row: the w32
      # boundary probe instantiates THIS artifact and checks the marshalling
      # surface (22 named properties).  The rows prove the answers; the probe
      # proves the ABI they are marshalled through, which a row with a small
      # fixture never touches.  A count change is a deliberate edit in the probe
      # file, and this line moves with it.
      if [ "$i" -eq "$JS_FIRST" ]; then
        if ! timeout 60 node "$ROOT/tools/wasm/w32-boundary-probe.js" "$jsfile" \
               >"$ROW/$name.probe.out" 2>&1 || \
           ! grep -qx 'PROBE PASS 25/25' "$ROW/$name.probe.out"; then
          # The probe's OWN verdict lines, else its first line: a property that
          # went red names itself here, and a probe that could not run at all
          # (a missing file, a broken artifact) is reported by its head, not by
          # the last line of a node stack.
          pmsg="$(grep -E '^(FAIL|PROBE FAIL)' "$ROW/$name.probe.out" 2>/dev/null | tr '\n' ' ')"
          [ -n "$pmsg" ] || pmsg="$(head -n 1 "$ROW/$name.probe.out" 2>/dev/null)"
          echo "FAIL $name (js boundary probe): $pmsg"; fail=$((fail+1)); return
        fi
      fi
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      # CWD IS THE NATIVE ARM'S: the effect rows address their inputs
      # repo-relative (`tests/elm-fixtures/input/...`), so they only answer their
      # pins from `$ROOT`.  No row here reads a path relative to `$CDIR`.
      ( cd "$ROOT" && timeout 60 node "$jsfile" >"$ROW/$name.js.out" 2>"$ROW/$name.js.err" ); jsrc=$?
      got="$(cat "$ROW/$name.js.out")"
      if [ "$jsrc" -eq 0 ] && [ "$got" = "$exp" ]; then
        echo "PASS $name (js $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (js $qname): exp[$exp] got[$got] rc=$jsrc err[$(head -c 200 "$ROW/$name.js.err" 2>/dev/null)]"; fail=$((fail+1))
      fi
      ;;
    jsfallback)
      # THE WASM2JS FALLBACK'S ROW (U4b): the SAME artifact as the jsrun twin,
      # but run on the host's NO-WEBASSEMBLY path.  The sidecar is built here
      # with `tools/wasm/wasm-fallback.sh` (deterministic — W5b cmp-proved it)
      # at the name the host derives from `__filename`
      # (`<artifact minus .js>.fallback.js`, i.e. beside it in $OUT/js), and the
      # artifact is then run with `OSIER_NO_WASM=1` — the env var the host
      # reads.  On that path the sidecar is REQUIRED, so a failed build or a
      # broken sidecar is a named FAIL here, never a silent fall-back to wasm.
      jsfile="$outfile"
      if [ ! -f "$jsfile" ]; then
        echo "FAIL $name (jsfallback build): no artifact at $jsfile"; fail=$((fail+1)); return
      fi
      if head -c 4 "$jsfile" | grep -q '^err '; then
        echo "FAIL $name (jsfallback compile): $(cat "$jsfile")"; fail=$((fail+1)); return
      fi
      side="${jsfile%.js}.fallback.js"
      if ! timeout 120 bash "$ROOT/tools/wasm/wasm-fallback.sh" "$jsfile" \
             >"$ROW/$name.fb.build" 2>&1; then
        echo "FAIL $name (jsfallback build): $(tail -c 300 "$ROW/$name.fb.build")"; fail=$((fail+1)); return
      fi
      if [ ! -f "$side" ]; then
        echo "FAIL $name (jsfallback build): the tool wrote no sidecar at $side"; fail=$((fail+1)); return
      fi
      # THE ARM'S OWN LIVENESS PROBE, once per gate run on its first row: with
      # the sidecar ABSENT the artifact must refuse loudly and print NOTHING.
      # If `OSIER_NO_WASM=1` ever stopped being honoured the artifact would take
      # the wasm path, print the right value and every row here would be a false
      # green — this is the check that makes that impossible.
      if [ "$i" -eq "$JSFB_FIRST" ]; then
        rm -f "$side"
        ( cd "$CDIR" && OSIER_NO_WASM=1 timeout 60 node "$jsfile" \
            >"$ROW/$name.probe.out" 2>"$ROW/$name.probe.err" ); prc=$?
        pout="$(cat "$ROW/$name.probe.out")"
        if [ "$prc" -eq 0 ] || [ -n "$pout" ] || \
           ! grep -q 'no WebAssembly and no wasm2js fallback sidecar' "$ROW/$name.probe.err"; then
          echo "FAIL $name (jsfallback self-test): with no sidecar the artifact did NOT refuse: rc=$prc out[$pout] err[$(head -c 200 "$ROW/$name.probe.err" 2>/dev/null)]"
          fail=$((fail+1)); return
        fi
        if ! timeout 120 bash "$ROOT/tools/wasm/wasm-fallback.sh" "$jsfile" \
               >"$ROW/$name.fb.build" 2>&1; then
          echo "FAIL $name (jsfallback build): $(tail -c 300 "$ROW/$name.fb.build")"; fail=$((fail+1)); return
        fi
      fi
      mod=$(module_name "$fixfile")
      qname="$mod.$fn"
      ( cd "$CDIR" && OSIER_NO_WASM=1 timeout 60 node "$jsfile" \
          >"$ROW/$name.fb.out" 2>"$ROW/$name.fb.err" ); jsrc=$?
      got="$(cat "$ROW/$name.fb.out")"
      if [ "$jsrc" -eq 0 ] && [ "$got" = "$exp" ]; then
        echo "PASS $name (jsfallback $qname) -> $got"; pass=$((pass+1))
      else
        echo "FAIL $name (jsfallback $qname): exp[$exp] got[$got] rc=$jsrc err[$(head -c 200 "$ROW/$name.fb.err" 2>/dev/null)]"; fail=$((fail+1))
      fi
      ;;
  esac
}

# run_row <idx> — one row in a SUBSHELL: its stdout/stderr buffered under its
# own $OUT/rows/<idx>/, its verdict (its own pass/fail counters) in `status`.
# The parent never reads a row's output as it is produced; PHASE 3's tail
# concatenates the buffers in REGISTRATION order, which is what keeps the
# transcript identical to the serial run's whatever the completion order was.
run_row() {
  local i="$1" d="$OUT/rows/$1"
  mkdir -p "$d"
  pass=0; fail=0
  dispatch "${CKIND[$i]}" "$i" > "$d/stdout" 2> "$d/stderr"
  printf '%d %d\n' "$pass" "$fail" > "$d/status"
}

# A row that must NOT run in the pool.  `cmp` compares a file an EARLIER row's
# program wrote into the fixtures' out/ dir (iofile/progio/execfallback), so it
# has to see that row FINISHED; `expand` rows share
# tools/elm-make-expanded.sh's fixed scratch dir ($CDIR/.expand/), which every
# invocation rebuilds — two of them at once would write one expand.js and one
# elm-stuff concurrently.  Both kinds run, in declaration order, after the pool.
deferred() {
  case "${CKIND[$1]}" in cmp|expand) return 0;; esac
  return 1
}

mkdir -p "$OUT/rows"
if [ "$JOBS" -gt 1 ]; then
  # A bounded pool: launch up to $JOBS rows, then block on `wait -n` for one to
  # finish before launching the next.  No dependency between pooled rows can
  # deadlock it — the only cross-row dependency there is (a `cmp` row on its
  # producer) is in the deferred set below.
  running=0
  for ((i=0;i<ncheck;i++)); do
    deferred "$i" && continue
    run_row "$i" &
    running=$((running+1))
    if [ "$running" -ge "$JOBS" ]; then
      wait -n || true
      running=$((running-1))
    fi
  done
  wait
fi
# Serial arm (--serial/-j1) and the deferred kinds: one row at a time, in
# declaration order.  run_row is a subshell either way, so the counters are
# the row's own.
for ((i=0;i<ncheck;i++)); do
  [ -f "$OUT/rows/$i/status" ] && continue
  ( run_row "$i" )
done

# THE TRANSCRIPT: registration order, byte-for-byte what the serial run prints.
for ((i=0;i<ncheck;i++)); do
  d="$OUT/rows/$i"
  if [ ! -f "$d/status" ]; then
    echo "FAIL ${CNAME[$i]}: the row produced no verdict"
    fail=$((fail+1))
    continue
  fi
  cat "$d/stdout"
  [ -s "$d/stderr" ] && cat "$d/stderr" >&2
  read -r rp rf < "$d/status"
  if [ "$rf" -gt 0 ]; then
    fail=$((fail+rf))
  elif [ "$rp" -gt 0 ]; then
    pass=$((pass+rp))
  else
    echo "FAIL ${CNAME[$i]}: the row produced no verdict (see $d/stderr)"
    fail=$((fail+1))
  fi
done

rm -rf "$OUT"
echo "=============================="
if [ "$only_set" = 1 ] || [ "$skip_set" = 1 ]; then
  echo "FILTERED: --only '$ONLY' --skip '$SKIP' selected $pass of $nall declared rows"
  if [ "$pass" -eq 0 ]; then
    echo "error: the filter selected NO row (of $nall declared) — a vacuous PASS=0 is refused" >&2
    exit 2
  fi
fi
echo "PASS=$pass FAIL=$fail"
exit $((fail>0?1:0))
