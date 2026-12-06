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
# --wall: THE MEASURED WALLS, PINNED.  On this tree the loop does not run, and
# the two reasons are structural, not tooling bugs.  `--wall` asserts them so a
# future unit cannot make the script's advice stale silently:
#   (W1) the js lane cannot EMIT the self-host manifest: the manifest is a
#        w64-word program and the js lane is w32-only, so its own sources'
#        literals (2^60 in Mid/RtLayout.elm, 2^53 in ParserFast.elm, the 2^50 /
#        2^53 pair in Mid/Qbe/Lower.elm, …) are refused by name.
#   (W2) MET — a js artifact CAN be handed argv, since the js-argv unit: `__boot`
#        calls the runtime's own boot contract (`Rt.boot(mknil)`, then
#        `Rt.argvInstall(mode, nargs, argv)` — runtime.mid:10187/:10239) with
#        `argc`/`argv` from the host's two new imports `__osier_argc` /
#        `__osier_argv` (the node `process.argv.slice(2)` the driver re-execs
#        with, staged as the C `char**` `Rt.argvGo` walks).  The pin below still
#        runs, in the other direction: it fails the moment the seat regresses.
#        Landing it needed one more js-lane fix (the arena's `malloc` seat now
#        reserves the two-word cell header libc's chunk header provides), which
#        is why this wall was two defects and not one.
# Exit: 0 W1 is exactly as pinned and W2's contract holds (the loop still cannot
# run, because its EMIT is what W1 blocks); 1 W1 MOVED (the loop may proceed —
# re-measure and update this header); 2 a pin did not match (W2 REGRESSED, or
# the W1 refusal is a message this pin does not know).
#
# Exit (loop modes): 0 every selected door PASSed or was REFUSED by name; 1 a
# door FAILed (the artifact disagreed with its native pin); 3 a lane wall (the
# emit refused); 2 tooling (missing compiler.js, node, jq, manifest, elmc).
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

compile_door() { # $1 = name, $2 = output .js -> 0 ok (stdout empty), 1 refused, 2 tooling
  local name="$1" out="$2" entry stderr rc
  entry="$(fixture_entry "$name")" || { err "door '$name': cannot read the module/entry from $FIX/$name.elm"; return 2; }
  local log="$WORK/$name.compile.log"
  if [ "$LANE" = js ]; then
    ( cd "$ROOT" && QBE_ENTRY="$entry" node "$WORK/selfhost.js" --js "$FIX/$name.elm" "$out" ) > "$log" 2>&1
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
  local rc=0 moved=0

  say "== W1: can the js lane emit the self-host manifest at w32?"
  local t0 t1 emit_rc
  t0="$(now)"
  emit_js "$WORK/selfhost.js"
  emit_rc=$?
  t1="$(now)"
  if [ "$emit_rc" = 0 ]; then
    say "js-selfhost: W1 THE WALL MOVED — the js lane EMITTED the manifest ($(stat -c %s "$WORK/selfhost.js") B, $(secs "$t0" "$t1") s)."
    say "js-selfhost:    The loop can proceed: run this script with no --wall."
    moved=1
  else
    local msg
    msg="$(tail -1 "$WORK/emit.log")"
    if printf '%s' "$msg" | grep -q 'does not fit the 4-byte word\|cannot lower'; then
      say "js-selfhost: W1 STANDS ($(secs "$t0" "$t1") s to the refusal): $msg"
    else
      say "js-selfhost: W1 UNRECOGNISED — the emit failed with a message this pin does not know:"
      printf '   %s\n' "$msg"
      rc=2
    fi
  fi

  say "== W2: does a js artifact get its argv? (the boot contract)"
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
      say "js-selfhost: W2 MET — a js artifact receives its argv (none -> $none, three -> $three)."
    else
      say "js-selfhost: W2 REGRESSED — the argv seat is gone or wrong (none -> ${none:-<exit $r1>}, three -> ${three:-<exit $r2>}):"
      grep -m1 -i 'trapped\|RuntimeError\|Error:\|RangeError' "$WORK/argv-probe.run.log" || tail -1 "$WORK/argv-probe.run.log"
      rc=2
    fi
  fi

  say ""
  if [ "$moved" = 1 ]; then
    say "js-selfhost: THE WALL MOVED — this script's header and docs/js-backend.md are stale; re-measure the loop."
    exit 1
  fi
  if [ "$rc" = 2 ]; then
    err "the wall pin did not match: read the two blocks above"
    exit 2
  fi
  say "js-selfhost: W1 stands and W2 is MET — the js self-host loop still cannot run on this tree, because its EMIT is what W1 blocks (see docs/js-backend.md)."
  exit 0
}

run_loop() {
  local name sel=() pass=0 fail=0 refused=0 rc t0 t1 t_emit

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
      err "pin it with --wall; the cause and the two ways past it are in docs/js-backend.md's loop section."
      exit 3
    elif [ "$rc" = 2 ]; then
      die "the emit failed without a lane refusal; see $WORK/emit.log"
    fi
    say "js-selfhost: emit₁ ${t_emit} s  ($(stat -c %s "$WORK/selfhost.js") B artifact)"
  fi

  for name in "${sel[@]}"; do
    t0="$(now)"
    compile_door "$name" "$WORK/$name.js"
    rc=$?
    if [ "$rc" = 2 ]; then
      fail=$((fail + 1))
      continue
    fi
    if [ "$rc" = 1 ]; then
      refused=$((refused + 1))
      say "REFUSED $name (named by the lane)"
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
  [ "$pass" -gt 0 ] || { err "no door PASSed (a loop that proves nothing is not green)"; exit 1; }
  exit 0
}

if [ "$MODE" = wall ]; then
  run_wall
else
  run_loop
fi
