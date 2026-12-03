module Floatkernel exposing
    ( acost, asint, atant, atan2t, ceilbigneg, ceilinf, ceilneg
    , ceilt, cost, degreet, degreet60, et, floor2p53neg, floorbig, floorinf
    , floorneg, floort, isinfplain, isinft, isnannull, isnanplain, isnansq
    , logbasee, logbasten, logbasetwo, pit, radianst, roundbig, roundbigneg
    , roundez, roundhalf, roundnan, roundneg, roundpastlog, roundt, sint
    , sqrtt, sqrttwo, tant, trunc2p53, truncbig, truncbigneg, truncinf
    , truncneg, trunct, turnst
    )

-- THE `Basics` FLOAT KERNEL — the sixteen runtime seats (runtime.mid) and the
-- fifteen + five Elm bindings (Prelude.elm) behind elm/core's Math ports.
--
-- WHY THIS FIXTURE EXISTS.  Before the float-kernel unit this tree had NONE
-- of Basics' Math functions: `sqrt`/`round`/`isNaN` were unknown names (and
-- Prelude.basicsIsNaN answered a constant `False`).  The gap was measured
-- against the real package — Basics.elm exposes 14 Math functions plus `e`/
-- `pi`, and every one is `Elm.Kernel.Basics.x`, i.e. a JS `Math.*` call.
-- These rows are the port's whole surface, one entry per function, plus the
-- edge cases where the JS semantics are NOT the obvious C ones.
--
-- THE EXPECTED VALUES ARE NODE'S, NOT THIS COMPILER'S.  Every `intproc` row's
-- expected stdout below was computed from the SAME expression in `node`
-- (`Math.sqrt`, `Math.round`, `n|0`, `Math.log(n)/Math.log(b)`, ...) and
-- pasted.  The runtime's float printer is shortest-round-trip, so the printed
-- text IS the exact double (an integral double prints with the ".0" suffix,
-- e.g. `logBase 2 1024 -> 10.0`).  Nothing here was frozen from an Osier run.
--
-- THE ROWS THAT DISCRIMINATE (each would pass with a plausible wrong body):
--   * roundez  — `round 0.49999999999999994` is 0 in JS.  The tempting
--                `floor(x + 0.5)` answers 1, because x + 0.5 rounds UP to
--                1.0 in binary.  This is the row that pins Rt.round's
--                exact `x - floor(x) >= 0.5` spelling.
--   * roundneg — `round -2.5` is -2 (half toward +Infinity), not -3 (libm
--                round()'s half-away-from-zero) and not -2.0 truncated
--                differently.
--   * roundhalf — `round -0.5` is -0 in JS, which prints as 0.  libm round()
--                answers -1.
--   * logbasten — `logBase 10 1000` is 2.9999999999999996, NOT 3: the port
--                must divide two natural logs, exactly as Basics.elm does
--                (`fdiv (log number) (log base)`).  A log10/pow shortcut
--                answers 3 and this row turns red.
--   * truncneg — `truncate` is `n | 0` (toward zero), so -2.9 is -2, not -3.
--   * isnannull — `sqrt -1` is NaN and `isNaN` must say so (the stub that
--                answered a constant `False` fails every isNaN row).
--   * the four `*inf`/`*nan` rows — the Int-returning seats REFUSE
--                NaN/Infinity through Rt.die with a message naming the
--                function (JS answers a NaN that then poisons Int arithmetic;
--                this runtime refuses by name, like `// 0` and `^ -1`).
--
-- THE ANGLES ARE THE REAL FORMULAS, IN THE REAL ORDER: `degrees` is
-- `(angle * pi) / 180` and `turns` is `(2 * pi) * angle` — reassociating
-- either moves the last bit, which is why `degreet60` is 1.0471975511965976
-- and not `radians 60`-ish.
--
-- INT-ONLY COMPARISONS for the predicates: `if p then 1 else 0`, so the row
-- pins the Bool value without depending on how the driver prints a Bool.

-- ---------------------------- square root ----------------------------


{-| `sqrt 2.25` is exactly 1.5 (2.25 is a perfect square in binary).
-}
sqrtt : Float
sqrtt =
    sqrt 2.25


{-| An irrational input, so the printed value is the full 17-digit
shortest round-trip form.
-}
sqrttwo : Float
sqrttwo =
    sqrt 2.0


-- ------------------------------ logarithms ------------------------------


{-| `logBase 2 1024` is 10 exactly in node (`Math.log(1024)/Math.log(2)`
happens to land on 10.0), i.e. an INTEGRAL double — the row also pins the
printer's ".0" suffix on a float.
-}
logbasetwo : Float
logbasetwo =
    logBase 2 1024


{-| THE TWO-LOG DIVISION, pinned: 2.9999999999999996, not 3.
-}
logbasten : Float
logbasten =
    logBase 10 1000


{-| `logBase e x` is `log x / log e`, so this row reaches the `log` seat
itself and pins it against node's `Math.log(5)`.
-}
logbasee : Float
logbasee =
    logBase e 5.0


-- ------------------------------ trigonometry ------------------------------


sint : Float
sint =
    sin 1.0


cost : Float
cost =
    cos 1.0


tant : Float
tant =
    tan 1.0


asint : Float
asint =
    asin 0.5


acost : Float
acost =
    acos 0.5


atant : Float
atant =
    atan 1.0


{-| `atan2 y x` — Elm's argument order is (y, x), the same as the C
prototype's, so a swapped seat would answer `atan2 2 1` here.
-}
atan2t : Float
atan2t =
    atan2 1.0 2.0


-- -------------------------------- angles --------------------------------


{-| The exact double `Math.E`, as a literal.
-}
et : Float
et =
    e


{-| The exact double `Math.PI`, as a literal.
-}
pit : Float
pit =
    pi


{-| `degrees 180` is pi (the same double as `pi`, by the formula's own
arithmetic).
-}
degreet : Float
degreet =
    degrees 180


{-| The reassociation witness: `(60 * pi) / 180`, node's 1.0471975511965976.
-}
degreet60 : Float
degreet60 =
    degrees 60


{-| `radians` is the identity in real Elm — the row pins that it is.
-}
radianst : Float
radianst =
    radians 1.0


{-| `turns 0.5` is `(2 * pi) * 0.5` = pi.
-}
turnst : Float
turnst =
    turns 0.5


-- ----------------------------- the Int family -----------------------------


{-| Half toward +Infinity: 2.5 rounds UP to 3.
-}
roundt : Int
roundt =
    round 2.5


{-| The negative half: -2.5 rounds to -2 (NOT libm round()'s -3).
-}
roundneg : Int
roundneg =
    round (0 - 2.5)


{-| THE PRECISION TRAP: the largest double below 0.5 is 0.49999999999999994,
and JS rounds it DOWN to 0.  `floor(x + 0.5)` would answer 1.
-}
roundez : Int
roundez =
    round 0.49999999999999994


{-| -0.5 is the tie on the other side: JS answers -0, which prints as 0.
-}
roundhalf : Int
roundhalf =
    round (0 - 0.5)


floort : Int
floort =
    floor 2.7


floorneg : Int
floorneg =
    floor (0 - 2.7)


ceilt : Int
ceilt =
    ceiling 2.1


ceilneg : Int
ceilneg =
    ceiling (0 - 2.1)


{-| `truncate` is `n | 0`: truncation TOWARD ZERO.
-}
trunct : Int
trunct =
    truncate 2.9


truncneg : Int
truncneg =
    truncate (0 - 2.9)


-- ------------------------------ isNaN / isInfinite ------------------------------


{-| NaN from its own source: `sqrt -1`.
-}
isnansq : Int
isnansq =
    if isNaN (sqrt (0 - 1.0)) then
        1

    else
        0


{-| The negative control: an ordinary float is not NaN.  (The pre-unit
`basicsIsNaN` answered a constant `False`, which THIS row would pass — that
is exactly why `isnansq` above is the discriminating half.)
-}
isnanplain : Int
isnanplain =
    if isNaN 1.0 then
        1

    else
        0


{-| A NaN spelling that does not go through sqrt: `0.0 / 0.0`.
-}
isnannull : Int
isnannull =
    if isNaN (0.0 / 0.0) then
        1

    else
        0


{-| +Infinity from float division by zero.
-}
isinft : Int
isinft =
    if isInfinite (1.0 / 0.0) then
        1

    else
        0


{-| The negative control: a finite float is not infinite (and NOT NaN
either — `x - x != x - x` is false for a finite x, which is what makes the
Rt.isInfinite spelling discriminate).
-}
isinfplain : Int
isinfplain =
    if isInfinite (0 - 1.0) then
        1

    else
        0


-- --------------------- the Int family PAST 2^31 (the i64 seat) ---------------------
--
-- THE WIDE HALF OF THE INT FAMILY, added by the f64->Int i64 unit.  Every row
-- above stays INSIDE 2^31, where the old ftoi32 seat and the required i64 seat
-- agree bit for bit — which is why they all passed while the seat was wrong.
-- These rows are the ones that DISCRIMINATE: each crosses a 2^31 boundary, so
-- the i32 conversion answers INT32_MIN (or wraps) and every expectation here
-- turns red.
--
-- THE EXPECTED VALUES ARE NODE'S, exactly as above: `Math.trunc`/`Math.round`/
-- `Math.floor`/`Math.ceil` on the same expressions, pasted.  That is real Elm's
-- Int (a JS number, exact to 2^53), and the runtime's own rounding rules are
-- the JS ones the rows above pin — `round` is half toward +Infinity, NOT
-- banker's rounding and not libm's half-away-from-zero (so `round -2147483649.5`
-- is -2147483649: the negative tie still goes UP).
--
--   truncbig     truncate 3000000000.7   -> 3000000000   (past 2^31, fraction dropped)
--   truncbigneg  truncate -3000000000.7  -> -3000000000  (toward ZERO, not floor)
--   roundbig     round 3000000000.5      -> 3000000001   (the half, past 2^31)
--   roundpastlog round 2147483648.5      -> 2147483649   (2^31 + 1, so an i32 result cannot hold it)
--   floorbig     floor 4294967296.5      -> 4294967296   (the 2^32 boundary)
--   ceilbigneg   ceiling -2147483649.5   -> -2147483649  (below INT32_MIN)
--   roundbigneg  round -2147483649.5     -> -2147483649  (the negative tie rounds UP)
--   trunc2p53    truncate 2^53           -> 9007199254740992 (the top of real Elm's Int)
--   floor2p53neg floor -9007199254740991.5 -> -9007199254740992 (the -2^53 side; the literal
--                itself is 2^53 by the double grid, and floor of it is exact)
--
-- THE TWO 2^53 ROWS ARE NATIVE-ONLY ORACLES, MEASURED rather than preferred:
-- the INTERPRETER lane prints 8589934592 for 9007199254740992 — for a bare Int
-- literal as well as for `truncate 9007199254740992.0`, while 2^32/2^34/2^40/
-- 2^46 print exactly — so tools/qbe/interp-gate.sh's FKROWS lists the seven
-- wide rows this lane CAN print and leaves trunc2p53/floor2p53neg to the
-- native rows here.  That lane defect is pre-existing and unrelated to the
-- conversion seat (a bare literal never reaches it).

{-| Past 2^31: the value an i32 conversion cannot represent at all.
-}
truncbig : Int
truncbig =
    truncate 3000000000.7


{-| The negative side of the same: TRUNCATION, so the fraction is dropped
rather than driving the value further from zero.
-}
truncbigneg : Int
truncbigneg =
    truncate (0 - 3000000000.7)


{-| `round` past 2^31, with a real tie (3000000000.5 is representable).
-}
roundbig : Int
roundbig =
    round 3000000000.5


{-| 2^31 + 0.5 — its rounded value is 2^31 + 1, which no i32 result holds.
-}
roundpastlog : Int
roundpastlog =
    round 2147483648.5


{-| The 2^32 boundary (`truncate` in real Elm WRAPS here; the i64 seat does
not, because Int is not ToInt32).
-}
floorbig : Int
floorbig =
    floor 4294967296.5


{-| Below INT32_MIN: ceiling of -(2^31 + 1.5) is -(2^31 + 1).
-}
ceilbigneg : Int
ceilbigneg =
    ceiling (0 - 2147483649.5)


{-| The negative tie at that magnitude: half toward +Infinity, so -2147483649.
-}
roundbigneg : Int
roundbigneg =
    round (0 - 2147483649.5)


{-| 2^53 exactly — the top of the range real Elm's Int keeps.
-}
trunc2p53 : Int
trunc2p53 =
    truncate 9007199254740992.0


{-| The -2^53 side (the literal is 2^53 on the double grid, and floor is exact
there, so this pins the sign path at the top of the range).
-}
floor2p53neg : Int
floor2p53neg =
    floor (0 - 9007199254740991.5)


-- --------------------------- the loud refusals ---------------------------
--
-- One row per Int-returning seat: a NaN/Infinity argument halts through
-- Rt.die with a message NAMING the function (rc 1, empty stdout).  JS would
-- answer NaN and let it poison the Int; these four rows are the gate's proof
-- that this runtime refuses instead.


roundnan : Int
roundnan =
    round (0.0 / 0.0)


floorinf : Int
floorinf =
    floor (1.0 / 0.0)


ceilinf : Int
ceilinf =
    ceiling (0.0 / 0.0)


truncinf : Int
truncinf =
    truncate (1.0 / 0.0)
