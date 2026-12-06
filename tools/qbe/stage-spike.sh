#!/usr/bin/env bash
# stage-spike.sh — THE STAGING SPIKE: the compile -> run -> splice -> recompile
# -> run loop, on THREE compiler lanes, with wall-clock numbers and a
# determinism datum.
#
#   tools/qbe/stage-spike.sh --lane node      # the fast lane (the gate)
#   tools/qbe/stage-spike.sh --lane native    # the slow lane (the selfhost driver)
#   tools/qbe/stage-spike.sh --lane interp    # stage-1 with ZERO native compiles
#
# WHAT THE LOOP IS.  Stage 1 is a real Osier program (tools/qbe/stage-spike/
# Generator.elm) that PRODUCES THE SOURCE TEXT of a stage-2 program: its `main`
# writes the bytes raw to $STAGE2_OUT (node/native lanes) and its `text` entry
# RETURNS the same bytes (interp lane, which has no file I/O).  Stage 2 is that
# text compiled as a fresh program.  The two stages are joined by a FILE and
# nothing else: no tree, no store, no equation set crosses the boundary.
#
# THE LANES.  `node` compiles with run.js (the Elm-compiled compiler.js);
# `native` compiles with the selfhost driver built from THIS tree (the recorded
# chain: jq-patched selfhost manifest -> RUN_STACK_KB=131072 node
# osier-compiler/run.js --batch -> vendor/qbe/qbe -> cc -lc), invoked the
# recorded way from a CWD holding the corpus:
#
#   AOTRUN_ARGV=1 QBE_HEAP_MB=16384 <driver> NativeMain.main --ssa <entry> <manifest>
#
# where <manifest> is the driver's LINE manifest (one source path per line, then
# `-> output`), per osier-compiler/selfhost/NativeMain.elm:16-20.
#
# `interp` is the THIRD lane and the reason the spike has a staging story at
# all: stage 1 runs on the w41 interpreter (`node run.js --interpret
# Generator.text Generator.elm`, Mid/Interp.elm), so stage 1 pays NO emit, NO
# qbe and NO cc — zero native compiles — and stage 2 then compiles normally on
# the node lane.  The interpreter lane has no file I/O (its host surface is
# stubs: write is a byte sink, getenv answers unset, writeFile dies by name), so
# the text leaves it as the entry's RESULT and the runtime's own value printer
# frames it: `"` <text> `"` newline, with the interior NOT escaped (MEASURED),
# which `strip_frame` removes.  The assertion is the same in every lane: the
# stage-2 text must be the SAME BYTES (sha256 35f53db3… at the time of
# writing).
#
# WHY THE TEXT MATTERS (the prediction this spike measures).  The stage-2
# source is parsed and typechecked FROM SCRATCH by the ordinary front end:
# Mid/QbeModule.elm:251 `MidModule.parseAll groupSources` then :257
# `Check.checkUserGroup envWithMids ...`, reached from Main.elm:134
# `QbeModule.compileEntry` (node lane) and from the same call in
# selfhost/NativeMain.elm (native lane).  The refinement equation store is
# created INSIDE the checker per unit (Type/Infer.elm:164 initialises
# `refinedTypeEqs = []`), so it cannot survive serialisation — the unsoundness
# class that needs a store to be carried is not reachable through text.
# The stage-2 text carries a GADT MATCH precisely so the re-typecheck has to run
# that machinery, and a NEGATIVE CONTROL (one field name changed in the same
# generated text) is asserted to be REFUSED — proof that the checker is live on
# the text, not bypassed.
#
# WHAT IT ASSERTS (all of them, then a table):
#   A1 the stage-1 text really is the generated program (module header, the
#      unrolled pow-5 body, the four generated GADT arms, the `case ev of`);
#   A2 the SECOND generator run is BYTE-IDENTICAL to the first (sha256 + cmp);
#   A2b the text is the LANE-INDEPENDENT digest: the same bytes on every lane
#      (pinned; re-pin only after re-measuring all three);
#   A3 the stage-2 program's output is EXACTLY `"243:close:42"`;
#   A4 the negative control (Lock's arm reading `rec.closed`, which `to` = {}
#      does not have) is REFUSED by the same lane with a type error (node and
#      interp lanes: both emit stage 2 through the node lane, so the control is
#      cheap there; the native lane pays the corpus for every emit, and the
#      checker is one source tree, so the node control covers it — stated, not
#      hidden);
#   A5 no debris in the repo (no elmc.err, no *.ssa at the root).
#
# Everything it creates lives under ONE mktemp -d, removed on exit.  The only
# files it may add to the tree are the two GITIGNORED build products it needs
# (osier-compiler/compiler.js, vendor/qbe/qbe) and osier-compiler/elm-stuff/,
# and compiler.js is built with ELM_HOME pointing at a COPY of the tree's elm
# cache — so a run cannot rewrite the TRACKED osier-compiler/.elm-cache.
#
# Env:    TMPDIR (artifacts), RUN_STACK_KB (native driver emit, default 131072).
# Usage:  tools/qbe/stage-spike.sh --lane node|native|interp
# Exit:   0 every assertion passed (last line STAGE-SPIKE-GREEN);
#         1 an assertion failed; 2 tooling (a missing prerequisite, an emit or
#         a link that could not run).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GEN="$ROOT/tools/qbe/stage-spike/Generator.elm"
CDIR="$ROOT/osier-compiler"
QBE="$ROOT/vendor/qbe/qbe"

die() { printf 'stage-spike: %s\n' "$*" >&2; exit 2; }
usage() {
  printf 'usage: %s --lane node|native|interp\n' "$(basename "$0")" >&2
  exit 2
}

LANE=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --lane)   LANE="${2:-}"; shift 2 || usage ;;
    --lane=*) LANE="${1#--lane=}"; shift ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
case "$LANE" in
  node|native|interp) ;;
  "") usage ;;
  *) printf 'stage-spike: --lane must be node, native or interp (got %s)\n' "$LANE" >&2; exit 2 ;;
esac

for t in node jq cc sha256sum date head; do
  command -v "$t" >/dev/null 2>&1 || die "$t not found"
done
[ -f "$GEN" ] || die "no generator at $GEN"
[ -f "$CDIR/runtime.mid" ] || die "no runtime.mid in the tree"

W="$(mktemp -d "${TMPDIR:-/tmp}/stage-spike.XXXXXX")" || die "mktemp failed"
trap 'rm -rf "$W"' EXIT

# ------------------------------------------------------------- the table ----
ROWS=()
T0=0
t_start() { T0=$(date +%s%N); }
t_stop() { # <label>
  local ms=$(( ($(date +%s%N) - T0) / 1000000 ))
  ROWS+=("$(printf '%-34s %5d.%03d s' "$1" $((ms / 1000)) $((ms % 1000)))")
}
table() {
  printf '\n%-34s %11s\n' "phase ($LANE lane)" "wall"
  printf '%-34s %11s\n' "----------------------------------" "-----------"
  local r
  for r in "${ROWS[@]}"; do printf '%s\n' "$r"; done
}

# --------------------------------------------------------- the assertions ----
PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'PASS %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
check() { # <label> <want> <got>
  if [ "$2" = "$3" ]; then ok "$1"; else
    bad "$1"; printf '  want: %s\n  got:  %s\n' "$2" "$3"
  fi
}
has() { # <label> <file> <fixed string>
  if grep -qF -- "$3" "$2"; then ok "$1"; else
    bad "$1"; printf '  missing from %s: %s\n' "$2" "$3"
  fi
}

# -------------------------------------------------------------- the lanes ----
# A .ssa that begins `err ` is a REFUSAL, not a program: every caller checks.
refused() { [ "$(head -c 4 "$1")" = "err " ]; }

emit_node() { # <src> <out.ssa> <entry>
  ( cd "$CDIR" && QBE=1 QBE_ENTRY="$3" node run.js "$1" "$2" ) > "$W/emit.log" 2>&1 || {
    tail -n 20 "$W/emit.log" >&2; die "node emit crashed (log above)"; }
}

# The native driver's CWD must hold the corpus at the path it resolves
# (`osier-compiler/{src,core-libs}`, CWD-relative) and runtime.mid beside it.
driver_cwd() {
  mkdir -p "$W/drv/osier-compiler" || die "mkdir $W/drv/osier-compiler"
  ln -s "$CDIR/src"       "$W/drv/osier-compiler/src"
  ln -s "$CDIR/core-libs" "$W/drv/osier-compiler/core-libs"
  cp "$CDIR/runtime.mid"  "$W/drv/osier-compiler/runtime.mid" || die "cp runtime.mid"
}

build_driver() { # -> $W/qelmc
  jq --arg out "$W/selfhost.ssa" --arg entry "NativeMain.main" \
     '.groups[0].output = $out | .groups[0].entry = $entry' \
     "$CDIR/selfhost/manifest.json" > "$W/selfhost.json" \
    || die "jq could not build the batch manifest"
  ( cd "$ROOT" && RUN_STACK_KB="${RUN_STACK_KB:-131072}" \
      node osier-compiler/run.js --batch "$W/selfhost.json" ) > "$W/selfhost.log" 2>&1 || {
    tail -n 20 "$W/selfhost.log" >&2; die "the tree emit failed (log above)"; }
  [ -s "$W/selfhost.ssa" ] || die "the selfhost emit wrote no .ssa"
  refused "$W/selfhost.ssa" && die "the selfhost emit refused: $(head -c 200 "$W/selfhost.ssa")"
  "$QBE" "$W/selfhost.ssa" > "$W/selfhost.s" || die "qbe failed on the selfhost emit"
  # (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
  # QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
  PIE_FLAG=()
  if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
    PIE_FLAG=(-no-pie)
  fi
  cc "$W/selfhost.s" "${PIE_FLAG[@]}" -o "$W/qelmc" -lc -lm || die "cc failed to link the driver"
  [ -x "$W/qelmc" ] || die "no driver at $W/qelmc"
  printf 'driver: %s bytes of .ssa -> %s bytes of binary\n' \
    "$(wc -c < "$W/selfhost.ssa")" "$(wc -c < "$W/qelmc")"
}

emit_native() { # <src> <out.ssa> <entry>
  rm -f "$W/drv/elmc.err"
  printf '%s\n%s\n' "$1" "-> $2" > "$W/manifest.txt"
  ( cd "$W/drv" && AOTRUN_ARGV=1 QBE_HEAP_MB=16384 \
      "$W/qelmc" NativeMain.main --ssa "$3" "$W/manifest.txt" ) > "$W/emit.log" 2>&1 || {
    tail -n 20 "$W/emit.log" >&2; die "native emit crashed (log above)"; }
  # the driver's documented refusal channel: `err <msg>` in ./elmc.err, exit 0.
  if [ -s "$W/drv/elmc.err" ]; then
    printf 'stage-spike: the native driver refused: %s\n' "$(cat "$W/drv/elmc.err")" >&2
    exit 1
  fi
}

assemble() { # <ssa> <binary>
  "$QBE" "$1" > "$2.s" || die "qbe failed on $1"
  # (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
  # QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
  PIE_FLAG=()
  if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
    PIE_FLAG=(-no-pie)
  fi
  cc "$2.s" "${PIE_FLAG[@]}" -o "$2" -lc -lm || die "cc failed to link $2"
}

run_gen() { # <bin> <text-out> <stdout> <stderr>
  ( cd "$W" && STAGE2_OUT="$2" timeout 120 "$1" Generator.main ) > "$3" 2> "$4"
}

run_prog() { # <bin> <entry> <stdout> <stderr>
  ( cd "$W" && timeout 120 "$1" "$2" ) > "$3" 2> "$4"
}

# The interpreter lane's stage-1 is NOT a compile: `--interpret` builds the
# program's Mid.Ir and EVALUATES it, so there is no .ssa, no qbe and no cc.
# The text leaves the lane as the entry's result, framed by the runtime's own
# value printer, and `strip_frame` takes it back out.
interp_gen() { # <raw-out> <text-out>
  ( cd "$CDIR" && timeout 300 node run.js --interpret Generator.text "$GEN" ) \
    > "$1" 2> "$W/interp.log" || {
      tail -n 20 "$W/interp.log" >&2; die "interp stage-1 failed (log above)"; }
  strip_frame "$1" "$2" || die "interp stage-1: no value-printer frame in $1"
}

# The printer wraps a String as `"` <bytes> `"` and a newline, and does NOT
# escape the interior (MEASURED: `"a\"b\\c\nd\te"` comes back with those bytes
# verbatim), so the text is the bytes strictly between the frame.  The frame is
# ASSERTED, not assumed: a printer that ever starts escaping FAILS here instead
# of silently shaving bytes off the text.
strip_frame() { # <raw> <out>
  local n last
  n=$(wc -c < "$1")
  [ "$n" -ge 3 ] || return 1
  [ "$(head -c 1 "$1")" = '"' ] || return 1
  last=$(tail -c 1 "$1" | od -An -tu1 | tr -d ' \n')
  [ "$last" = "10" ] || return 1
  [ "$(tail -c 2 "$1" | head -c 1)" = '"' ] || return 1
  tail -c +2 "$1" > "$1.body" || return 1
  head -c $((n - 3)) "$1.body" > "$2"
  rm -f "$1.body"
}

# ----------------------------------------------------------- prerequisites ----
if [ -x "$QBE" ]; then
  ROWS+=("$(printf '%-34s %11s' "prereq: vendor/qbe/qbe" "present")")
else
  t_start; bash "$ROOT/tools/qbe-build.sh" > "$W/qbe-build.log" 2>&1 || {
    tail -n 20 "$W/qbe-build.log" >&2; die "qbe build failed"; }
  t_stop "prereq: vendor/qbe/qbe build"
fi

if [ -f "$CDIR/compiler.js" ]; then
  ROWS+=("$(printf '%-34s %11s' "prereq: compiler.js" "present")")
else
  command -v elm >/dev/null 2>&1 || die "compiler.js missing and elm not found"
  cp -a "$CDIR/.elm-cache" "$W/elm-cache" || die "could not copy the elm cache"
  t_start
  ( cd "$CDIR" && ELM_HOME="$W/elm-cache" "$ROOT/tools/elm-make-expanded.sh" make . src/Main.elm compiler.js ) \
    > "$W/elm.log" 2>&1 || { tail -n 20 "$W/elm.log" >&2; die "elm make failed"; }
  t_stop "prereq: compiler.js build"
fi

# ----------------------------------------------------- stage 1: the emitter ----
case "$LANE" in
  node)
    t_start; emit_node "$GEN" "$W/gen.ssa" Generator.main
    t_stop "stage-1 emit (node run.js)"
    ;;
  native)
    t_start; build_driver; driver_cwd; t_stop "native driver build (emit+qbe+cc)"
    t_start; emit_native "$GEN" "$W/gen.ssa" Generator.main
    t_stop "stage-1 emit (native driver)"
    ;;
  interp)
    # ZERO NATIVE COMPILES: the program is evaluated, not emitted, so the
    # stage-1 qbe+cc and run rows below do not exist on this lane at all.
    t_start; interp_gen "$W/gen1.raw" "$W/s1.elm"
    t_stop "stage-1 eval #1 (interp lane)"
    t_start; interp_gen "$W/gen2.raw" "$W/s2.elm"
    t_stop "stage-1 eval #2 (interp lane)"
    ;;
esac

if [ "$LANE" = interp ]; then
  if [ -e "$W/gen.ssa" ]; then
    bad "interp lane: stage-1 wrote a .ssa (a native compile happened)"
  else
    ok "interp lane: stage-1 was EVALUATED (no .ssa, no qbe, no cc)"
  fi
else
  refused "$W/gen.ssa" && { bad "stage-1 emit refused: $(head -c 300 "$W/gen.ssa")"; table; exit 1; }
  t_start; assemble "$W/gen.ssa" "$W/gen"; t_stop "stage-1 qbe+cc"
  t_start; run_gen "$W/gen" "$W/s1.elm" "$W/gen1.out" "$W/gen1.err"
  t_stop "stage-1 run #1 (emit text)"
  t_start; run_gen "$W/gen" "$W/s2.elm" "$W/gen2.out" "$W/gen2.err"
  t_stop "stage-1 run #2 (emit text)"
fi

# ---- A1: the text is the generated program, not an empty file ----
[ -s "$W/s1.elm" ] || { bad "stage-1 wrote no text"; table; exit 1; }
has "A1 module header" "$W/s1.elm" "module Stage2 exposing (main)"
has "A1 unrolled pow-5 signature" "$W/s1.elm" "pow5 : Int -> Int"
has "A1 unrolled pow-5 body" "$W/s1.elm" "x * x * x * x * x"
has "A1 GADT witness type" "$W/s1.elm" "type Event from to"
has "A1 generated GADT match" "$W/s1.elm" "case ev of"
has "A1 generated arm Unlock" "$W/s1.elm" "\"unlock:\" ++ String.fromInt rec.closed"
has "A1 generated arm Open" "$W/s1.elm" "\"open:\" ++ String.fromInt rec.open"
has "A1 generated arm Close" "$W/s1.elm" "\"close:\" ++ String.fromInt rec.closed"
has "A1 generated arm Lock" "$W/s1.elm" "\"lock:\" ++ String.fromInt rec.n"
printf 'text: %s bytes, %s lines\n' "$(wc -c < "$W/s1.elm")" "$(wc -l < "$W/s1.elm")"

# ---- A2: determinism, byte for byte ----
H1="$(sha256sum "$W/s1.elm" | cut -d' ' -f1)"
H2="$(sha256sum "$W/s2.elm" | cut -d' ' -f1)"
printf 'sha256 run#1 %s\nsha256 run#2 %s\n' "$H1" "$H2"
check "A2 second generator run is byte-identical (sha256)" "$H1" "$H2"
if cmp -s "$W/s1.elm" "$W/s2.elm"; then ok "A2 cmp run#1 run#2 clean"; else bad "A2 cmp differs"; fi

# ---- A2b: THE LANE-INDEPENDENCE PIN ----
# The text is a property of the GENERATOR PROGRAM, not of the lane that ran it,
# so every lane must produce these exact bytes.  This is the assertion that ties
# the three lanes together (a lane on its own only proves it is self-consistent).
# Re-pin ONLY after re-measuring ALL THREE lanes: 35f53db3… is w39's node+native
# digest, and w42's interp lane reproduced it byte for byte.
WANT_SHA="35f53db325f3eae7f13b3dcd613e08f9de9e59cbd8e6461dd9ab250c6efda627"
check "A2b the text is the LANE-INDEPENDENT digest (all three lanes)" "$WANT_SHA" "$H1"

# --------------------------------------------------- stage 2: the recompile ----
case "$LANE" in
  node|interp)
    # The interp lane compiles stage 2 NORMALLY (that is the loop: stage-1 is
    # interpreted, stage-2 is a real compile).
    t_start; emit_node "$W/s1.elm" "$W/s2.ssa" Stage2.main
    t_stop "stage-2 emit (node run.js)"
    ;;
  native)
    t_start; emit_native "$W/s1.elm" "$W/s2.ssa" Stage2.main
    t_stop "stage-2 emit (native driver)"
    ;;
esac
if refused "$W/s2.ssa"; then
  bad "A3 stage-2 recompile REFUSED: $(head -c 300 "$W/s2.ssa")"
  table; exit 1
fi
ok "A3 stage-2 text recompiled (parse+typecheck+lower)"

t_start; assemble "$W/s2.ssa" "$W/s2"; t_stop "stage-2 qbe+cc"
t_start; run_prog "$W/s2" Stage2.main "$W/s2.out" "$W/s2.err"
t_stop "stage-2 run"
check "A3 stage-2 output exact" '"243:close:42"' "$(cat "$W/s2.out")"
printf 'stage-2 .ssa %s bytes -> binary %s bytes\n' \
  "$(wc -c < "$W/s2.ssa")" "$(wc -c < "$W/s2")"

# ------------------------------------------- A4: the negative control ----
# The SAME generated text with ONE field name changed: `to` is {} in the Lock
# branch, so `rec.closed` there must be REFUSED.  If the sed stops matching
# (the generator changed), the mutation is a no-op and the control fails loudly.
if [ "$LANE" != native ]; then
  sed 's/"lock:" ++ String.fromInt rec.n/"lock:" ++ String.fromInt rec.closed/' \
    "$W/s1.elm" > "$W/bad.elm"
  if cmp -s "$W/s1.elm" "$W/bad.elm"; then
    bad "A4 negative control: the mutation did not apply (generator text moved)"
  else
    ok "A4 negative control differs from the good text (1 token)"
    t_start
    emit_node "$W/bad.elm" "$W/bad.ssa" Stage2.main
    t_stop "A4 negative control emit"
    if refused "$W/bad.ssa"; then
      ok "A4 negative control REFUSED by the front end"
      printf '  refusal: %s\n' "$(cat "$W/bad.ssa")"
      case "$(cat "$W/bad.ssa")" in
        *"rigid"*) ok "A4 refusal is the checker's rigid-variable error" ;;
        *) bad "A4 refusal did not name a rigid type variable" ;;
      esac
    else
      bad "A4 negative control COMPILED (the checker did not run on the text)"
    fi
  fi
else
  ROWS+=("$(printf '%-34s %11s' "A4 negative control" "native lane only")")
fi

# ------------------------------------------------- A5: no debris in the repo ----
if [ -e "$ROOT/elmc.err" ]; then bad "A5 elmc.err left in the repo root"; else ok "A5 no elmc.err in the repo root"; fi
if compgen -G "$ROOT/*.ssa" >/dev/null; then bad "A5 .ssa left in the repo root"; else ok "A5 no .ssa in the repo root"; fi

# ------------------------------------------------------------------ verdict ----
table
printf '\nstage-spike (%s lane): PASS=%d FAIL=%d\n' "$LANE" "$PASS" "$FAIL"
if [ "$FAIL" -ne 0 ]; then
  printf 'STAGE-SPIKE-RED\n'
  exit 1
fi
printf 'STAGE-SPIKE-GREEN\n'
exit 0
