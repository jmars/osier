module Defuncv exposing
    ( main, tailSite, nonTailSite, twoUse, strCap, listCap, recCap, recSelf, overapp, nested, multiCap, rawCap
    )

-- DEFUNC U2 — THE VALUE HALF of the defunctionaliser (defunctionalize v1,
-- rule A: `src/Mid/Qbe/Defunc.elm`).
--
-- Every function below is ONE rule-A shape, and every row in the gate
-- (`run defuncv <fn> "<expected>"`) is the same program compiled twice by the
-- measurement: once with the pass ON (the default word-arm compile) and once
-- with `QBE_NODEFUNC=0`.  THE GOLDEN IS THE KNOB-OFF ANSWER — the differential
-- is the oracle, because the pass must not change what a program MEANS.
--
-- What each row pins:
--
--   tailSite     one-use saturated lambda, arity 2 (param + capture) — a TAIL
--                site, so the lifted call is a real `tcall` within
--                `maxTailCallArgs` (4).  The capture is an Int PARAMETER, which
--                the word arm holds RAW (S4-w): the call site must REBOX it, and
--                the churn row runs this same program under QBE_HEAP_MB=16.
--   nonTailSite  the same lift at a NON-TAIL site (a let-bound call): ordinary
--                `call`, same value.
--   twoUse       the lambda used TWICE: rule A refuses (multi-candidate), the
--                closure and both `rt_apply` dispatches stay.
--   strCap       a String capture.
--   listCap      a LIST capture (the capture is a heap object: rooting matters).
--   recCap       a RECORD capture.
--   recSelf      a RECURSIVE enclosing defun: the lift happens inside it and
--                the self-call path is untouched.
--   overapp      OVER-APPLIED (`k 1 2` against one parameter): not saturated,
--                so rule A refuses and the dynamic path runs the partial.
--   nested       a one-use lambda INSIDE the lifted lambda's body: rule A does
--                not recurse (the inner use sits at depth 1, `deniedNested`),
--                so the inner lambda keeps its closure and its `rt_apply`.
--   multiCap     TWO captures (arity 3, still inside the tcall budget).
--
-- The value rows are the differential; TestMain's DEFUNC U2 rows are the
-- structural half (which function calls which, and whether the box/rebox
-- discipline fired).


-- 1. one-use, saturated, TAIL site; total arity 2.
tailSite : Int -> Int
tailSite x =
    let
        k =
            \y -> x + y
    in
    k 1


-- 2. the same lift at a NON-TAIL site (the call is a let-bound operand).
nonTailSite : Int -> Int
nonTailSite x =
    let
        k =
            \y -> x * y

        base =
            k 2
    in
    100 - base


-- 3. TWO uses: stays dynamic (both dispatches), value unchanged.
twoUse : Int -> Int
twoUse x =
    let
        k =
            \y -> x + y
    in
    k 1 + k 2


-- 4. a String capture.
strCap : String
strCap =
    let
        s =
            "ab"

        k =
            \y -> s ++ y
    in
    k "!"


-- 5. a LIST capture — a heap object crossing into the lifted defun.
listCap : Int -> Int
listCap x =
    let
        xs =
            [ x, x + 1, x + 2 ]

        k =
            \y -> y + length xs
    in
    k 10


-- 6. a RECORD capture.
recCap : Int -> Int
recCap x =
    let
        r =
            { a = x, b = 2 }

        k =
            \y -> r.a + r.b + y
    in
    k 1


-- 7. a RECURSIVE enclosing defun: the lift happens inside it, the self-call is
-- not a candidate (it is a GRef, not a Var).
recSelf : Int -> Int
recSelf n =
    if n <= 0 then
        0
    else
        let
            k =
                \y -> y + 1
        in
        recSelf (n - 1) + k 0


-- 8. OVER-APPLIED: one parameter, two arguments — not saturated, stays dynamic.
overapp : Int -> Int
overapp x =
    let
        k =
            \y -> \z -> x + y + z
    in
    k 1 2


-- 9. a NESTED one-use lambda: the inner `j` sits inside the lifted `k`'s body,
-- so rule A denies it (depth 1) and it keeps its closure.
nested : Int -> Int
nested x =
    let
        k =
            \y ->
                let
                    j =
                        \z -> z + 1
                in
                j y + x
    in
    k 1


-- 10. TWO captures: arity 3, still within `maxTailCallArgs` (a tcall site).
multiCap : Int -> Int -> Int
multiCap x y =
    let
        k =
            \z -> x * 10 + y * 100 + z
    in
    k 1


-- 11. the RAW capture: `n` is an Int local the word arm holds UNBOXED (S4-w's
-- `isIntWExp` chain `x + 1`), and the lifted lambda reads it.  The call site
-- must REBOX it; a raw word crossing into a value slot is a GC misread, and the
-- churn row runs this program under QBE_HEAP_MB=16.
rawCap : Int -> Int
rawCap x =
    let
        n =
            x + 1

        k =
            \y -> n + y
    in
    k 10


main : Int
main =
    tailSite 3 + overapp 3 + nested 3
