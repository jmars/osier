#!/usr/bin/env bash
# interp-gate.sh — THE INTERPRETER LANE'S OWN GATE (handoff-interp-typectlit).
#
# WHAT THIS PROVES.  `Mid.Interp` and the native QBE lane share ONE front end
# (`Mid.Module.compileUnitJoin`) and, since Gap-E E2, ONE typed-literal rule: an
# INTEGER token whose checker type is exactly `Float` lowers as a FLOAT.  Until
# this unit the interpreter handed that front end an EMPTY node-type map and the
# hatch hardwired OFF, so it could not flip at all.  This gate pins the
# interpreter side of the agreement two independent ways:
#
#   * RUN EQUALITY — every subject's stdout is BYTE-IDENTICAL between the native
#     binary (tools/qbe/qbe-mk.sh: emit -> vendored qbe -> cc) and
#     `node run.js --interpret`, under BOTH arms (default, and
#     QBE_NOTYPECTLIT=1).  Two lanes, two value representations, one output.
#   * THE RULE — the interpreter's OWN lowered program (`--interpret --dump`,
#     the float-free view of `Mid.Ir`) names its literal constructors per arm:
#     the flipped integer tokens are `Lit LFloat n` by default and `Lit n` under
#     the hatch, while a GENUINE float literal (`2.5`) and an Int-TYPED token
#     (`Basics.toFloat 3`'s argument) are UNCHANGED by the hatch.  That is E2's
#     rule observed in the interpreter, not inferred from a shared call site.
#
# WHAT IT DOES NOT PROVE — the interpreter's own float limits, MEASURED and
# recorded rather than papered over (all three are PRE-EXISTING: they reproduce
# identically on the pre-unit compiler):
#   1. FLOAT VALUES CANNOT BE PRINTED by this lane: the runtime's formatter
#      (`strfromd`) is not stubbed, so `main = 1 + 2.5` dies loudly instead of
#      printing a wrong digit (Mid/Interp.elm's floatScale note).
#   2. FLOAT ARITHMETIC through `rt_prim` DIVERGES: `1.5 + 2.0 == 3.5` is FALSE
#      interpreted and TRUE natively.  So the arithmetic shapes live in the
#      DUMP subject (lowered, never executed) and the RUN subject projects to
#      the comparison/equality shapes this lane gets right.
#   3. `compare` on mixed Int/Float tags disagrees with native.  Not used by
#      the run subject.
# Fixing either of the two remaining is a DIFFERENT unit: this one makes the
# lanes agree on the typed-literal RULE, which is what E2 moved.
#
# THE JOIN ROW (handoff-joinfix, added after that unit): `Prelude.join` over a
# multi-element list used to write every piece at buffer offset 0 (length
# right, bytes wrong — the last piece won, the rest stayed NUL), because this
# lane's native `Rt.byteCopyGo` arm answered the UNadvanced destination where
# runtime.mid's defun returns `dst + n` and `Rt.joinFill` threads THAT as its
# running offset.  The Join subject below is the regression row: the assembled
# report is asserted literally, so a lane that agrees with native only on a
# wrong buffer still fails, and its content equalities make the check
# independent of the printer.
#
# Usage: tools/qbe/interp-gate.sh   (exit 0 = INTERP-GREEN)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CDIR="$ROOT/osier-compiler"
W="${INTERP_GATE_DIR:-/tmp/interp-gate}"
rm -rf "$W"
mkdir -p "$W/src" "$W/native" "$W/run" "$W/dump"

pass=0
fail=0
ok() { echo "PASS $*"; pass=$((pass + 1)); }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

echo "interp-gate: artifacts in $W"

# ============================ PREREQUISITES ============================
# The vendored qbe is a build product; the elm cache is a TRACKED directory, so
# the front end is built against a /tmp COPY of it and the tree is not dirtied
# (the same rule the re-apply lane's gate used).
if [ ! -x "$ROOT/vendor/qbe/qbe" ]; then
  make -C "$ROOT/vendor/qbe" -j8 >"$W/qbe-build.log" 2>&1 ||
    { echo "interp-gate: vendor/qbe build failed (log: $W/qbe-build.log)" >&2; exit 2; }
fi
[ -x "$ROOT/vendor/qbe/qbe" ] || { echo "interp-gate: no $ROOT/vendor/qbe/qbe" >&2; exit 2; }
command -v cc >/dev/null 2>&1 || { echo "interp-gate: cc not found" >&2; exit 2; }
command -v elm >/dev/null 2>&1 || { echo "interp-gate: elm not found" >&2; exit 2; }

rm -rf "$W/elm-cache"
cp -r "$CDIR/.elm-cache" "$W/elm-cache" || { echo "interp-gate: cannot copy .elm-cache" >&2; exit 2; }
(cd "$CDIR" && ELM_HOME="$W/elm-cache" "$ROOT/tools/elm-make-expanded.sh" make . src/Main.elm compiler.js) \
  >"$W/elm-make.log" 2>&1 ||
  { echo "interp-gate: elm make failed (log: $W/elm-make.log)" >&2; tail -20 "$W/elm-make.log" >&2; exit 2; }

# ============================ SUBJECTS ============================
# Tiny/Fold/Gadt/Loop are the lane's four ordinary shapes (constant, list fold,
# user ADT + case, tail loop).  Floatmix RUNS and Floatlit is LOWERED ONLY —
# see the header's limits 1 and 2 for why those two are split.  Join RUNS: the
# multi-element `String.join` regression row (header, THE JOIN ROW).

cat >"$W/src/Tiny.elm" <<'EOF'
module Tiny exposing (main)

main =
    42
EOF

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
    area (Circle 3) + area (Square 4)
EOF

cat >"$W/src/Loop.elm" <<'EOF'
module Loop exposing (main)

count : Int -> Int -> Int
count n acc =
    if n <= 0 then
        acc

    else
        count (n - 1) (acc + 1)


main =
    count 100000 0
EOF

# THE RUN SUBJECT: E2's comparison/equality shapes, one point each, as an Int
# (this lane prints Ints; it cannot print a Float — limit 1).
cat >"$W/src/Floatmix.elm" <<'EOF'
module Floatmix exposing (main)

-- Gap-E E2's typed-literal shapes this lane can EXECUTE: a float comparison
-- with an INTEGER token on one side (`2.5 > 2`), float INEQUALITY with an
-- integer token (`2 == 2.0`), a NEGATED integer token at a Float site
-- (`-3 == -3.0`), the Int -> Float conversion (`Basics.toFloat 3 == 3.0`), and
-- a plain float literal (`3.5 == 3.5`) as the control that the flip does not
-- touch real float literals.  One point per true shape.

bit : Bool -> Int
bit b =
    if b then
        1

    else
        0


main =
    bit (2.5 > 2)
        + bit (2 == 2.0)
        + bit (-3 == -3.0)
        + bit (Basics.toFloat 3 == 3.0)
        + bit (3.5 == 3.5)
EOF

# THE JOIN SUBJECT (handoff-joinfix): multi-element `String.join` in BOTH
# separator shapes plus the degenerate lists, and pieces longer than the copy
# loop's 8-byte word step.  `render` turns two CONTENT equalities into visible
# characters, so agreeing on a wrong buffer cannot pass: the assembled report
# is asserted literally below.
cat >"$W/src/Join.elm" <<'EOF'
module Join exposing (main)

render : Bool -> String
render b =
    if b then
        "T"

    else
        "F"


main : String
main =
    String.join " "
        [ String.join "" [ "aaaa", "bbbb", "cccc" ]
        , String.join "," [ "a", "b", "c" ]
        , String.join "" []
        , String.join "-" [ "only" ]
        , String.join "/" [ "0123456789", "abcdefghij", "0123456789" ]
        , render (String.join "," [ "a", "b", "c" ] == "a,b,c")
        , render (String.join "" [ "aaaa", "bbbb", "cccc" ] == "aaaabbbbcccc")
        ]
EOF

# THE RULE SUBJECT: every E2 shape, INCLUDING the arithmetic ones the lane
# cannot execute.  Lowered only (--dump), so its literals are observable
# without its values being computed.
cat >"$W/src/Floatlit.elm" <<'EOF'
module Floatlit exposing (main)

render : Bool -> String
render b =
    if b then
        "T"

    else
        "F"


main =
    Prelude.join " "
        [ render (1 + 2.5 == 3.5)
        , render (2.5 > 2)
        , render (2 == 2.0)
        , render (compare 2 2.0 == EQ)
        , render (-3 + 0.0 == -3.0)
        , render (Basics.toFloat 3 == 3.0)
        , render (3 * 1.5 == 4.5)
        , render (7 / 2 == 3.5)
        ]
EOF

# ============================ RUN EQUALITY ============================
# <name> <entry> — build native, run both lanes under one arm, compare bytes.
run_arm() { # <arm> <name> <entry>
  local arm="$1" name="$2" entry="$3"
  local src="$W/src/$name.elm"
  local ndir="$W/native/$arm-$name"
  local label="$name/$arm"
  local f="$name-$arm"

  if [ "$arm" = "hatch" ]; then
    QBE_NOTYPECTLIT=1 bash "$ROOT/tools/qbe/qbe-mk.sh" "$src" "$entry" "$ndir" \
      >"$ndir.log" 2>&1
  else
    bash "$ROOT/tools/qbe/qbe-mk.sh" "$src" "$entry" "$ndir" >"$ndir.log" 2>&1
  fi
  local brc=$?
  if [ $brc -ne 0 ] || [ ! -x "$ndir/$name" ]; then
    bad "$label: native build failed (log: $ndir.log)"
    return
  fi

  # The native binary takes the entry key as argv[1] (qbe-mk.sh's rt main).
  ( cd "$W/run" && timeout 300 "$ndir/$name" "$entry" ) >"$W/out/$f.native" 2>&1
  local nrc=$?
  ( cd "$CDIR" && QBE_NOTYPECTLIT="$([ "$arm" = "hatch" ] && echo 1 || echo 0)" \
    timeout 300 node run.js --interpret "$entry" "$src" ) >"$W/out/$f.interp" 2>/dev/null
  local irc=$?

  if [ $nrc -ne 0 ] || [ $irc -ne 0 ]; then
    bad "$label: exit codes differ from success (native $nrc, interp $irc)"
    return
  fi
  if cmp -s "$W/out/$f.native" "$W/out/$f.interp"; then
    ok "$label: native == interpreted ($(wc -c <"$W/out/$f.native") B: $(tr -d '\n' <"$W/out/$f.native"))"
  else
    bad "$label: native != interpreted"
    echo "    native: $(od -An -c "$W/out/$f.native" | head -3 | tr '\n' ' ')"
    echo "    interp: $(od -An -c "$W/out/$f.interp" | head -3 | tr '\n' ' ')"
  fi
}

mkdir -p "$W/out"
for subject in "Tiny Tiny" "Fold Fold" "Gadt Gadt" "Loop Loop" "Floatmix Floatmix" "Join Join"; do
  set -- $subject
  for arm in default hatch; do
    run_arm "$arm" "$1" "$2.main"
  done
done

# The run subject's answer is E2's five shapes all TRUE: a lane that disagreed
# on any one of them prints a different number, so the byte compare above is the
# whole claim — but the NUMBER is also asserted, so a subject that stopped
# exercising a shape cannot pass by agreeing on a wrong count.
if [ "$(tr -d '\n' <"$W/out/Floatmix-default.native")" = "5" ]; then
  ok "Floatmix/answer: the run subject answers 5 (every E2 shape it executes is TRUE)"
else
  bad "Floatmix/answer: expected 5, got '$(tr -d '\n' <"$W/out/Floatmix-default.native")'"
fi

# The join report is asserted LITERALLY as well: the byte compare above is
# "the two lanes agree", and this is "they agree on the RIGHT bytes".  A lane
# that copied every piece to offset 0 answers `"` + the last piece + NULs — the
# report is a single line of the assembled text, so the separators and the
# piece order are all visible in it.
JOIN_ANSWER='"aaaabbbbcccc a,b,c  only 0123456789/abcdefghij/0123456789 T T"'
if [ "$(tr -d '\n' <"$W/out/Join-default.native")" = "$JOIN_ANSWER" ]; then
  ok "Join/answer: the report is the joined text, every separator in place"
else
  bad "Join/answer: expected $JOIN_ANSWER, got '$(tr -d '\n' <"$W/out/Join-default.native")'"
fi

# ============================ THE RULE (per arm) ============================
# The interpreter's own lowering, under both arms.  `Lit LFloat n` IS E2's rule:
# an integer token the checker typed Float, materialized as a float.
dump_arm() { # <arm>
  local arm="$1"
  ( cd "$CDIR" && QBE_NOTYPECTLIT="$([ "$arm" = "hatch" ] && echo 1 || echo 0)" \
    timeout 300 node run.js --interpret --dump Floatlit.main "$W/src/Floatlit.elm" ) \
    >"$W/dump/$arm.txt" 2>/dev/null
}

dump_arm default
dump_arm hatch

flips_default=$(grep -c '^Lit LFloat(' "$W/dump/default.txt")
flips_hatch=$(grep -c '^Lit LFloat(' "$W/dump/hatch.txt")

# MEASURED shape of this subject: 19 float-typed literals by default (11 genuine
# float literals + 8 flipped integer tokens) and 11 under the hatch.
if [ "$flips_default" = "19" ] && [ "$flips_hatch" = "11" ]; then
  ok "rule/flip-count: $flips_default float literals by default, $flips_hatch under QBE_NOTYPECTLIT=1 — the 8 integer tokens are the difference"
else
  bad "rule/flip-count: expected 19 default / 11 hatch, got $flips_default / $flips_hatch"
fi

# A token BY NAME, in both arms.  The counts are exact because a GENUINE float
# literal can render the same digits as a flipped integer token (`2.0` -> "2"),
# so "is this spelling absent" is only meaningful for a spelling no real float
# literal in the subject produces: `1`, `7`, and the `-3`/`2` counts below.
count_lit() { # <file> <exact line>
  grep -cFx "$2" "$1"
}

# `1` and `7`: no float literal in the subject is 1.0 or 7.0, so the spelling
# moves cleanly with the arm.
if [ "$(count_lit "$W/dump/default.txt" 'Lit LFloat(1)')" = "1" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit LFloat(1)')" = "0" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit 1')" = "1" ]; then
  ok "rule/flip: '1' is 'Lit LFloat(1)' by default and 'Lit 1' under QBE_NOTYPECTLIT=1"
else
  bad "rule/flip: '1' did not move between the arms as E2's rule says"
fi
if [ "$(count_lit "$W/dump/default.txt" 'Lit LFloat(7)')" = "1" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit LFloat(7)')" = "0" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit 7')" = "1" ]; then
  ok "rule/flip: '7' (the numerator of \`7 / 2\`) is 'Lit LFloat(7)' by default and 'Lit 7' under the hatch"
else
  bad "rule/flip: '7' did not move between the arms as E2's rule says"
fi

# The shapes whose digit spelling a genuine float literal also produces are
# counted instead: the four `2` tokens and the one `-3` token are integer
# spellings ONLY under the hatch.
if [ "$(count_lit "$W/dump/default.txt" 'Lit 2')" = "0" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit 2')" = "4" ]; then
  ok "rule/flip: the four '2' tokens ('2.5 > 2', '2 == 2.0', 'compare 2 2.0', '7 / 2') are integer spellings only under the hatch"
else
  bad "rule/flip: expected 0 default / 4 hatch 'Lit 2' lines, got $(count_lit "$W/dump/default.txt" 'Lit 2') / $(count_lit "$W/dump/hatch.txt" 'Lit 2')"
fi
if [ "$(count_lit "$W/dump/default.txt" 'Lit -3')" = "0" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit -3')" = "1" ]; then
  ok "rule/flip: the NEGATED token '-3' is a float literal by default and an integer spelling under the hatch"
else
  bad "rule/flip: expected 0 default / 1 hatch 'Lit -3' lines, got $(count_lit "$W/dump/default.txt" 'Lit -3') / $(count_lit "$W/dump/hatch.txt" 'Lit -3')"
fi

# THE DENY DIRECTION, in the same subject: a GENUINE float literal is not the
# flip's business, and an Int-TYPED token never flips even at a Float-typed
# function boundary (`Basics.toFloat : Int -> Float` takes an Int) — so its
# `Lit 3` line is present under BOTH arms, and the hatch adds only the OTHER 3
# (`3 * 1.5`'s, which the checker does type Float).
if [ "$(count_lit "$W/dump/default.txt" 'Lit LFloat(2.5)')" = "2" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit LFloat(2.5)')" = "2" ]; then
  ok "rule/deny: the genuine float literal '2.5' is a float literal under BOTH arms (the hatch moves tokens, not floats)"
else
  bad "rule/deny: expected 2 'Lit LFloat(2.5)' lines in both arms, got $(count_lit "$W/dump/default.txt" 'Lit LFloat(2.5)') / $(count_lit "$W/dump/hatch.txt" 'Lit LFloat(2.5)')"
fi
if [ "$(count_lit "$W/dump/default.txt" 'Lit 3')" = "1" ] &&
   [ "$(count_lit "$W/dump/hatch.txt" 'Lit 3')" = "2" ]; then
  ok "rule/deny: the Int-typed argument of 'Basics.toFloat 3' stays 'Lit 3' under BOTH arms (only checker-Float tokens flip)"
else
  bad "rule/deny: expected 1 default / 2 hatch 'Lit 3' lines, got $(count_lit "$W/dump/default.txt" 'Lit 3') / $(count_lit "$W/dump/hatch.txt" 'Lit 3')"
fi

# ============================ THE EMITTER'S OWN ARM ============================
# The interpreter change must not move the native lane, and the two-arm compare
# above must not be vacuous: the emitter's .ssa for the rule subject DIFFERS
# between the arms (the hatch is live natively), while the DEFAULT .ssa is
# byte-identical to the pre-unit reference taken from f31ee20 before the first
# edit of this unit (INTERP_TYPECTLIT_REF below).
emit_ssa() { # <arm> <src> <entry> <out.ssa>
  ( cd "$CDIR" && QBE=1 QBE_ENTRY="$3" QBE_NOTYPECTLIT="$([ "$1" = "hatch" ] && echo 1 || echo 0)" \
    timeout 300 node run.js "$2" "$4" ) >/dev/null 2>&1
}
emit_ssa default "$W/src/Floatlit.elm" "Floatlit.main" "$W/dump/Floatlit.default.ssa"
emit_ssa hatch "$W/src/Floatlit.elm" "Floatlit.main" "$W/dump/Floatlit.hatch.ssa"

if cmp -s "$W/dump/Floatlit.default.ssa" "$W/dump/Floatlit.hatch.ssa"; then
  bad "emit/arm: the emitter's .ssa is IDENTICAL under both arms — the hatch is dead, so the two-arm compare proves nothing"
else
  ok "emit/arm: the emitter's .ssa DIFFERS between the arms (the hatch is live natively too)"
fi

# The reference, MEASURED at f538e77 (the let* landing's seed freeze) after emit
# legitimately moved under it: E3a's specialiser types literal operands and
# Floatlit is a typed-literal subject (that arc re-froze the corpus baseline;
# this pin follows the same rule — the lander of an emit-moving change re-pins).
INTERP_TYPECTLIT_REF="5f972a667c255fc64ec85dd5402b9ac92c5b43c2d08d4f07ed7fbcebefca8063"
got=$(sha256sum "$W/dump/Floatlit.default.ssa" | cut -d' ' -f1)
if [ "$got" = "$INTERP_TYPECTLIT_REF" ]; then
  ok "emit/default: .ssa sha256 $got == the f538e77 reference (the native lane is untouched by this unit)"
else
  bad "emit/default: .ssa sha256 $got != the f538e77 reference $INTERP_TYPECTLIT_REF"
fi

# ============================ THE MOVED FIXTURES, NATIVELY ============================
# E2 moved exactly these five artifacts; their expected files are the tree's own
# pin, so this gate re-runs them natively to prove the interpreter unit moved
# nothing the emitter produces.
for name in floatmix floatcmp floatineq cmporder strunit; do
  case "$name" in
    floatmix) entry="Floatmix.main" ;;
    floatcmp) entry="Floatcmp.main" ;;
    floatineq) entry="Floatineq.main" ;;
    cmporder) entry="CmpOrder.main" ;;
    strunit) entry="StrUnit.main" ;;
  esac
  src="$ROOT/tests/elm-fixtures/$name.elm"
  dir="$W/native/fix-$name"
  if ! bash "$ROOT/tools/qbe/qbe-mk.sh" "$src" "$entry" "$dir" >"$dir.log" 2>&1; then
    bad "fixture/$name: native build failed (log: $dir.log)"
    continue
  fi
  out="$( cd "$W/run" && timeout 300 "$dir/$name" "$entry" )"
  exp="$(cat "$ROOT/tests/elm-fixtures/expected/$name.txt")"
  if [ "$out" = "$exp" ]; then
    ok "fixture/$name: native stdout == tests/elm-fixtures/expected/$name.txt"
  else
    bad "fixture/$name: native stdout '$out' != expected '$exp'"
  fi
done

# ============================ VERDICT ============================
echo "interp-gate: $pass passed, $fail failed"
if [ "$fail" -ne 0 ]; then
  echo "INTERP-RED"
  exit 1
fi
echo "INTERP-GREEN"
exit 0
