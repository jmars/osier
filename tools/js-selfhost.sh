#!/usr/bin/env bash
# js-selfhost.sh — THE SELF-HOST DEV LOOP, js-first (todo #22).
#
# GOAL (owner's design).  A change to a compiler source costs one `emit₁` of
# the self-host manifest plus a run of the compiler's own doors.  The native
# lane pays minutes to hours for that emit (the QBE-built compiler re-emits the
# manifest ~30x slower per byte than node: 3057 s natively vs 100.3 s on node,
# ledger #887 / handoff-elm-indep-plan §B X1).  This script is the js lane's
# half of the loop: emit the manifest with the JS backend and run the doors
# under node, so the emit is a node process and the compiler's own work rides
# node's JIT.
#
# Usage:
#   tools/js-selfhost.sh                      # the loop, js lane (default)
#   tools/js-selfhost.sh --lane native        # the SAME doors through a native
#                                             # compiler (elmc), for the A/B
#   tools/js-selfhost.sh --only '^(nested)$'  # ERE filter on the door set
#   tools/js-selfhost.sh --wall               # pin the walls (see below)
#
# Stages (the loop):
#   1. emit₁ — `OSIER_BACKEND=js QBE_WORDWIDTH=32` over the manifest's ONE
#      group, exactly the shape tools/qbe/qbe-selfhost.sh uses for the QBE
#      lane (`jq` patches the group's output into scratch; RUN_STACK_KB=131072
#      because the Audit's recursion over the whole corpus exceeds V8's default
#      stack — the same reason the QBE lane sets it).
#   2. doors — for every fixture in the door set: run the compiler's own
#      single-fixture `--js` door (`elmc [--js] <src…> <out>`, entry from
#      QBE_ENTRY) and then RUN the artifact under node, comparing stdout to
#      that fixture's own native pin `tests/elm-fixtures/expected/<name>.txt`.
#      A door the lane REFUSES BY NAME is reported REFUSED and does not count
#      as a failure (StreamRef / exec-plan are the two known ones); a door that
#      disagrees with its pin is a FAIL and fails the script.
#   3. report — emit wall, per-door wall, PASS/FAIL/REFUSED.
#
# THE DOOR SET.  The fixtures the gate registers as `jsrun` pairs are the ones
# that have BOTH a stub compiler behind them today (the js lane measured them
# green: docs/js-backend.md's laning block) and a native pin.  The default is
# the SINGLE-SOURCE ones among the pre-effect registration; everything else the
# lane is known to refuse by name stays out (widen with --only, the same ERE the
# gate's filter uses).  TWO EXCLUSIONS, both the gate's own shape and not this
# script's: `w32vunit` is a `runmid` row whose group also carries
# W32VUnitMid.mid (a single-fixture door would refuse `unknown name:
# W32VUnitMid.el` — MEASURED), and the four `sh64*` rows pin the 64-bit SHIFT
# shims rather than the word boundary.  Both stay reachable through the gate.
#
# BOOTSTRAP RULE (owner): the js artifact that boots this loop must be
# Osier-compiler-emitted, never elm-built.  BOTH lanes here satisfy it: stage 1
# is the tracked compiler's OWN emit of `selfhost/manifest.json` (the
# `--batch` driver), and the native lane runs `elmc`, a compiler built from
# that same emit (tools/qbe/qbe-selfhost.sh).  `osier-compiler/compiler.js`
# is the DRIVER the emit runs on — node's emit₁ — never the artifact.
#
# THE LANE'S STATE (2026-12-07, the HARNESS-PASS unit — MEASURED on main
# 0cece58; the numbers and the file:line are in docs/js-backend.md's loop
# section):
#   * the EMIT runs: the js lane emits the self-host manifest at w32 in 75.3-77.1 s
#     (6,981,984 B of artifact) and the artifact boots, parses its argv, reads
#     its environment and dispatches a door.  W1 (the manifest's w64 literals)
#     MOVED with the w64-literal unit, and W2 (argv + environment) is MET and
#     pinned by `--wall`.
#   * THE THREE WALLS W3-W5 ARE MET, not by a workaround but in the compiler.
#     (W3) the JS half had no self-tail rewrite for a LIFTED LOCAL function, so
#     `splitLines` over runtime.mid was ~707k four-frame iterations through
#     `$app` and needed ~1 GiB of JS stack; `emitTail` now FLATTENS the `App`
#     spine (the W3 unit, 56a7973 — `spine`, `Mid.Qbe.Lower.spine`'s rule), so
#     the lifted helper's self-call is the in-frame loop it already was on the
#     native lane.  (W4) the wasm arena's pinned 64 MiB was a NO-COLLECTOR
#     ceiling; the GC arc's U4 landed and `Rt.gcAlloc`/`Rt.collect` lower from
#     their runtime.mid trees, so `pinnedMaxPages` is a budget again, not a
#     wall.  (W5) `ParserFast.maxExactInteger` was 2^53 (0 mod 2^32 at w32) and
#     refused EVERY positive literal; the bound is width-aware now (2147483647
#     at w32).  The loop is what FOUND W5.
#   * THE WALL THE DOOR STOPS ON MOVES, so this script names a CLASS and not one
#     sentence: `lane_wall_name` below is the table of the lane's own sentences,
#     each with a name and the site that emits it, and a door that dies on one is
#     a LANE WALL (exit 3) reported WITH that name — never a door that disagreed
#     with its pin.  The history, for reading an old log: W6's 2000-frame wasm
#     budget (`wasm: stack depth exceeded`, 0.8 s, at both stack pins) stood
#     until the GC arc's U4 made the mid heap COLLECTED (w749: `qbe-rt: midgc:
#     out of memory` at 5.75 s — the heap's own 30 MB ceiling, live == the
#     ceiling), and the closure fold's M2 then made a closure a scanned cell
#     (w755: V8's `Map maximum size exceeded` in `$fnIdOf` at 4.5 min, 19,173,963
#     distinct closures — the 2^24-entries cap x 8/7 from the handle skip — with
#     the `fns=`/`cells=` census in the same log).
#
# --wall: THE LANE'S PINS, so no future unit makes this script's advice stale
# silently:
#   (W1) the js lane EMITS the manifest — the pin fails if it refuses again;
#   (W2) a js artifact is handed its argv AND reads its environment (the argv
#        probe's two runs plus a getenv probe that pins the BYTES, not just the
#        length: `"5|EQ|h"`).
# Exit: 0 both pins hold (the door's wall is the loop's, and the loop says so and
# exits 3); 1 W1 REGRESSED — the loop cannot run at all, re-measure; 2 a pin did
# not match (W2 regressed, or the refusal is a message this pin does not know).
#
# Exit (loop modes): 0 every selected door PASSed or was REFUSED by name; 1 a
# door FAILed (the artifact disagreed with its native pin); 3 a lane wall (the
# emit refused, or every selected door stopped on one of the lane's own
# sentences, named by `lane_wall_name`); 2 tooling
# (missing compiler.js, node, jq, manifest, elmc).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CDIR="$ROOT/osier-compiler"
MANIFEST="$CDIR/selfhost/manifest.json"
FIX="$ROOT/tests/elm-fixtures"
ENTRY_KEY="NativeMain.main"

LANE=js
ONLY=""
MODE=loop
NATIVE_EMIT=0
WORK="${JS_SELFHOST_WORK:-}"
KEEP=0

DOORS=(nested w32biglit w32clos dictbasic setops)

say()  { printf '%s\n' "$*"; }
err()  { printf 'js-selfhost: %s\n' "$*" >&2; }
die()  { err "$*"; exit 2; }
now()  { date +%s%N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000000000 }'; }

while [ "$#" -gt 0 ]; do
  case "$1" in
  --lane)  shift; LANE="${1:-}" ;;
  --lane=*) LANE="${1#--lane=}" ;;
  --only)  shift; ONLY="${1:-}" ;;
  --only=*) ONLY="${1#--only=}" ;;
  --wall)  MODE=wall ;;
  --emit)  NATIVE_EMIT=1 ;;
  --work)  shift; WORK="${1:-}" ;;
  --work=*) WORK="${1#--work=}" ;;
  --keep)  KEEP=1 ;;
  -h|--help) sed -n '1,70p' "$0"; exit 0 ;;
  *) die "unknown argument '$1' (usage: js-selfhost.sh [--lane js|native] [--only ERE] [--wall] [--work DIR] [--keep])" ;;
  esac
  shift
done
[ "$LANE" = js ] || [ "$LANE" = native ] \
  || die "--lane '$LANE' is not a lane (expected 'js' or 'native')"

command -v node >/dev/null 2>&1 || die "node not found"
command -v jq   >/dev/null 2>&1 || die "jq not found"
[ -f "$CDIR/compiler.js" ] \
  || die "osier-compiler/compiler.js missing (run osier-compiler/build.sh once: it is the DRIVER the emit runs on)"
[ -f "$MANIFEST" ] || die "manifest missing: $MANIFEST"
NGROUPS="$(jq '.groups | length' "$MANIFEST")"
[ "$NGROUPS" = 1 ] || die "the self-host manifest must have exactly one group (has $NGROUPS)"

if [ -n "$WORK" ]; then
  # A caller-named scratch is KEPT (qbe-selfhost.sh's QBE_SELFHOST_WORK
  # convention): it is where a failure is inspected.
  mkdir -p "$WORK" || die "cannot create $WORK"
  KEEP=1
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/js-selfhost.XXXXXX")" || die "mktemp -d failed"
fi
if [ "$KEEP" = 0 ]; then
  trap 'rm -rf "$WORK"' EXIT
else
  trap ':' EXIT
  say "js-selfhost: scratch kept at $WORK"
fi

# The native lane's compiler: a binary built from the SAME emit by
# tools/qbe/qbe-selfhost.sh (default out/bin/qelmc).  This script never builds
# it — that build is the QBE lane's (emit + qbe + cc + its fixed point) and it
# is the milestone oracle, not a per-iteration cost.
ELMC="${JS_SELFHOST_ELMC:-$ROOT/out/bin/qelmc}"

# THE JS LANE'S ARTIFACT INVOCATION.  The artifact is a w32 program and its
# emitted driver re-execs itself to the pinned 8192 KiB, so the caller owns the
# budget through OSIER_JS_STACK_DONE=1 and `ulimit -s unlimited` (V8's stack
# guard cannot hand out more stack than the process's rlimit).  The default is
# 1 GiB — the only rung w690 measured that both cleared the old `splitLines`
# recursion and left node alive (256 MiB died, 2 GiB is a V8 fatal) — and after
# W3 it is a MARGIN, not a requirement: MEASURED 2026-12-07, the door dies on the
# wasm frame budget in 0.81 s at 8192 KiB and 0.79 s at 1 GiB, the same sentence
# (that budget is the emitted program's own, so no `--stack-size` moves it).  It
# stays at 1 GiB because a deep NON-TAIL JS recursion is still reachable in this
# lane and the rung is already measured; it is overridable on purpose:
# `JS_SELFHOST_STACK_KB=8192 tools/js-selfhost.sh ...` runs the door at the
# artifact's own pin.
JS_STACK_KB="${JS_SELFHOST_STACK_KB:-1048576}"

# THE DOOR LANE'S MEMORY BUDGET.  `OSIER_MODULE_MB` is the emit's knob for the
# artifact's DECLARED MEMORY CEILING in MiB (`Mid.Wasm.Emit.pinnedMaxPages`: the
# default 64 MiB = 1024 pages, the same budget the native arm's heap is written
# against).  The loop needs more of it than any pin because of WHAT IT COMPILES:
# the compiler artifact's own working set during a door is a legitimate BURST —
# MEASURED (w763, with the live census on the same run) 36.4 MB live at the
# 38 MB ceiling, peaks FLAT across the run's four quarters and no kind
# ratcheting, i.e. the ceiling was marginal for the whole run and the death was
# a peak landing on an allocation that no longer fitted.
#
# ONE MiB OF BUDGET IS NOT ONE MiB OF HEAP — `gcLayoutFor` sizes the collector's
# own tables against the heap's capacity, at 53% of it — so the ceiling this
# buys is `(MiB - 5.5) / 1.53`: MEASURED 38.4 MB of heap at 64 MiB and 61 MB at
# 100 MiB (the rung this script shipped first: the door still died,
# `qbe-rt: midgc: out of memory: heap at its ceiling of 61 MB`, 37 min in).
# 200 MiB is 3200 pages and ~127 MB of heap — 3.5x the rung where the burst was
# measured, and still under the emit's fixnum ceiling (256 MiB, the bound
# `checkHeapLayout` refuses past).  MEASURED AT 200 MiB: the `midgc` ceiling is
# no longer the wall at all (47 min, no out-of-memory line) — the door stops one
# region over, on `js: gc frame region exhausted: 524248 bytes hold 11898 frames
# and this one needs 5 slots (+24 B)`.  That region is `frameRegionBytes`, a
# different seat; this knob's rung is therefore finished, and the next unit sizes
# the frame arena from that line.  `JS_SELFHOST_MODULE_MB=<n>` sets another rung.
#
# IT IS EXPORTED, so BOTH stages see the one number: stage 1's emit gives the
# COMPILER ARTIFACT its ceiling (its mid heap is where the emit's working set
# lives — the front half is JS, the runtime it calls is the embedded wasm), and
# stage 2's doors inherit it for the artifacts they emit.  NO GATE ROW SETS IT:
# `tests/elm-fixtures/run-elm-gate.sh` and the corpus run with it unset, so the
# default 64 MiB — and every pin and baseline taken against it — is unchanged.
export OSIER_MODULE_MB="${JS_SELFHOST_MODULE_MB:-200}"

# ============================ stage 1: emit₁ ============================
# The QBE lane's own shape (tools/qbe/qbe-selfhost.sh:emit_ssa): the batch
# compile writes to the output the MANIFEST names, so every output is patched
# into scratch and the sources alone are read.
emit_js() { # $1 = output path -> 0 ok, 1 the lane refused (message on stderr)
  jq --arg out "$1" --arg entry "$ENTRY_KEY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json" \
    || return 2
  # run.js re-execs itself with --stack-size=<kb> when RUN_STACK_KB is set; the
  # emit dies without it in Mid.Audit.auditDefuns (qbe-selfhost.sh's note).
  ( cd "$ROOT" && OSIER_BACKEND=js QBE_WORDWIDTH=32 RUN_STACK_KB="${RUN_STACK_KB:-131072}" \
      node "$CDIR/run.js" --batch "$WORK/emit.json" ) > "$WORK/emit.log" 2>&1
  local rc=$?
  # The js arm's refusal is a PROCESS failure, never an artifact (run.js:1099):
  # rc 1 + the message on stderr, and no output file.
  if [ "$rc" != 0 ]; then
    return 1
  fi
  [ -s "$1" ] || { err "the emit produced no output at $1"; return 2; }
  return 0
}

# ========================= the native lane's emit₁ =========================
# --emit: the SAME loop, native — the reference half of the A/B.  The three
# stages are tools/qbe/qbe-selfhost.sh's 1-3 verbatim (emit → qbe → cc), so the
# numbers this prints are comparable with that script's own per-stage report;
# what it does NOT do is that script's step 4/5 (the .ssa FIXED POINT), which
# is the MILESTONE oracle and costs ~an hour, not a per-iteration cost.
emit_native() { # sets ELMC=$WORK/qelmc; returns 0, or 1 on a refused emit
  local t0 t1 t2 t3 rc
  jq --arg out "$WORK/selfhost.ssa" --arg entry "$ENTRY_KEY" \
     '.groups[0].output = $out | .groups[0].entry = $entry' "$MANIFEST" > "$WORK/emit.json" \
    || return 1
  t0="$(now)"
  ( cd "$ROOT" && RUN_STACK_KB="${RUN_STACK_KB:-131072}" \
      node "$CDIR/run.js" --batch "$WORK/emit.json" ) > "$WORK/emit.log" 2>&1
  rc=$?
  t1="$(now)"
  [ "$rc" = 0 ] || return 1
  if head -c 4 "$WORK/selfhost.ssa" | grep -q '^err '; then
    err "the QBE emit refused: $(head -c 300 "$WORK/selfhost.ssa")"
    return 1
  fi
  [ -x "$ROOT/vendor/qbe/qbe" ] || die "vendor/qbe/qbe missing (build it: make -C vendor/qbe)"
  "$ROOT/vendor/qbe/qbe" "$WORK/selfhost.ssa" > "$WORK/selfhost.s" || return 1
  t2="$(now)"
  local pie=()
  if [ "${QBE_WORDWIDTH:-64}" = 32 ]; then pie=(-no-pie); fi
  cc "$WORK/selfhost.s" "${pie[@]}" -o "$WORK/qelmc" -lc -lm || return 1
  t3="$(now)"
  say "js-selfhost: emit₁ (native) $(secs "$t0" "$t1") s  ($(stat -c %s "$WORK/selfhost.ssa") B .ssa)"
  say "js-selfhost: qbe          $(secs "$t1" "$t2") s  ($(stat -c %s "$WORK/selfhost.s") B .s)"
  say "js-selfhost: cc           $(secs "$t2" "$t3") s  ($(stat -c %s "$WORK/qelmc") B compiler)"
  say "js-selfhost: CHANGE-COST  $(secs "$t0" "$t3") s  (one source change -> a compiler)"
  ELMC="$WORK/qelmc"
  return 0
}

# ============================ stage 2: the doors ============================
fixture_entry() { # $1 = fixture name -> the entry key on stdout
  local mod
  mod="$(sed -n '1s/^module \([A-Za-z0-9_]*\) exposing.*/\1/p' "$FIX/$1.elm")"
  [ -n "$mod" ] || return 1
  head -1 "$FIX/$1.elm" | grep -q 'exposing (main)\|, main)\|main,' || return 1
  printf '%s.main' "$mod"
}

# A refusal the lane names in its own words is NOT a failure (the brief's rule:
# "minus anything js refuses BY NAME").  These are the two the lane is known to
# make today (docs/js-backend.md §the frontier (c)/(d)).
is_named_refusal() { # $1 = the compiler's stderr
  printf '%s' "$1" | grep -qi 'StreamRef\|exec-plan\|refuses\|refused by name\|cannot lower\|does not fit the 4-byte word'
}

# THE LANE'S OWN SENTENCES (docs/js-backend.md's loop section): the artifact
# reached a wall this lane has, not a verdict about the door's program.  A door
# that stops on one is REFUSED (reported, not FAILed) and the loop exits 3.
#
# THE WALL IS THE DOOR'S, NOT THE RUN'S (w757): LANE_WALL is cleared before
# every door, so a door that dies on ITS OWN named refusal is reported as
# "named by the lane" even when an earlier door in the same run hit a wall —
# and the exit-3 report names every wall WITH the door that hit it, instead of
# whichever door's wall happened to be set first.
#
# EVERY WALL HAS A NAME, and the NAME is what the loop reports — the class's own
# line, not a stderr dump that begins at an instrument line somewhere above it.
# FIRST MATCH WINS, so a sentence another one CONTAINS is listed after its
# container.  A death that matches none of these is NOT a lane wall (it is the
# door's verdict or an unexplained death) and the loop keeps saying so.
lane_wall_name() { # $1 = the door's log -> "<class>: <the line>" or nothing
  local t="$1" line
  # THE PRE-F2 CLOSURE-HANDLE CAP: V8 caps a Map at 2^24 entries, `$fnIdOf`'s
  # `$fnIds` gets one per closure EVALUATION under the fold (Js/Emit.elm's
  # `$fnIdOf`, filled by `$mkClosure`), and the `id === 6 (mod 8)` handle skip
  # puts `$fnTab.length` at 2^24 * 8/7 = 19,173,961.  F2 (per-site handles,
  # w756/w758) removed it — the class stays so an OLD log still reads;
  # `OSIER_JS_CAPDBG=1`'s `fns=`/`cells=` census is the count.
  if line="$(printf '%s' "$t" | grep -m1 'Map maximum size exceeded')"; then
    printf 'pre-F2 closure-handle cap (V8 Map 2^24 in $fnIdOf): %s\n' "$line"
    return 0
  fi
  # THE OTHER SHAPE OF THE SAME V8 WALL: node's own heap, which is where the
  # `$fnTab`/`$fnIds` growth lands if the Map is not the first thing to go.
  if line="$(printf '%s' "$t" | grep -m1 'JavaScript heap out of memory')"; then
    printf 'V8 heap (node): %s\n' "$line"
    return 0
  fi
  # THE JS HALF'S OWN FRAME REGION (`$rtPush`, Js/Emit.elm): its line carries
  # the region's bytes, the frames it holds and the slots the new one wants, so
  # it is the measurement of the depth a full parse needs.
  if line="$(printf '%s' "$t" | grep -m1 'js: gc frame region exhausted')"; then
    printf 'JS GC frame region: %s\n' "$line"
    return 0
  fi
  # THE GC HEAP'S OWN CEILING (runtime-alloc.mid's collect): the collector's
  # budget, not the door's answer — two lines, the numbered one first.
  if line="$(printf '%s' "$t" | grep -m1 'qbe-rt: midgc: out of memory')"; then
    printf 'GC heap ceiling (midgc): %s\n' "$line"
    return 0
  fi
  # `wasm: stack depth exceeded` is the wasm half's 2000-frame NON-TAIL budget
  # (`Mid.Wasm.Emit.stackLimit`); it is spelled WITHOUT the `js/` prefix because
  # the W3 and GC landings moved the door past the JS half — the old `js/wasm:`
  # spelling contains this one, so both still match.
  if line="$(printf '%s' "$t" | grep -m1 'wasm: stack depth exceeded')"; then
    printf 'wasm non-tail frame budget: %s\n' "$line"
    return 0
  fi
  # `wasm: out of memory` is the bump heap / C heap ceiling (the seat
  # `osier_out_of_memory`), and its `js: c heap census:` line is THE SAME SEAT's
  # instrument printed one line above it — named with this class, never alone.
  if line="$(printf '%s' "$t" | grep -m1 'wasm: out of memory')"; then
    printf 'wasm bump heap / C heap: %s\n' "$line"
    return 0
  fi
  # `cannot be represented exactly` is the w32 width bound (the front end).
  if line="$(printf '%s' "$t" | grep -m1 'cannot be represented exactly')"; then
    printf 'w32 width bound: %s\n' "$line"
    return 0
  fi
  return 0
}

is_lane_wall() { # $1 = the door's log
  [ -n "$(lane_wall_name "$1")" ]
}

compile_door() { # $1 = name, $2 = output .js -> 0 ok (stdout empty), 1 refused, 2 tooling
  local name="$1" out="$2" entry stderr rc wall
  entry="$(fixture_entry "$name")" || { err "door '$name': cannot read the module/entry from $FIX/$name.elm"; return 2; }
  local log="$WORK/$name.compile.log"
  if [ "$LANE" = js ]; then
    # THE ARTIFACT IS THE COMPILER (the bootstrap rule above), so the door is
    # the artifact's own single-fixture CLI, invoked with the env+stack shape the
    # header's W3 records.
    ( cd "$ROOT"
      ulimit -s unlimited 2>/dev/null
      OSIER_JS_STACK_DONE=1 QBE_WORDWIDTH=32 QBE_ENTRY="$entry" \
        node --stack-size="$JS_STACK_KB" "$WORK/selfhost.js" --js "$FIX/$name.elm" "$out"
    ) > "$log" 2>&1
  else
    # THE NATIVE DRIVER'S ARGV SHAPE (Rt.main): argv[1] is the ENTRY NAME the
    # by-name dispatch looks up in qbe_meta, and the program's own *argv* is
    # argv[2:] — so the door is `elmc NativeMain.main --js <src> <out>`, one
    # word more than run.js's `node run.js --js <src> <out>`... and one ENV
    # KNOB more: Rt.main installs *argv* from the C argv only under
    # AOTRUN_ARGV=1 (mode 0 installs an empty list), which is why
    # qbe-selfhost.sh's own native run sets it.
    ( cd "$ROOT" && QBE_WORDWIDTH=32 QBE_ENTRY="$entry" AOTRUN_ARGV=1 \
        QBE_HEAP_MB="${QBE_HEAP_MB:-32768}" ELMC_ROOT="$ROOT" \
        "$ELMC" "$ENTRY_KEY" --js "$FIX/$name.elm" "$out" ) > "$log" 2>&1
  fi
  rc=$?
  stderr="$(cat "$log")"
  # A LANE WALL FIRST: it is this lane's sentence, not a verdict about the door.
  # The class's NAME and its own line go into LANE_WALL (the loop's report);
  # the whole log still goes out here for the reader who wants the stack.
  wall="$(lane_wall_name "$stderr")"
  if [ -n "$wall" ]; then
    LANE_WALL="$(printf '%s' "$wall" | tr '\n' ' ' | cut -c1-400)"
    printf '%s\n' "$stderr" >&2
    return 1
  fi
  if [ "$rc" != 0 ]; then
    if is_named_refusal "$stderr"; then
      printf '%s\n' "$stderr" >&2
      return 1
    fi
    err "door '$name': the compiler exited $rc without a named refusal:"
    printf '%s\n' "$stderr" >&2
    return 2
  fi
  [ -s "$out" ] || { err "door '$name': the compiler wrote no artifact"; return 2; }
  # the js arm's refusal can also arrive as the artifact (belt and braces)
  if head -c 4 "$out" | grep -q '^err '; then
    head -c 300 "$out" >&2
    return 1
  fi
  return 0
}

# ============================ the modes ============================
run_wall() {
  local rc=0 w1=0

  say "== W1: can the js lane emit the self-host manifest at w32?"
  local t0 t1 emit_rc
  t0="$(now)"
  emit_js "$WORK/selfhost.js"
  emit_rc=$?
  t1="$(now)"
  if [ "$emit_rc" = 0 ]; then
    say "js-selfhost: W1 MET — the js lane EMITTED the manifest ($(stat -c %s "$WORK/selfhost.js") B, $(secs "$t0" "$t1") s)."
    w1=1
  else
    local msg
    msg="$(tail -1 "$WORK/emit.log")"
    say "js-selfhost: W1 REGRESSED ($(secs "$t0" "$t1") s to the refusal) — the loop cannot run at all:"
    printf '   %s\n' "$msg"
    rc=1
  fi

  say "== W2: does a js artifact get its argv AND read its environment?"
  cat > "$WORK/argv-probe.elm" <<'EOF'
module ArgvProbe exposing (main)

import Runtime


main =
    String.join "|" (Runtime.argv ())
EOF
  ( cd "$ROOT" && OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=ArgvProbe.main \
      node "$CDIR/run.js" "$WORK/argv-probe.elm" "$WORK/argv-probe.js" ) > "$WORK/argv-probe.compile.log" 2>&1
  if [ "$?" != 0 ]; then
    say "js-selfhost: W2 REGRESSED — the argv probe would not compile:"
    tail -1 "$WORK/argv-probe.compile.log"
    rc=2
  else
    # TWO RUNS: the empty list and three arguments, in the order the native
    # driver installs them (the process's argv[2:]).  The print is the lane's
    # quoted value, so the pins are `""` and `"alpha|beta|gamma"`.
    none="$(node "$WORK/argv-probe.js" 2>"$WORK/argv-probe.run.log")"
    r1=$?
    three="$(node "$WORK/argv-probe.js" alpha beta gamma 2>>"$WORK/argv-probe.run.log")"
    r2=$?
    if [ "$r1" = 0 ] && [ "$r2" = 0 ] && [ "$none" = '""' ] && [ "$three" = '"alpha|beta|gamma"' ]; then
      say "js-selfhost: W2 argv MET (none -> $none, three -> $three)."
    else
      say "js-selfhost: W2 REGRESSED — the argv seat is gone or wrong (none -> ${none:-<exit $r1>}, three -> ${three:-<exit $r2>}):"
      grep -m1 -i 'trapped\|RuntimeError\|Error:\|RangeError' "$WORK/argv-probe.run.log" || tail -1 "$WORK/argv-probe.run.log"
      rc=2
    fi
  fi
  # THE ENVIRONMENT HALF.  This is the seat the self-host loop actually needed:
  # `Io.getenv` is a `Platform.program` read (the effect loop's `TaskGetenv`
  # leaf -> `Rt.getenv`), and at the w32 lane it used to answer the right LENGTH
  # with NUL bytes, because `Mid.Wasm.Emit`'s heap-cell writer took its locals
  # from the state before its operands (`mkstr(dstW, payload(len, 0))` wrote the
  # LENGTH where the byte base goes).  The pin is the BYTES, not the length:
  # `"5|EQ|h"` for `PROBE_ENV=hello`.
  cat > "$WORK/env-probe.elm" <<'EOF'
module EnvProbe exposing (main)

import Io
import Platform
import Sub
import Task


type Msg
    = Got String


main =
    Platform.program { init = init, update = update, subscriptions = \_ -> Sub.none }


init () =
    ( "", Task.perform Got (Io.getenv "PROBE_ENV") )


update msg model =
    case msg of
        Got v ->
            ( String.fromInt (String.length v) ++ "|" ++ (if v == "hello" then "EQ" else "NE") ++ "|" ++ String.left 1 v
            , Cmd.none
            )
EOF
  ( cd "$ROOT" && OSIER_BACKEND=js QBE_WORDWIDTH=32 QBE_ENTRY=EnvProbe.main \
      node "$CDIR/run.js" "$WORK/env-probe.elm" "$WORK/env-probe.js" ) > "$WORK/env-probe.compile.log" 2>&1
  if [ "$?" != 0 ]; then
    say "js-selfhost: W2 REGRESSED — the env probe would not compile:"
    tail -1 "$WORK/env-probe.compile.log"
    rc=2
  else
    envout="$(PROBE_ENV=hello node "$WORK/env-probe.js" 2>"$WORK/env-probe.run.log")"
    r3=$?
    if [ "$r3" = 0 ] && [ "$envout" = '"5|EQ|h"' ]; then
      say "js-selfhost: W2 env MET (PROBE_ENV=hello -> $envout)."
    else
      say "js-selfhost: W2 REGRESSED — a js artifact misreads its environment (PROBE_ENV=hello -> ${envout:-<exit $r3>}, want \"5|EQ|h\"):"
      grep -m1 -i 'trapped\|RuntimeError\|Error:\|RangeError' "$WORK/env-probe.run.log" || tail -1 "$WORK/env-probe.run.log"
      rc=2
    fi
  fi

  say ""
  if [ "$rc" = 2 ]; then
    err "the lane pin did not match: read the blocks above"
    exit 2
  fi
  if [ "$w1" != 1 ]; then
    say "js-selfhost: W1 regressed — the js lane cannot emit the manifest, so the loop cannot run (see docs/js-backend.md's loop section)."
    exit 1
  fi
  say "js-selfhost: W1 and W2 hold — the artifact boots, parses its argv and reads its env. The DOOR still stops on a wall the compiler has (W3/W4/W5 are met; the class it stops on is named by \`lane_wall_name\` in this script and by the loop's own report), which the loop reports as a LANE WALL and exits 3; run the loop to see it, and docs/js-backend.md's loop section for the measurements."
  exit 0
}

run_loop() {
  local name sel=() pass=0 fail=0 refused=0 rc t0 t1 t_emit
  # LANE_WALL is compile_door's own answer for the door it just ran, so it is
  # cleared before each door; WALLS keeps every door's wall, with its name, for
  # the exit-3 report.
  LANE_WALL=""
  local WALLS=()

  for name in "${DOORS[@]}"; do
    if [ -n "$ONLY" ]; then
      printf '%s\n' "$name" | grep -Eq "$ONLY" || continue
    fi
    sel+=("$name")
  done
  [ "${#sel[@]}" -gt 0 ] || die "--only '$ONLY' selected none of the door set (${DOORS[*]})"

  if [ "$LANE" = native ]; then
    if [ "$NATIVE_EMIT" = 1 ]; then
      emit_native || die "the native lane's emit failed; see $WORK/emit.log"
      say "js-selfhost: lane native, compiler $ELMC"
    else
      [ -x "$ELMC" ] || die "no native compiler at $ELMC — build one with tools/qbe/qbe-selfhost.sh, or pass --emit to build it here (or set JS_SELFHOST_ELMC). That build IS the native lane's emit₁."
      say "js-selfhost: lane native, compiler $ELMC (emit NOT RUN: pass --emit for the A/B)"
    fi
  else
    say "js-selfhost: lane js, emit₁ -> $WORK/selfhost.js"
    t0="$(now)"
    emit_js "$WORK/selfhost.js"
    rc=$?
    t1="$(now)"
    t_emit="$(secs "$t0" "$t1")"
    if [ "$rc" = 1 ]; then
      err "WALL (emit): the js lane cannot emit the self-host manifest at w32 after ${t_emit} s:"
      tail -1 "$WORK/emit.log" >&2
      err "pin it with --wall; the cause is in docs/js-backend.md's loop section (W1)."
      exit 3
    elif [ "$rc" = 2 ]; then
      die "the emit failed without a lane refusal; see $WORK/emit.log"
    fi
    say "js-selfhost: emit₁ ${t_emit} s  ($(stat -c %s "$WORK/selfhost.js") B artifact)"
  fi

  for name in "${sel[@]}"; do
    t0="$(now)"
    LANE_WALL=""          # per door: compile_door sets it only for its own refusal
    compile_door "$name" "$WORK/$name.js"
    rc=$?
    if [ "$rc" = 2 ]; then
      fail=$((fail + 1))
      continue
    fi
    if [ "$rc" = 1 ]; then
      refused=$((refused + 1))
      if [ -n "$LANE_WALL" ]; then
        say "REFUSED $name (a lane WALL, not the door -- see below)"
        WALLS+=("$name: $LANE_WALL")
      else
        say "REFUSED $name (named by the lane)"
      fi
      continue
    fi
    local out
    out="$(node "$WORK/$name.js" 2>"$WORK/$name.run.log")"
    local run_rc=$?
    t1="$(now)"
    if [ "$run_rc" != 0 ]; then
      fail=$((fail + 1))
      say "FAIL $name (run exit $run_rc) $(tail -1 "$WORK/$name.run.log")"
    elif [ "$out" = "$(cat "$FIX/expected/$name.txt")" ]; then
      pass=$((pass + 1))
      say "PASS $name ($LANE-lane compiler) -> $(printf '%s' "$out" | head -c 120)  [$(secs "$t0" "$t1") s]"
    else
      fail=$((fail + 1))
      say "FAIL $name (stdout != expected/$name.txt)"
      printf '  expected: %s\n  actual:   %s\n' "$(head -c 200 "$FIX/expected/$name.txt")" "$(printf '%s' "$out" | head -c 200)"
    fi
  done

  say ""
  say "js-selfhost: lane $LANE — PASS=$pass FAIL=$fail REFUSED=$refused of ${#sel[@]} door(s)"
  [ "$fail" = 0 ] || exit 1
  if [ "$pass" -eq 0 ] && [ "${#WALLS[@]}" -gt 0 ]; then
    err "WALL: no door reached a verdict — the lane stopped on its own wall (docs/js-backend.md's loop section):"
    local w
    for w in "${WALLS[@]}"; do printf '   %s\n' "$w" >&2; done
    exit 3
  fi
  [ "$pass" -gt 0 ] || { err "no door PASSed (a loop that proves nothing is not green)"; exit 1; }
  exit 0
}

if [ "$MODE" = wall ]; then
  run_wall
else
  run_loop
fi
