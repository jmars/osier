module S4w exposing (main, bigLt, bigEq, bigEq2, bigGe, negBig, wrapCmp, regDiv, regMod, regNegDiv)

-- S4-w U1 — RAW Int COMPARES ON THE WORD ARM (perf s4-w).
--
-- On the word arm an Int Value is ONE tagged word: a fixnum (`payload = sar w 3`)
-- or a code-13 heap cell holding the i64 at body word 0.  `< <= > >=` and `=`
-- on two operands the type facts prove Int now lower to untag(a), untag(b), ONE
-- `Cmp`, then the existing Boolean writer — no frame slot, no `Rt.*` call, no
-- boxing.  These rows are the BEHAVIOURAL half of the unit; TestMain's
-- `cmpProbe` rows are the structural half.
--
-- WHY `intproc` AND NOT `run`.  `run` registers a compile GROUP, which moves the
-- corpus baseline's pinned artifact set (the gate's own `intproc` helper says
-- exactly this).  `intproc` builds the row's native on demand and pins the
-- PROCESS — exit status plus each stream — which is strictly stronger than
-- `run`'s stdout diff.  Every row here is `intproc s4w <fn> 0 "<value>" "" <args>`.
--
-- THE COMPOSITE (`main`) is ONE native for fourteen comparisons, one per power
-- of ten, so a wrong case changes a DIGIT instead of needing its own build:
--
--   k   case                     x=3   weight
--   0   x < 5                    T     1
--   1   5 < x                    F     10
--   2   x <= 3                   T     100
--   3   x > 3                    F     1000
--   4   x >= 3                   T     10000
--   5   x == 3                   T     100000
--   6   x == 4                   F     1000000
--   7   (x + 1) < 5              T     10^7
--   8   (x - 1) <= 2             T     10^8
--   9   (x - 10) < 0             T     10^9    (a NEGATIVE chain result)
--   10  x * 2 > 5                T     10^10
--   11  (x + 1) == 4             T     10^11
--   12  0 < x                    T     10^12
--   13  (x * 3) >= (x + 6)       T     10^13
--
--   expected: 11111110110101
--
-- THE BIGINT ROWS NEED A CELL, AND A CELL CAN ONLY ARRIVE AS A PARAMETER.
-- This is the measurement that shaped them (the unit's own fail-ability probe
-- found it): `isIntKnown` admits `+ - *` chains, so `(2^60 - 1) + 1` written
-- inline is a RAW chain — computed as an i64, never boxed, never read through
-- the untag's heap arm.  A `let` binder gets no type fact (measured: its `Var`
-- is denied), so it keeps its `Rt.*` route.  What is left is an Int-typed
-- PARAMETER, and the runtime's argv parser is EXACT for i64 (measured: 2^60,
-- 2^60+1, 2^63-1 and -2^60-1 all round-trip through a native's `Int -> Int`),
-- so a row passes an out-of-i61 argument and the parameter's slot holds a real
-- code-13 cell.
--
-- THAT IS ALSO WHAT MAKES THE ROWS FAIL-ABLE.  An operand read through the
-- wrong arm answers `sar(pointer, 3)` — a heap ADDRESS, i.e. ~2^44-2^47, which
-- is positive but far BELOW 2^60.  So an equality, a compare against a 2^60
-- constant, and the `maxBound` wrap all FLIP, while two such reads compared to
-- each other can coincide.  MEASURED with the heap arm deliberately removed:
-- bigEq, bigEq2, bigGe and wrapCmp go RED; bigLt, negBig and the composite
-- (fixnum-only) stay green — which is exactly why the composite alone is not
-- the oracle for this class.
--
-- THE GOLDENS ARE MEASURED on the pre-unit bundle (the `Rt.*` route), and every
-- one of them also agrees with exact i64 arithmetic.  `wrapCmp` is the row that
-- only the compiler can answer: Osier's Int is an i64, so `maxBound + 1` wraps
-- to `minBound` and `maxBound < maxBound + 1` is False, where real Elm on a JS
-- double answers True.  Pinning it here is what says the unit did not move L3's
-- wrap semantics.


{-| The composite.  Fourteen comparisons, one per power of ten; the printed
value is the sum of the weights of the TRUE cases, so a digit names its case.
-}
main : Int -> Int
main x =
    (if x < 5 then 1 else 0)
        + (if 5 < x then 10 else 0)
        + (if x <= 3 then 100 else 0)
        + (if x > 3 then 1000 else 0)
        + (if x >= 3 then 10000 else 0)
        + (if x == 3 then 100000 else 0)
        + (if x == 4 then 1000000 else 0)
        + (if (x + 1) < 5 then 10000000 else 0)
        + (if (x - 1) <= 2 then 100000000 else 0)
        + (if (x - 10) < 0 then 1000000000 else 0)
        + (if (x * 2) > 5 then 10000000000 else 0)
        + (if (x + 1) == 4 then 100000000000 else 0)
        + (if 0 < x then 1000000000000 else 0)
        + (if (x * 3) >= (x + 6) then 10000000000000 else 0)


{-| FIXNUM vs CELL: with `n = 2^60` the RIGHT operand is a boxed cell and
`n - 1` (a raw chain over the same parameter) is the i61 fixnum `2^60 - 1`, so
the two operands take DIFFERENT arms of the untag.
-}
bigLt : Int -> Bool
bigLt n =
    (n - 1) < n


{-| CELL vs a RAW CONSTANT of the same value: the left operand is the parameter
(a cell), the right is the literal chain computed as an i64 in place.  A reader
that `sar`'d the cell would compare a heap address against `2^60` and answer
False.
-}
bigEq : Int -> Bool
bigEq n =
    n == 1024 * 1024 * 1024 * 1024 * 1024 * 1024


{-| TWO DISTINCT CELLS of equal value (two argv arguments of the same value are
two separately boxed cells): payload equality, not pointer identity.
-}
bigEq2 : Int -> Int -> Bool
bigEq2 x y =
    x == y


{-| The `>=` bigint shape with the CELL on the left: `n >= 2^60` at `n = 2^60`.
-}
bigGe : Int -> Bool
bigGe n =
    n >= 1024 * 1024 * 1024 * 1024 * 1024 * 1024


{-| NEGATIVE CELLS: at `n = -2^60 - 1` (a boxed cell whose payload is the signed
i64) `n < n + 1` is `-2^60 - 1 < -2^60`, i.e. True — the signed compare of two
boxed payloads, the shape a `sar`-of-a-pointer read cannot answer.
-}
negBig : Int -> Bool
negBig n =
    n < n + 1


{-| THE i64 WRAP, PINNED AS IT BEHAVES TODAY (L3's semantics, unchanged by this
unit): at `n = 2^63 - 1` the raw chain `n + 1` wraps to `-2^63`, so
`maxBound < maxBound + 1` is FALSE on an i64 and TRUE in real Elm (whose Int is
a JS double).
-}
wrapCmp : Int -> Bool
wrapCmp n =
    n < n + 1


-- ==================== REGRESSION: the UNCHANGED division routes ====================
-- `//` is the VM's integer division (truncating toward zero, intcorner's pin)
-- and `modBy` is the Prelude's `x - (x // n) * n` — NOT real Elm's floored
-- `modBy`.  These rows are green BEFORE the unit and must stay green: the raw
-- compare path never touches them, and pinning them here is what says so.

{-| `7 // -2` truncates toward zero: -3 (real Elm agrees). -}
regDiv : Int -> Int
regDiv x =
    (7 + x) // (0 - 2)


{-| `modBy -2 7` on THIS Prelude (truncating): `7 - (7 // -2) * -2` = 1.  Real
Elm's floored `modBy -2 7` is -1; the two differ because Osier's `modBy` is the
truncating remainder (see Prelude.elm's `modBy`).
-}
regMod : Int -> Int
regMod x =
    modBy (0 - 2) (7 + x)


{-| The negative-dividend shape intcorner pins: `(0 - 7) // 2` = -3. -}
regNegDiv : Int -> Int
regNegDiv x =
    (0 - (7 + x)) // 2
