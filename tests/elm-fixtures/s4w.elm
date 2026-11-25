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
-- `run`'s stdout diff.  Every row here is `intproc s4w <fn> 0 "<value>" "" <arg>`.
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
-- The individual rows are the BIGINT cases, where a fixnum meets a code-13 cell
-- (or two distinct cells of equal value meet): those are the shapes a reader
-- that dropped the heap arm of the untag would answer WRONGLY while every
-- fixnum-only row stayed green.
--
-- NO LITERAL ABOVE 2^53: the front end cannot spell one (intcorner's rule), so
-- every big constant here is an arithmetic chain of literals.  `p60` below is
-- `1024^6 = 2^60`, the first value OUTSIDE the i61 fixnum range; `p62` is
-- `2^62`.  A top-level `p60 : Int` would be a GRef — a shape the predicate
-- DENIES by design (an `App`/`GRef` operand keeps its `Rt.<` call) — so the
-- chains are written INLINE at each site, which is also what makes the row
-- exercise the `PrimApp` arm of the operand reader.
--
-- THE GOLDENS ARE MEASURED, NOT GUESSED, and `wrapCmp` is the one that MUST be:
-- Osier's Int is an i64, so `maxBound + 1` wraps to `minBound` and
-- `maxBound < maxBound + 1` is False — real Elm on a JS double answers True.
-- The other bigint rows are exact-arithmetic answers that the SHIPPING compiler
-- already gives (measured on the pre-unit bundle, both arms).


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


{-| FIXNUM vs CELL: `2^60 - 1` is an i61 fixnum, `2^60` is a code-13 cell, so the
two operands take DIFFERENT arms of the untag and the compare must still be
`1152921504606846975 < 1152921504606846976`.
-}
bigLt : Int -> Bool
bigLt x =
    (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024 - 1) < (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024)


{-| CELL vs CELL, one built by arithmetic and one already a cell:
`(2^60 - 1) + 1 == 2^60` — the LHS boxes at the `+`, so two DISTINCT cells of
equal value must compare equal.
-}
bigEq : Int -> Bool
bigEq x =
    (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024 - 1) + 1 == (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024)


{-| TWO DISTINCT CELLS of equal value built two different ways (`2^60` and
`2^59 * 2`): payload equality, not pointer identity.
-}
bigEq2 : Int -> Bool
bigEq2 x =
    (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024) == (x + 1024 * 1024 * 1024 * 1024 * 1024 * 512 * 2)


{-| CELL >= FIXNUM, the `>=` operator's bigint shape.
-}
bigGe : Int -> Bool
bigGe x =
    (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024) >= (x + 1024 * 1024 * 1024 * 1024 * 1024 * 1024 - 1)


{-| NEGATIVE CELLS: `-2^60 - 1 < -2^60`.  Both operands are outside i61 (a
negative boxed value's payload is the signed i64), so the heap arm's signed
compare is what this pins.
-}
negBig : Int -> Bool
negBig x =
    (x - 1024 * 1024 * 1024 * 1024 * 1024 * 1024 - 1) < (x - 1024 * 1024 * 1024 * 1024 * 1024 * 1024)


{-| THE i64 WRAP, PINNED AS IT BEHAVES TODAY (L3's semantics, unchanged by this
unit): `2^63 - 1` is the largest i64 and `(2^63 - 1) + 1` wraps to `-2^63`, so
`maxBound < maxBound + 1` is FALSE on an i64 and TRUE in real Elm (whose Int is
a JS double).  `2^63 - 1` is built as `(2^62 - 1) * 2 + 1` — every intermediate
is inside i64 — and `2^62` as `1024^6 * 4`.
-}
wrapCmp : Int -> Bool
wrapCmp x =
    (x + (1024 * 1024 * 1024 * 1024 * 1024 * 1024 * 4 - 1) * 2 + 1) < (x + (1024 * 1024 * 1024 * 1024 * 1024 * 1024 * 4 - 1) * 2 + 1 + 1)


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
truncating remainder (see Prelude.elm's `modBy`). -}
regMod : Int -> Int
regMod x =
    modBy (0 - 2) (7 + x)


{-| The negative-dividend shape intcorner pins: `(0 - 7) // 2` = -3. -}
regNegDiv : Int -> Int
regNegDiv x =
    (0 - (7 + x)) // 2
