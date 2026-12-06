#!/usr/bin/env bash
# native-interp-gate.sh — THE NODE-FREE INTERPRETER LANE'S OWN GATE
# (handoff-tooling-g1g2, G2; the driver lane itself is handoff-native-interp).
#
# WHAT THIS PROVES.  The compiler can be built FROM ITS OWN `.ssa` (tools/qbe/
# qbe-selfhost.sh) and that native compiler carries a `--interpret` arm
# (selfhost/NativeMain.elm, `Ok ("--interpret" :: rest)`): the same front end,
# `Mid.Interp` instead of the emitter, so a program is EVALUATED with no node
# process anywhere in the loop.  This gate byte-compares that lane against the
# native QBE binaries of the same subjects — the driver's interpreted stdout vs
# `tools/qbe/qbe-mk.sh`'s compiled program.  `tools/qbe/interp-gate.sh` is the
# other half of the agreement (`node run.js --interpret` vs native); this one is
# what a node-free run rests on.
#
# THE PAYLOAD CONTRACT (NativeMain.elm's header, verbatim): the driver prints
# the interpreter's own answer — `ok <code> <outhex>|<errhex>` or `err <msg>` —
# as its model line, and the runtime printer QUOTES a String, so the line
# arrives as `"ok 0 2268…|"`.  The decoder below therefore SEARCHES for the
# payload shape instead of anchoring on the quotes; the program's real bytes
# survive as the hex field and are decoded before the compare.
#
# THE FLAKE, AND WHY IT IS EXIT 3 (ledger #194, TODOS group C1; measured by
# handoff-native-interp over 25 runs: 11 green / 14 dead).  The driver's OWN
# word-arm midgc intermittently dies at the same phase a green run reaches
# (~94 s) claiming `midgc: out of memory: heap at its ceiling of N MB` while
# peak RSS stayed at 627 MB — at EVERY heap tried, 4096…65536 MB — and twice
# with the second voice `payload read on a word that is neither a fixnum nor a
# heap object`.  That is a MAIN-LINEAGE runtime defect, not the lane's answer,
# so the row is classified FLAKE and the run exits 3: a flake can never read as
# a pass.  Any other failure — a nonzero exit without those markers, an
# unparsable payload, an `err` payload, a byte mismatch, a timeout — is FAIL and
# exits 1.  When C1 is fixed, the FLAKE class becomes an ordinary FAIL and this
# script needs no change.
#
# DEFAULT ROWS: Tiny (a constant string — the shortest full round trip) and Gadt
# (a user ADT + case).  `NATIVE_INTERP_SLOW=1` opts into Fold (a recursive list
# fold) and Loop (a 1,000,000-hop self tail call), which are minutes each on
# this host — the owner's no-30-minute-gate rule.
#
# THIS TOOL IS STANDALONE: no gate invokes it, and nothing here is registered
# in tests/elm-fixtures/.  It is the harness, not a CI row — it costs a
# whole-compiler emit plus a subject per row.
#
# Usage: tools/qbe/native-interp-gate.sh        (exit 0 = NATIVE-INTERP-GREEN)
#
# Env:
#   QBE_HEAP_MB            GC heap for the native driver.  DEFAULT 16384 (the
#                          value handoff-native-interp measured every row at).
#   NATIVE_INTERP_SLOW=1   add the Fold and Loop rows.
#   NATIVE_INTERP_TIMEOUT  per-row wall clock, seconds (default 900: the native
#                          front end is ~60x slower per byte than V8 — a Tiny
#                          row is ~94 s — and the flake lands around there).
#   NATIVE_INTERP_DIR      scratch dir instead of a fresh mktemp -d (kept).
#   NATIVE_INTERP_SSA      reuse an existing selfhost .ssa (skips the emit).
#   NATIVE_INTERP_DRIVER   reuse an existing native driver (skips emit+qbe+cc).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CDIR="$ROOT/osier-compiler"
HEAP_MB="${QBE_HEAP_MB:-16384}"
SLOW="${NATIVE_INTERP_SLOW:-0}"
ROW_TIMEOUT="${NATIVE_INTERP_TIMEOUT:-900}"

if [ -n "${NATIVE_INTERP_DIR:-}" ]; then
  W="$NATIVE_INTERP_DIR"
  mkdir -p "$W"
  CLEAN=0
else
  W="$(mktemp -d "${TMPDIR:-/tmp}/native-interp-gate.XXXXXX")" || exit 2
  CLEAN=1
fi
[ "$CLEAN" = 1 ] && trap 'rm -rf "$W"' EXIT
mkdir -p "$W/src" "$W/native" "$W/run" "$W/out"

pass=0
fail=0
flake=0
ok()   { echo "PASS   $*"; pass=$((pass + 1)); }
bad()  { echo "FAIL   $*"; fail=$((fail + 1)); }
flaky(){ echo "FLAKE  $*"; flake=$((flake + 1)); }
now()  { date +%s%N; }
ms()   { echo $(( ($2 - $1) / 1000000 )); }

echo "native-interp-gate: artifacts in $W (QBE_HEAP_MB=$HEAP_MB)"

# ============================ PREREQUISITES ============================
# The emit below is `node run.js --batch` (the STOCK compiler), so compiler.js
# must exist — build.sh makes it, and this gate does not build it.
command -v node >/dev/null 2>&1 || { echo "native-interp-gate: node not found" >&2; exit 2; }
command -v jq   >/dev/null 2>&1 || { echo "native-interp-gate: jq not found" >&2; exit 2; }
command -v cc   >/dev/null 2>&1 || { echo "native-interp-gate: cc not found" >&2; exit 2; }
MANIFEST="$CDIR/selfhost/manifest.json"
[ -f "$MANIFEST" ] || { echo "native-interp-gate: no $MANIFEST" >&2; exit 2; }
# The interpreter IS a selfhost source (Mid/Interp.elm is in the explicit list);
# a manifest that lost it would build a driver with no --interpret lane and this
# gate would spend its emit discovering that.
grep -q 'Mid/Interp.elm' "$MANIFEST" \
  || { echo "native-interp-gate: $MANIFEST does not list src/Mid/Interp.elm — the --interpret lane is not in this driver" >&2; exit 2; }
if [ -z "${NATIVE_INTERP_SSA:-}${NATIVE_INTERP_DRIVER:-}" ]; then
  [ -f "$CDIR/compiler.js" ] \
    || { echo "native-interp-gate: $CDIR/compiler.js missing (run osier-compiler/build.sh once)" >&2; exit 2; }
fi
QBE="$ROOT/vendor/qbe/qbe"
if [ -z "${NATIVE_INTERP_DRIVER:-}" ] && [ ! -x "$QBE" ]; then
  echo "native-interp-gate: $QBE missing — building it (tools/qbe-build.sh)" >&2
  "$ROOT/tools/qbe-build.sh" >&2 || { echo "native-interp-gate: qbe build failed" >&2; exit 2; }
fi

# ============================ THE DRIVER ============================
# A compiler built from the selfhost manifest's own .ssa: emit -> qbe -> cc.
# NOTHING is written into the tree (every artifact lands in $W).
DRIVER="${NATIVE_INTERP_DRIVER:-$W/qelmc}"
if [ -n "${NATIVE_INTERP_DRIVER:-}" ]; then
  [ -x "$DRIVER" ] || { echo "native-interp-gate: NATIVE_INTERP_DRIVER=$DRIVER is not executable" >&2; exit 2; }
  echo "driver: REUSING $DRIVER"
else
  SSA="${NATIVE_INTERP_SSA:-$W/selfhost.ssa}"
  if [ -n "${NATIVE_INTERP_SSA:-}" ]; then
    echo "emit: SKIPPED (reusing $SSA)"
  else
    t0=$(now)
    jq --arg out "$SSA" '.groups[0].output = $out' "$MANIFEST" > "$W/emit.json" \
      || { echo "native-interp-gate: cannot write the emit manifest" >&2; exit 2; }
    ( cd "$ROOT" && RUN_STACK_KB="${RUN_STACK_KB:-131072}" node "$CDIR/run.js" --batch "$W/emit.json" ) \
      > "$W/emit.log" 2>&1
    emit_rc=$?
    t1=$(now)
    # run.js exits 0 on a compile error — the payload lands in the OUTPUT FILE.
    if [ "$emit_rc" != 0 ] || head -c 4 "$SSA" 2>/dev/null | grep -q '^err ' || [ ! -s "$SSA" ]; then
      echo "native-interp-gate: the stock compiler failed to emit the selfhost .ssa (log: $W/emit.log)" >&2
      head -c 300 "$SSA" >&2 2>/dev/null; echo >&2
      exit 2
    fi
    echo "emit: $(ms "$t0" "$t1") ms $(wc -c <"$SSA") B .ssa"
  fi
  t0=$(now)
  "$QBE" "$SSA" > "$W/selfhost.s" || { echo "native-interp-gate: qbe failed" >&2; exit 2; }
  t1=$(now)
  echo "qbe:  $(ms "$t0" "$t1") ms $(wc -c <"$W/selfhost.s") B .s"
  t0=$(now)
  # (VAL-REMOVAL V1/U1c-2a D11) the same rule as tools/qbe/qbe-mk.sh: a
  # QBE_WORDWIDTH=32 link is non-PIE so static data stays below 2^28.
  PIE_FLAG=()
  if [ "${QBE_WORDWIDTH:-64}" = "32" ]; then
    PIE_FLAG=(-no-pie)
  fi
  cc "$W/selfhost.s" "${PIE_FLAG[@]}" -o "$DRIVER" -lc -lm \
    || { echo "native-interp-gate: cc failed to link the driver" >&2; exit 2; }
  t1=$(now)
  echo "cc:   $(ms "$t0" "$t1") ms $(wc -c <"$DRIVER") B driver"
fi

# ============================ SUBJECTS ============================
# Tiny: a constant String — the shortest full round trip (front end, machine,
# printer), and the row w43 measured first.
cat >"$W/src/Tiny.elm" <<'EOF'
module Tiny exposing (main)

main =
    "hello-interp"
EOF

# Gadt: a user ADT + case with a payload — the lane's ordinary shape, three
# bytes of output so a wrong answer cannot hide inside a long print.
cat >"$W/src/Gadt.elm" <<'EOF'
module Gadt exposing (main)

type Shape
    = Circle Int
    | Square Int


area : Shape -> Int
area s =
    case s of
        Circle r ->
            r * r

        Square w ->
            w * w


main =
    area (Circle 7) + area (Square 3)
EOF

# Fold: recursion over a list (SLOW row).
cat >"$W/src/Fold.elm" <<'EOF'
module Fold exposing (main)

sum : List Int -> Int
sum xs =
    case xs of
        x :: rest ->
            x + sum rest

        [] ->
            0


main =
    sum [ 1, 2, 3, 4, 5 ]
EOF

# Loop: a 1,000,000-hop self tail call (SLOW row) — the interpreter's byte-array
# memory running as native-compiled word-arm code must complete flat.
cat >"$W/src/Loop.elm" <<'EOF'
module Loop exposing (main)

loop : Int -> Int
loop n =
    if n <= 0 then
        0
    else
        loop (n - 1)


main =
    loop 1000000
EOF

# ============================ THE ROW ============================
# hex_to_bytes <hex> — the payload's hex field -> raw bytes on stdout.
hex_to_bytes() {
  printf '%b' "$(printf '%s' "$1" | sed 's/../\\x&/g')"
}

# decode_payload <file> — the driver's model line -> "<code>\t<outhex>\t<errhex>".
# The line is QUOTED by the runtime printer, so the shape is SEARCHED for.
decode_payload() {
  local raw
  raw="$(tr -d '\n' < "$1")"
  if [[ "$raw" =~ (ok[[:space:]]+([0-9]+)[[:space:]]+([0-9a-f]*)\|([0-9a-f]*)) ]]; then
    printf '%s\t%s\t%s\n' "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
    return 0
  fi
  return 1
}

# is_flake <stdout file> <stderr file> — the C1 flake's two voices.
is_flake() {
  grep -q -e 'midgc: out of memory' -e 'heap at its ceiling' -e 'payload read on a word that is neither' "$1" "$2" 2>/dev/null
}

# row <subject> <entry key> — build the native twin, run BOTH lanes, compare.
row() {
  local name="$1" entry="$2" src="$W/src/$1.elm"
  local ndir="$W/native/$name"

  if ! bash "$ROOT/tools/qbe/qbe-mk.sh" "$src" "$entry" "$ndir" >"$W/out/$name.native-build.log" 2>&1; then
    bad "$name: native build failed (log: $W/out/$name.native-build.log)"
    return
  fi
  # The native binary takes the entry key as argv[1] (qbe-mk.sh's rt main).
  ( cd "$W/run" && timeout "$ROW_TIMEOUT" "$ndir/$name" "$entry" ) \
    >"$W/out/$name.native" 2>&1
  local nrc=$?

  local t0 t1
  t0=$(now)
  ( cd "$ROOT" && AOTRUN_ARGV=1 QBE_HEAP_MB="$HEAP_MB" \
      timeout "$ROW_TIMEOUT" "$DRIVER" NativeMain.main --interpret "$entry" "$src" ) \
    >"$W/out/$name.driver" 2>"$W/out/$name.driver.err"
  local drc=$?
  t1=$(now)

  if [ "$drc" != 0 ] || ! decode_payload "$W/out/$name.driver" > "$W/out/$name.payload"; then
    if is_flake "$W/out/$name.driver" "$W/out/$name.driver.err"; then
      flaky "$name: the driver died in its own GC (the C1 word-arm midgc flake) — $(grep -h -m1 -e 'midgc' -e 'heap at its ceiling' -e 'payload read' "$W/out/$name.driver" "$W/out/$name.driver.err" | head -1)"
    else
      bad "$name: no payload from the driver (rc $drc, $(ms "$t0" "$t1") ms; stdout: $W/out/$name.driver, stderr: $W/out/$name.driver.err)"
      head -c 300 "$W/out/$name.driver.err" >&2; echo >&2
    fi
    return
  fi

  local code outhex errhex
  IFS=$'\t' read -r code outhex errhex < "$W/out/$name.payload"
  if [ "$code" != "0" ] || [ -n "$errhex" ]; then
    bad "$name: the interpreted program answered code $code with err '$(hex_to_bytes "$errhex")'"
    return
  fi
  hex_to_bytes "$outhex" > "$W/out/$name.interp"

  if [ "$nrc" != 0 ]; then
    bad "$name: the NATIVE twin exited $nrc (its output is not a program answer)"
    return
  fi
  if cmp -s "$W/out/$name.native" "$W/out/$name.interp"; then
    ok "$name: native == the driver's --interpret ($(wc -c <"$W/out/$name.interp") B: $(tr -d '\n' <"$W/out/$name.interp"), $(ms "$t0" "$t1") ms interpreted)"
  else
    bad "$name: native != the driver's --interpret"
    echo "    native:     $(od -An -c "$W/out/$name.native" | head -3 | tr '\n' ' ')"
    echo "    interpreted:$(od -An -c "$W/out/$name.interp" | head -3 | tr '\n' ' ')"
  fi
}

row Tiny Tiny.main
row Gadt Gadt.main
if [ "$SLOW" = "1" ]; then
  row Fold Fold.main
  row Loop Loop.main
else
  echo "SKIP   Fold, Loop (NATIVE_INTERP_SLOW=1 opts in: minutes each on this host)"
fi

# ============================ VERDICT ============================
echo "native-interp-gate: $pass pass / $fail fail / $flake flake"
if [ "$fail" != 0 ]; then
  echo "NATIVE-INTERP-FAIL"
  exit 1
fi
if [ "$flake" != 0 ]; then
  # NEVER 0 on a flake: the lane's answer was not observed on that row.
  echo "NATIVE-INTERP-FLAKE (C1: the driver's own word-arm midgc; the row's answer is UNOBSERVED, not wrong)"
  exit 3
fi
echo "NATIVE-INTERP-GREEN"
exit 0
