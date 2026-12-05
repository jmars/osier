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
# WHAT IT DID NOT PROVE UNTIL handoff-interpfloat — this lane's own float
# limits, MEASURED rather than papered over, and now CLOSED (see THE FLOAT
# SURFACE below, which is what replaced them):
#   1. FLOAT VALUES COULD NOT BE PRINTED: the runtime's formatter had no
#      `strfromd` host stub, so `main = 1 + 2.5` died loudly.  CLOSED — the
#      runtime's own `Rt.floatText` prints, byte-identically to native, and
#      `fixture/floatkernel` + `Floatlist` are the rows.
#   2. FLOAT ARITHMETIC through `rt_prim` DIVERGED: `1.5 + 2.0 == 3.5` was
#      FALSE interpreted and TRUE natively.  CLOSED — a raw float word is a
#      handle into the exact double now (Mid/Interp.elm's `floatWord`), and
#      `Floatarith` is the row.
#   3. `compare` on mixed Int/Float tags still disagrees with native.  Not used
#      by any subject here; it is the one limit this gate leaves open.
# `compare` was never the rule's business: this gate makes the lanes agree on
# the typed-literal RULE (E2) and, since handoff-interpfloat, on the float
# SURFACE.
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
# THE TUPLE ROWS (handoff-b6): a tuple is a cons chain whose LAST ELEMENT IS THE
# RAW TAIL, a list's is NIL-tailed — two different shapes.  This lane used to
# build the LIST shape for a Tup, so the LAST element of every tuple read as the
# extra cell's tagged pointer (1 -> 80 and 2 -> 160 through `n * 10`, "[?]"
# through String.fromInt), while non-last elements read correctly.  The Tuples
# subject is the stride matrix: 2-tuple pattern match in both element orders, a
# 3-tuple (all Int, and String/Int/Bool), a Bool element first and last,
# Tuple.first/Tuple.second on Int and String, and the two original probes.
# Both lanes must agree AND the interpreted bytes are asserted literally.
#
# THE EQUALITY ROWS (handoff-b8): `==` on two cons cells, tuples or records is
# `Rt.deepEq`, whose cons arm continues the walk only if
# `payload32(<the boolean it just computed>, 0) != 0`.  That boolean is an
# IMMEDIATE on the word arm, and this lane's `payload32` mirror
# (`Mid.Interp.payloadField32`) had only the HEAP arm — the flag read answered 0
# for `true`, so every walk answered FALSE: `[1,2] == [1,2]` was FALSE
# interpreted and TRUE native, and so were tuples and records (while `[] == []`
# and the scalars were right, which is what made it look like a layout bug).  The
# Eqchains subject is the matrix — equal AND unequal rows, lists, nested lists,
# empty, strings, tuples, records with a list field, a scalar record, and the
# scalar controls — with the interpreted bytes asserted literally.
#
# THE B9 PINS (the corpus fixtures, at the end): `arraybasic` and `dictstress`,
# the two fixtures this lane was measured divergent on (20919 / 1533355 vs the
# tree's 20799 / 1533354), interpreted and compared byte-for-byte against the
# same `tests/elm-fixtures/expected/` files the native gate rows assert.
#
# THE DIVISION SUBJECT (B10): `//` at magnitudes Elm's own `//` (= `(a/b)|0`)
# wraps — 2^50-scale quotients, all four sign combinations, the
# truncate-toward-zero row, and the `String.fromInt` rows the Prelude's decimal
# loop used to corrupt.
#
# THE UNIT-PATTERN SUBJECT (B4) and THE PLATFORM SUBJECT (B5): `()` is
# `LSymbol "()"` on both sides of a match, so a unit pattern needed the
# symbol-literal arm to read the NAME (`payload(v, 0)`) instead of treating the
# tagged cell as a C-string — without it every `config.init ()` died
# "non-exhaustive case".  With it, a hello-world `Platform.worker` runs
# interpreted end to end (its `Io.writeString` reaches a `StreamRef`, which this
# lane now resolves through `Rt.value` exactly as Lower emits it) and a
# `Platform.program`'s init runs too (asserted interpreted-only: the two boots
# differ after `init` — native DRIVES the Program, this boot prints it).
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
# the split predates handoff-interpfloat (when this lane could neither print a
# float nor add two); both halves still earn their keep, the lowered one as
# E2's rule witness and the run one as the Int-projected control.  The float
# SURFACE itself is measured by THE FLOAT SURFACE section's own subjects.
# Join RUNS: the multi-element `String.join` regression row (header, THE JOIN
# ROW).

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

# THE TUPLE SUBJECT (handoff-b6): THE STRIDE MATRIX for the interpreter's tuple
# layout.  A tuple is a cons chain whose LAST ELEMENT IS THE RAW TAIL
# (`(a, b, c)` = `cons(a, cons(b, c))`, Mid.Qbe.Lower.buildTuple), while a LIST
# is `cons(a, cons(b, cons(c, nil)))` — two DIFFERENT shapes, and the reader
# (FromAst.tupleMatch's `[Snd]*j ++ [Fst]` / `[Snd]*(n-1)` paths over
# Interp.stepOnce's FstStep/SndStep) assumes the tuple one.  The pre-fix lane
# built the LIST shape, so every LAST element read landed on the extra cell's
# tagged pointer: `String.fromInt` answered "[?]" and `n * 10` came out 8x
# (1 -> 80, 2 -> 160).  One point per element POSITION, per element TYPE, and
# per reader, so an element-index-dependent regression cannot hide:
#   * the plan's two original probes, verbatim (arm, Tuple.second * 10);
#   * a 2-tuple pattern match String+Int and the same pair REVERSED;
#   * a 3-tuple all-Int (element 2 is the raw tail) and a mixed
#     String/Int/Bool one;
#   * a Bool element in FIRST and in LAST position;
#   * Tuple.first/Tuple.second on Int and on String elements.
cat >"$W/src/Tuples.elm" <<'EOF'
module Tuples exposing (main)

bit : Bool -> String
bit b =
    if b then
        "T"

    else
        "F"


arm : ( String, Int ) -> String
arm ( name, n ) =
    String.fromInt (n * 10)


p2si : ( String, Int ) -> String
p2si ( s, i ) =
    s ++ "/" ++ String.fromInt i


p2is : ( Int, String ) -> String
p2is ( i, s ) =
    String.fromInt i ++ "/" ++ s


p3iii : ( Int, Int, Int ) -> String
p3iii ( a, b, c ) =
    String.fromInt a ++ "," ++ String.fromInt b ++ "," ++ String.fromInt c


p3sib : ( String, Int, Bool ) -> String
p3sib ( s, i, b ) =
    s ++ "," ++ String.fromInt i ++ "," ++ bit b


p2bi : ( Bool, Int ) -> String
p2bi ( b, i ) =
    bit b ++ "," ++ String.fromInt i


p2ib : ( Int, Bool ) -> String
p2ib ( i, b ) =
    String.fromInt i ++ "," ++ bit b


main : String
main =
    Prelude.join "|"
        [ arm ( "a", 1 )
        , String.fromInt (Tuple.second ( "b", 2 ) * 10)
        , p2si ( "x", 3 )
        , p2is ( 4, "y" )
        , p3iii ( 5, 6, 7 )
        , p3sib ( "z", 8, True )
        , p2bi ( False, 9 )
        , p2ib ( 10, True )
        , String.fromInt (Tuple.first ( 11, 22 ))
        , String.fromInt (Tuple.second ( 11, 22 ))
        , Tuple.first ( "s", 33 )
        , String.fromInt (Tuple.second ( "s", 44 ))
        ]
EOF

# THE EQUALITY SUBJECT (handoff-b8): CONS-CHAIN EQUALITY, the full matrix, equal
# AND unequal rows.  `==` on two cons cells (or two tuples, or two records) is
# `Rt.deepEq`, and its cons arm asks "keep walking?" with
# `payload32(call Rt.deepEq(..), 0) == 0` — a read of the LOW HALF of the
# boolean `Rt.deepEq` just answered.  `Rt.deepEq` answers `mkbool(..)`, which is
# an IMMEDIATE on the word arm (`...011` true, `...100` false), so the read must
# be the word arm's own boolean arm (`Mid.Qbe.Lower.wordPayloadField32`: the flag
# IS the tag).  This lane's `payloadField32` had only the HEAP arm, so the flag
# read answered 0 for `true` and every walk took `return false`: equality on
# lists, tuples and records answered FALSE interpreted where native said TRUE,
# while `[] == []` (the NIL arm) and the scalars stayed right.  The rows:
#   * equal chains: 2-element Ints, a singleton, two Strings, a NESTED list,
#     and the empty pair;
#   * UNEQUAL chains (the honest half — a fix that answers TRUE everywhere is
#     worse than the bug): a differing element, a differing LENGTH, empty vs one;
#   * tuples equal and unequal (B6 fixed the tuple layout; equality is a
#     different arm), records with a LIST field, and a SCALAR record — the row
#     that localises the defect, since `Rt.recEqGo`'s only compare is the flag
#     read itself and no cons cell is involved;
#   * the scalar controls (`1 == 1`, `"a" == "a"`) that were already right.
cat >"$W/src/Eqchains.elm" <<'EOF'
module Eqchains exposing (main)

bit : Bool -> String
bit b =
    if b then
        "T"

    else
        "F"


type alias Box =
    { xs : List Int }


type alias Pair =
    { a : Int }


main : String
main =
    Prelude.join "|"
        [ bit ([ 1, 2 ] == [ 1, 2 ])
        , bit ([] == [])
        , bit ([ 1 ] == [ 1 ])
        , bit ([ "a", "b" ] == [ "a", "b" ])
        , bit ([ [ 1 ], [ 2 ] ] == [ [ 1 ], [ 2 ] ])
        , bit ([ 1, 2 ] == [ 1, 3 ])
        , bit ([ 1, 2 ] == [ 1 ])
        , bit ([] == [ 1 ])
        , bit (( "a", 1 ) == ( "a", 1 ))
        , bit (( "a", 1 ) == ( "a", 2 ))
        , bit ({ xs = [ 1, 2 ] } == { xs = [ 1, 2 ] })
        , bit ({ xs = [ 1, 2 ] } == { xs = [ 1, 3 ] })
        , bit ({ a = 1 } == { a = 1 })
        , bit ({ a = 1 } == { a = 2 })
        , bit (1 == 1)
        , bit ("a" == "a")
        ]
EOF

# THE DIVISION SUBJECT (B10): `//` is `Rt./`, an i64 divide, and this lane
# mirrored it with Elm's `//` = `(a / b) | 0` — a 32-BIT quotient — so
# `1414213562373 // 10` answered 116932198 (and `String.fromInt` printed
# "1169321989").  One point per sign/corner, every value above 2^31 so a 32-bit
# quotient cannot agree by luck: the quotient of a 13-digit value, all four
# sign combinations, 2^50 and 2^50-1 divided by 3 (the largest magnitude a
# fixnum VALUE is exact at, `mknum` packing `n * 8`), the truncate-toward-zero
# row `(0 - 7) // 2`, tiny quotients, and the two `String.fromInt` rows the
# Prelude's decimal loop used to corrupt.
cat >"$W/src/Div.elm" <<'EOF'
module Div exposing (main)

main : String
main =
    Prelude.join "|"
        [ String.fromInt (1414213562373 // 10)
        , String.fromInt ((0 - 1414213562373) // 10)
        , String.fromInt (1414213562373 // (0 - 10))
        , String.fromInt ((0 - 1414213562373) // (0 - 10))
        , String.fromInt (1125899906842624 // 3)
        , String.fromInt ((0 - 1125899906842624) // 3)
        , String.fromInt (1125899906842623 // 3)
        , String.fromInt (7 // 2)
        , String.fromInt ((0 - 7) // 2)
        , String.fromInt (1 // 1000)
        , String.fromInt 1414213562373
        , String.fromInt (0 - 1414213562373)
        ]
EOF

# THE UNIT-PATTERN SUBJECT (B4): `()` is `LSymbol "()"` on BOTH the literal and
# the pattern side (Mid.FromAst's `UnitExpr` / `UnitPattern`), and this lane's
# symbol-literal match arm (`litMatches`' `LSymbol`) passed the TAGGED CELL
# straight to `symbolNameEq` — i.e. it read the unit VALUE as a C-string
# pointer — so no unit pattern ever matched: "non-exhaustive case (no alt
# matched): the scrutinee is word 8689, tag 1, kind 2".  Every
# `Platform.program`/`worker` dies there, because both call `config.init ()`.
# The arm is now the native `Rt.=` semantics (tag, kind 2, then the name at body
# word 0, which is how `MTagEq` already read a symbol).  Three points: the
# literal directly on the literal, the literal through a PARAMETER, and a Bool
# rendered from it so a case that always answers the first arm cannot pass.
cat >"$W/src/Units.elm" <<'EOF'
module Units exposing (main)

unitCase : () -> Int
unitCase u =
    case u of
        () ->
            7


main : String
main =
    Prelude.join "|"
        [ String.fromInt
            (case () of
                () ->
                    42
            )
        , String.fromInt (unitCase ())
        , if unitCase () == 7 then
            "T"

          else
            "F"
        ]
EOF

# THE PLATFORM SUBJECT (B5): A HELLO-WORLD Platform PROGRAM, INTERPRETED END TO
# END.  `Platform.worker` is the SYNCHRONOUS shape: `Runtime.worker` runs
# `drive`, so each Task effect is performed and the MODEL is the program's
# answer — both lanes print the effect's bytes and then the model, so this is a
# byte compare like every other subject.  Its init performs `Io.writeString`,
# which reaches the `stdout` pseudo-global — a `StreamRef` node this lane
# refused outright ("a StreamRef reached the evaluator") until B5, so the
# oracle could not run at all.  The StreamRef arm now mirrors Lower's own
# ("materialize the symbol, then run the REAL `value` primitive"): it CALLS
# `Rt.value`, the runtime's values-table lookup where `Rt.boot` wired the three
# streams — no stream object is modelled here.
cat >"$W/src/HelloWorker.elm" <<'EOF'
module HelloWorker exposing (main)

import Io


type Msg
    = Done


main =
    Platform.worker { init = init, update = update, subscriptions = \_ -> Sub.none }


init _ =
    ( "hello", Task.perform (\_ -> Done) (Io.writeString "hello worker\n") )


update msg model =
    case msg of
        Done ->
            ( model, Cmd.none )
EOF

# THE ASYNCHRONOUS SHAPE, asserted on the INTERPRETED bytes ALONE and for a
# reason: `Platform.program` hands its model to a HOST event loop, and the two
# boots differ exactly there — the native runner DRIVES the Program (the
# effect's bytes, then the model), while this boot prints the Program VALUE.
# The row's job is that it RUNS: pre-B4 it died at `config.init ()`.
cat >"$W/src/HelloProgram.elm" <<'EOF'
module HelloProgram exposing (main)

import Io


type Msg
    = Done


main =
    Platform.program { init = init, update = update, subscriptions = \_ -> Sub.none }


init () =
    ( "hello", Task.perform (\_ -> Done) (Io.writeString "hello platform\n") )


update msg model =
    case msg of
        Done ->
            ( model, Cmd.none )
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
for subject in "Tiny Tiny" "Fold Fold" "Gadt Gadt" "Loop Loop" "Floatmix Floatmix" "Join Join" "Tuples Tuples" "Eqchains Eqchains" "Div Div" "Units Units" "HelloWorker HelloWorker"; do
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

# The tuple matrix is asserted LITERALLY on the INTERPRETED bytes as well (the
# run rows above are "the two lanes agree"; this is "the interpreter answers the
# NATIVE values", so a lane that regressed in step with a wrong emitter still
# fails).  Every point is a distinct element position/type/reader, so a partial
# regression names its point in the diff.
TUPLES_ANSWER='"10|20|x/3|4/y|5,6,7|z,8,T|F,9|10,T|11|22|s|44"'
if [ "$(tr -d '\n' <"$W/out/Tuples-default.interp")" = "$TUPLES_ANSWER" ]; then
  ok "Tuples/answer: the interpreter answers the native stride matrix ($TUPLES_ANSWER)"
else
  bad "Tuples/answer: expected $TUPLES_ANSWER, got '$(tr -d '\n' <"$W/out/Tuples-default.interp")'"
fi

# The equality matrix is asserted LITERALLY on the INTERPRETED bytes, for the
# Tuples/answer reason — and here the literal is load-bearing twice over: the
# FALSE rows are the half a "return true" fix would pass, and the run rows above
# cannot tell a lane that answers TRUE for everything from one that walks.
EQCHAINS_ANSWER='"T|T|T|T|T|F|F|F|T|F|T|F|T|F|T|T"'
if [ "$(tr -d '\n' <"$W/out/Eqchains-default.interp")" = "$EQCHAINS_ANSWER" ]; then
  ok "Eqchains/answer: the interpreter answers the native equality matrix ($EQCHAINS_ANSWER)"
else
  bad "Eqchains/answer: expected $EQCHAINS_ANSWER, got '$(tr -d '\n' <"$W/out/Eqchains-default.interp")'"
fi

# The division subject's answer is asserted LITERALLY on the interpreted bytes
# (the Tuples/answer reason): "the two lanes agree" cannot tell a lane that
# wrapped every quotient to 32 bits from one that divides, and the values are
# large enough that a wrong lane answers different bytes, never a near miss.
DIV_ANSWER='"141421356237|-141421356237|-141421356237|141421356237|375299968947541|-375299968947541|375299968947541|3|-3|0|1414213562373|-1414213562373"'
if [ "$(tr -d '\n' <"$W/out/Div-default.interp")" = "$DIV_ANSWER" ]; then
  ok "Div/answer: the interpreter answers the native i64 quotients ($DIV_ANSWER)"
else
  bad "Div/answer: expected $DIV_ANSWER, got '$(tr -d '\n' <"$W/out/Div-default.interp")'"
fi

UNITS_ANSWER='"42|7|T"'
if [ "$(tr -d '\n' <"$W/out/Units-default.interp")" = "$UNITS_ANSWER" ]; then
  ok "Units/answer: the interpreter matches unit patterns ($UNITS_ANSWER)"
else
  bad "Units/answer: expected $UNITS_ANSWER, got '$(tr -d '\n' <"$W/out/Units-default.interp")'"
fi

# B5's two platform rows.  The WORKER is a run row above (native == interpreted,
# byte for byte: the effect's text then the model); these assert the bytes the
# interpreter produced, so a lane that "runs" while printing nothing fails.
HELLOWORKER_ANSWER='hello worker
"hello"'
if [ "$(cat "$W/out/HelloWorker-default.interp")" = "$HELLOWORKER_ANSWER" ]; then
  ok "HelloWorker/answer: the effect's bytes then the model, end to end"
else
  bad "HelloWorker/answer: expected '$HELLOWORKER_ANSWER' (2 lines), got '$(cat "$W/out/HelloWorker-default.interp")'"
fi

# The asynchronous shape: interpreted only (the boots differ: native DRIVES the
# Program, this boot prints it).  `[vector 4]` is the boot's rendering of the
# `Program m c update` value; the assertion that matters is that the guest
# STARTED — pre-B4 this died at `config.init ()`.
( cd "$CDIR" && timeout 300 node run.js --interpret HelloProgram.main "$W/src/HelloProgram.elm" ) \
  >"$W/out/HelloProgram.interp" 2>/dev/null
hp_rc=$?
if [ "$hp_rc" = "0" ] && [ "$(cat "$W/out/HelloProgram.interp")" = "[vector 4]" ]; then
  ok "HelloProgram: a Platform.program's init () runs (the boot prints the Program value both lanes hand to a host)"
else
  bad "HelloProgram: expected rc 0 + '[vector 4]', got rc $hp_rc + '$(cat "$W/out/HelloProgram.interp")'"
fi

# ============================ THE FLOAT SURFACE ============================
# handoff-interpfloat.  Before this unit this lane had NO float arithmetic and
# NO float printing (the header's limits 1 and 2, then measured as: every
# floatkernel row whose body is a `rawcall` died with "host symbol ... is not
# stubbed", and `1.5 + 2.0 == 3.5` was FALSE interpreted / TRUE native).  The
# three subjects below pin the three pieces:
#
#   Floatarith — B2: float ARITHMETIC.  Every operator and every comparison,
#                mixed Int/Float operands included, one point each, answered as
#                a character so a lane that agrees on a wrong count cannot pass.
#   Floatlist  — B1: float PRINTING through the runtime's own formatter
#                (Rt.floatText), byte-for-byte against native, on the values
#                whose formatting rules differ: an integral double (".0"), a
#                negative, the discriminating logBase 10 1000
#                (2.9999999999999996, NOT 3), a 17-digit irrational, 1e-7 (the
#                full expansion "0.0000001", never an exponent form), 1e22
#                ("10000000000000000000000.0"), 0.0, -0.0 (its sign comes from
#                the rendering), and a 14-digit integral value.
#   fixture/floatkernel — the LANDED kernel fixture's own 37 rows, on THIS
#                lane, against the tree's pin (tests/elm-fixtures/MATRIX.md's
#                `intproc` expectations, which were computed from node's own
#                Math.* — the same libm both lanes use).  That is the seats:
#                sqrt/log/logBase/sin/cos/tan/asin/acos/atan/atan2/e/pi/
#                degrees/radians/turns (float-returning, so the row also
#                pins the printer) and round/floor/ceiling/truncate/isNaN/
#                isInfinite (Int-returning), plus the four NaN/Infinity
#                refusals (rc 1, the message on stderr).

cat >"$W/src/Floatarith.elm" <<'EOF'
module Floatarith exposing (main)

bit : Bool -> String
bit b =
    if b then
        "T"

    else
        "F"


main : String
main =
    Prelude.join "|"
        [ bit (1.5 + 2.0 == 3.5)
        , bit (2.5 - 1.0 == 1.5)
        , bit (3.0 * 2.0 == 6.0)
        , bit (7.0 / 2.0 == 3.5)
        , bit (1.0 + 1.0 == 2.0)
        , bit (0.1 + 0.2 == 0.30000000000000004)
        , bit (0 - 2.5 < 0.0)
        , bit (1.5 < 2.0)
        , bit (2.0 <= 2.0)
        , bit (3.5 > 3.0)
        , bit (3.5 >= 3.5)
        , bit (1.0 /= 2.0)
        , bit (0.0 / 0.0 /= 0.0 / 0.0)
        , bit (1.0 / 0.0 > 1.0e308)
        , bit (Basics.toFloat 3 == 3.0)
        , bit (2 == 2.0)
        , bit (-3 == -3.0)
        , bit (1 + 2.5 == 3.5)
        , bit (3 * 1.5 == 4.5)
        , bit (7 / 2 == 3.5)
        ]
EOF

cat >"$W/src/Floatlist.elm" <<'EOF'
module Floatlist exposing (main)

main : List Float
main =
    [ 1.5
    , 0 - 2.5
    , logBase 10 1000
    , sqrt 2.0
    , 1.0e-7
    , 1.0e22
    , 0.0
    , 0.0 * (0 - 1.0)
    , 12345678901234.0
    , atan 1.0
    ]
EOF

run_arm default Floatarith Floatarith.main
run_arm default Floatlist Floatlist.main

# The numbers are asserted LITERALLY as well (the run rows are "the two lanes
# agree"; these are "they agree on the RIGHT bytes"), so a lane that regressed
# in step with a wrong emitter still fails.
FLOATARITH_ANSWER='"T|T|T|T|T|T|T|T|T|T|T|T|T|T|T|T|T|T|T|T"'
if [ "$(tr -d '\n' <"$W/out/Floatarith-default.interp")" = "$FLOATARITH_ANSWER" ]; then
  ok "Floatarith/answer: 20 of 20 arithmetic and comparison shapes are TRUE interpreted"
else
  bad "Floatarith/answer: expected $FLOATARITH_ANSWER, got '$(tr -d '\n' <"$W/out/Floatarith-default.interp")'"
fi

FLOATLIST_ANSWER='[cons 1.5 . [cons -2.5 . [cons 2.9999999999999996 . [cons 1.4142135623730951 . [cons 0.0000001 . [cons 10000000000000000000000.0 . [cons 0.0 . [cons -0.0 . [cons 12345678901234.0 . [cons 0.7853981633974483 . []]]]]]]]]]]'
if [ "$(tr -d '\n' <"$W/out/Floatlist-default.interp")" = "$FLOATLIST_ANSWER" ]; then
  ok "Floatlist/answer: the interpreter prints every float form natively (integral .0, -0.0, 1e-7 and 1e22 expanded, 17 digits)"
else
  bad "Floatlist/answer: expected $FLOATLIST_ANSWER, got '$(tr -d '\n' <"$W/out/Floatlist-default.interp")'"
fi

# THE KERNEL FIXTURE ON THE INTERP LANE: one row per `intproc` line of
# tests/elm-fixtures/MATRIX.md (rows 317-362), each `row|status|stdout|stderr`
# exactly as that file pins it.  The interp lane is the ONLY lane built here —
# the native lane is what the elm gate and those pins already cover — so this
# is the interpreter answering the FIXTURE's own rows, not a private subject.
#
# THE WIDE INT ROWS (the f64->Int i64 unit, rows 354-362) ARE LISTED EXCEPT THE
# TWO AT 2^53, and that exclusion is MEASURED rather than tidy: this lane's big
# Int path answers 8589934592 for the plain literal `9007199254740992` (and for
# `9007199254740992 + 1`), while 2^32 and 2^34 print correctly — a pre-existing
# interpreter defect in a path this fixture's own rows would otherwise hide
# behind, so `trunc2p53`/`floor2p53neg` stay pinned on the NATIVE lane only
# (MATRIX rows 361-362) until that lane is fixed.
FK="$ROOT/tests/elm-fixtures/floatkernel.elm"
fk_pass=0
fk_fail=0
while IFS='|' read -r fk_row fk_st fk_out fk_err; do
  [ -n "$fk_row" ] || continue
  ( cd "$CDIR" && timeout 300 node run.js --interpret "Floatkernel.$fk_row" "$FK" ) \
    >"$W/out/fk-$fk_row.out" 2>"$W/out/fk-$fk_row.err"
  fk_rc=$?
  # the node lane's DEV banner is the ONE line the interpreter's stderr carries
  # that native's does not.
  grep -v '^Compiled in DEV mode' "$W/out/fk-$fk_row.err" >"$W/out/fk-$fk_row.err2" || true
  if [ "$fk_rc" = "$fk_st" ] &&
     [ "$(cat "$W/out/fk-$fk_row.out")" = "$fk_out" ] &&
     [ "$(cat "$W/out/fk-$fk_row.err2")" = "$fk_err" ]; then
    ok "fixture/floatkernel/$fk_row: interpreted == MATRIX ($fk_st|$fk_out|$fk_err)"
    fk_pass=$((fk_pass + 1))
  else
    bad "fixture/floatkernel/$fk_row: expected $fk_st|$fk_out|$fk_err, got $fk_rc|$(cat "$W/out/fk-$fk_row.out")|$(cat "$W/out/fk-$fk_row.err2")"
    fk_fail=$((fk_fail + 1))
  fi
done <<'FKROWS'
sqrtt|0|1.5|
sqrttwo|0|1.4142135623730951|
logbasetwo|0|10.0|
logbasten|0|2.9999999999999996|
logbasee|0|1.6094379124341003|
sint|0|0.8414709848078965|
cost|0|0.5403023058681398|
tant|0|1.5574077246549023|
asint|0|0.5235987755982989|
acost|0|1.0471975511965979|
atant|0|0.7853981633974483|
atan2t|0|0.4636476090008061|
et|0|2.718281828459045|
pit|0|3.141592653589793|
degreet|0|3.141592653589793|
degreet60|0|1.0471975511965976|
radianst|0|1.0|
turnst|0|3.141592653589793|
roundt|0|3|
roundneg|0|-2|
roundez|0|0|
roundhalf|0|0|
floort|0|2|
floorneg|0|-3|
ceilt|0|3|
ceilneg|0|-2|
trunct|0|2|
truncneg|0|-2|
isnansq|0|1|
isnanplain|0|0|
isnannull|0|1|
isinft|0|1|
isinfplain|0|0|
roundnan|1||qbe-rt: round: NaN or Infinity has no Int value
floorinf|1||qbe-rt: floor: NaN or Infinity has no Int value
ceilinf|1||qbe-rt: ceiling: NaN or Infinity has no Int value
truncinf|1||qbe-rt: truncate: NaN or Infinity has no Int value
truncbig|0|3000000000|
truncbigneg|0|-3000000000|
roundbig|0|3000000001|
roundpastlog|0|2147483649|
floorbig|0|4294967296|
ceilbigneg|0|-2147483649|
roundbigneg|0|-2147483649|
FKROWS
if [ "$fk_pass" = "44" ] && [ "$fk_fail" = "0" ]; then
  ok "fixture/floatkernel: all 44 kernel rows are native == interpreted (16 seats, the printer, 4 refusals, the 7 wide-Int rows the lane can print)"
else
  bad "fixture/floatkernel: $fk_pass of 44 rows agree with the MATRIX pin ($fk_fail differ)"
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
# between the arms (the hatch is live natively). The native lane's emit anchor is
# the CORPUS MANIFEST (tools/osier-corpus-ssa.sh, 159 artifacts, run at every
# landing by protocol) — a hard-coded sha pin for this one synthetic subject used
# to live here and went STALE at every emit-moving landing (twice: f31ee20 →
# f538e77 → 3464957) while being strictly weaker than the corpus check, so it is
# retired (ledger #278's protocol: no per-landing pin maintenance).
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

# ============================ THE B9 DIVERGENCE PINS ============================
# THE TWO FIXTURES THE LANE WAS MEASURED DIVERGENT ON (handoff-b8's out-of-scope
# findings (2) and (3), carried as TODOS B9): `arraybasic` answered 20919 and
# `dictstress` 1533355 interpreted while native answered 20799 / 1533354.  Both
# are GREEN on the tree this gate pins (MEASURED at the unit's plan: 20799 and
# 1533354, byte-identical to the tree's pins) — the fixes since B8 closed them.
# They were never PINNED here, which is why the lane could drift again unnoticed:
# this section is the pin, and it asserts the INTERPRETED bytes against
# `tests/elm-fixtures/expected/`, the same files the native gate rows
# (tests/elm-fixtures/run-elm-gate.sh:1255 arraybasic, :1246 dictstress) assert.
# Two fixtures, both byte-pinned, so a lane that agrees with a wrong emitter
# still fails.  dictstress is the slow one (~15 s interpreted): it is the
# dictionary path's whole stress matrix, and the alternative is not covering it.
for b9 in "arraybasic ArrayBasic" "dictstress DictStress"; do
  set -- $b9
  ( cd "$CDIR" && timeout 600 node run.js --interpret "$2.main" "$ROOT/tests/elm-fixtures/$1.elm" ) \
    >"$W/out/$1.interp" 2>/dev/null
  b9rc=$?
  b9exp="$(cat "$ROOT/tests/elm-fixtures/expected/$1.txt")"
  b9got="$(cat "$W/out/$1.interp")"
  if [ "$b9rc" = "0" ] && [ "$b9got" = "$b9exp" ]; then
    ok "fixture/$1: interpreted == expected/$1.txt ($b9exp)"
  else
    bad "fixture/$1: expected '$b9exp' (rc 0), got '$b9got' (rc $b9rc)"
  fi
done

# ============================ THE SHIFT WIDTH ============================
# THE SHIFT-WIDTH ROW (w638, re-recorded by w643): `<<`/`>>`/`>>>` are WORD ops
# at 64 bits (the W8 lift), and this is the family's THIRD implementation —
# `Mid/Interp.elm`'s `binOp` — which shifted at 32 bits (`toInt32` operand,
# `modBy 32` count) for a whole unit after the emitters moved.
# `tests/elm-fixtures/sh64elm.elm` reaches the three arms from plain Elm
# through `Rt.bitwise-shift-*`, so it does not need the user `.mid` module this
# lane refuses.
#
# A LANE-EQUALITY ROW, NOT A LITERAL PIN: the row owns the claim that the
# interpreter answers what the emitter does, and the fixture's own header
# carries the measured literal.  That literal is NOW
# `1705|2147483648|-4294967295` on BOTH lanes — the seats' int32 contract, after
# w643 re-narrowed `Rt.bitwise-shift-*` (`Rt.toI32` the operand, narrow the
# result back with `<< 32 >> 32` / `<< 32 >>> 32`).  Between the W8 lift and
# that fix both lanes answered the WIDE `6000|0|1`: they agreed, and they
# agreed on the answer `tests/elm-fixtures/bitwise.elm`'s 446 pin calls wrong
# (MEASURED 445 on native then).
#
# WHAT THIS ROW NO LONGER CATCHES, stated plainly: because the seats narrow to
# i32, a correct 32-bit shift path and a correct 64-bit one answer these three
# points IDENTICALLY, so the row can no longer see the interpreter's count mask
# (`modBy 64` vs `modBy 32`).  The 64-bit arms are pinned by the `.mid` rows
# (`sh64shr`/`sh64cnt`/`sh64shl`/`sh64sign`) on the native lane, which this
# lane cannot run.
SH64="$ROOT/tests/elm-fixtures/sh64elm.elm"
bash "$ROOT/tools/qbe/qbe-mk.sh" "$SH64" Sh64elm.main "$W/native/sh64elm" \
  >"$W/native/sh64elm.log" 2>&1
if [ -x "$W/native/sh64elm/sh64elm" ]; then
  ( cd "$W/run" && timeout 300 "$W/native/sh64elm/sh64elm" Sh64elm.main ) \
    >"$W/out/sh64elm.native" 2>&1
  ( cd "$CDIR" && timeout 300 node run.js --interpret Sh64elm.main "$SH64" ) \
    >"$W/out/sh64elm.interp" 2>/dev/null
  if cmp -s "$W/out/sh64elm.native" "$W/out/sh64elm.interp"; then
    ok "sh64elm: native == interpreted on the 64-bit shift family ($(tr -d '\n' <"$W/out/sh64elm.native"))"
  else
    bad "sh64elm: native != interpreted (native '$(tr -d '\n' <"$W/out/sh64elm.native")', interp '$(tr -d '\n' <"$W/out/sh64elm.interp")')"
  fi
else
  bad "sh64elm: native build failed (log: $W/native/sh64elm.log)"
fi

# ============================ VERDICT ============================
echo "interp-gate: $pass passed, $fail failed"
if [ "$fail" -ne 0 ]; then
  echo "INTERP-RED"
  exit 1
fi
echo "INTERP-GREEN"
exit 0
