module Cmpfast exposing (ltfix, lefix, gtfix, gefix, boolgt, ltfloat, boxedlt, boxfix, nanlt, nanle, inflt, infge)

-- THE COMPARISON FAMILY'S FIXNUM FAST PATH (handoff-rt1-fixnum).
--
-- `Rt.< <= > >=` now start with a fixnum fast path:
--
--     if (mkbool(tagis(a, 0)) && mkbool(tagis(bb, 0))) {
--       return mkbool(payload(a, 0) < payload(bb, 0));
--     }
--
-- The fast block is the slow path's OWN else expression, so every row here is
-- a pin that the guard did not change an answer — and each family is a
-- different rung of the dispatch:
--
--   ltfix/lefix/gtfix/gefix  the FIXNUM rung (both operands `...000`), i.e.
--                            the block the unit exists for;
--   boolgt                   the result is a Boolean VALUE, printed (the fast
--                            block builds the same mkbool the slow one does);
--   ltfloat                  both operands FLOATS — the guard must DECLINE and
--                            the untouched slow path must take it;
--   boxedlt/boxfix           operands outside i61, i.e. code-13 BOXED Ints.
--                            `tagis(v, 0)` is the NUMERIC predicate (fixnum OR
--                            code-13), so these two rows take the FAST block,
--                            not the slow one — the divergence from "a boxed
--                            Int takes the slow path verbatim" is stated in
--                            the runtime comment and pinned here: the fast
--                            block's `payload(a, 0)` reads the boxed cell's
--                            i64, which is exactly what the slow path's else
--                            does, so the answer is identical;
--   nanlt/nanle/inflt/infge   NaN and Infinity operands.  NaN compares False
--                            to everything (the slow path's `ucomisd`), and
--                            the guard must NOT swallow a float — a fast path
--                            that treated a float word as a fixnum would
--                            answer a number instead of False.
--
-- Every function takes its operand from argv (the gate's intproc rows pass
-- it), for intcorner.elm's reason: the arithmetic stays visible as arithmetic.
-- Anything above i61 is spelled as a product of literals for intcorner's
-- reason too (no single literal above 2^53 is needed to reach it).


{-| The fixnum rung, one row per operator, against a literal second operand
(so both the argv value and the literal reach `Rt.<` as fixnums). -}
ltfix : Int -> Int
ltfix x =
    if x < 5 then 1 else 0


lefix : Int -> Int
lefix x =
    if x <= 5 then 1 else 0


gtfix : Int -> Int
gtfix x =
    if x > 5 then 1 else 0


gefix : Int -> Int
gefix x =
    if x >= 5 then 1 else 0


{-| The result as a BOOLEAN VALUE rather than a 1/0 Int: the printer reads it,
so a fast block that built the wrong tag would show up as a refused word
rather than a wrong number. -}
boolgt : Int -> Bool
boolgt x =
    x > 5


{-| Both operands FLOATS: `tagis(v, 0)` is False for tag 12, so the guard
declines and the untouched slow path (Rt.asF twice + ucomisd) answers. -}
ltfloat : Int -> Int
ltfloat x =
    if toFloat x / 2.0 < 2.5 then 1 else 0


{-| Two BOXED Ints (2^60 and 2^60 + 1024 are both outside i61): the fast path
takes them through the code-13 payload read, which is the slow path's own
else expression. -}
boxedlt : Int -> Int
boxedlt x =
    if (x * 1024 * 1024 * 1024 * 1024 * 1024 * 1024 * 4) < (x * 1024 * 1024 * 1024 * 1024 * 1024 * 1024 * 4 + 1024) then
        1

    else
        0


{-| One BOXED operand against a fixnum. -}
boxfix : Int -> Int
boxfix x =
    if x * 1024 * 1024 * 1024 * 1024 * 1024 * 1024 * 4 > 5 then 1 else 0


{-| NaN (sqrt of a negative) against a fixnum-valued float: False. -}
nanlt : Int -> Int
nanlt x =
    if sqrt (toFloat (0 - x)) < 3.0 then 1 else 0


nanle : Int -> Int
nanle x =
    if sqrt (toFloat (0 - x)) <= 3.0 then 1 else 0


{-| Infinity (a float division by zero) against a fixnum-valued float: True. -}
inflt : Int -> Int
inflt x =
    if toFloat x / 0.0 > 3.0 then 1 else 0


infge : Int -> Int
infge x =
    if toFloat x / 0.0 >= toFloat x / 0.0 then 1 else 0
