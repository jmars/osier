module Affinev exposing
    ( main, direct, binder, shared, captured, nested, wild, esc, twoAlt, nobind, pair, litArg, retRead
    )

-- AFFINE U2 — THE VALUE HALF of RULE E-CTOR (`src/Mid/Qbe/Affine.elm`): a
-- constructor cell that is built and immediately taken apart again by a `case`
-- never exists — the pattern's binders are bound to the constructor's FIELD
-- VALUES and no cell is allocated.
--
-- Every function below is ONE shape of the rule, and every row in the gate
-- (`run affinev <fn> "<expected>" [args]`) is the same program compiled twice
-- by the measurement: once with the pass ON (the default word-arm compile) and
-- once with `QBE_NOAFFINE=0`.  THE GOLDEN IS THE KNOB-OFF ANSWER — the
-- differential is the oracle, because the pass must not change what a program
-- MEANS.  The structural half (no `Rt.con`, no `Box` call, no tag test) lives
-- in TestMain's AFFINE U2 rows, which red when the knob is off.
--
-- What each row pins:
--
--   direct      shape (B): the `case` scrutinee IS the constructor call, so
--               there is no binder to count — the cell is built for this
--               `case` and nothing else.
--   binder      shape (A): a `let`-bound cell whose ONE use is the `case`
--               scrutinee.
--   shared      the SAME binder read by TWO `case`s: not one use, so the cell
--               stays and both cases read it.
--   captured    the only use sits inside a nested `let` FUNCTION (a closure
--               that could outlive the frame): the cell stays.
--   nested      the taken alt has a LITERAL sub-pattern (`Pair 1 n`), whose
--               test this rule cannot decide statically: the cell stays.
--   wild        a wildcard alt after the constructor alt: the constructor alt
--               is taken, so the cell is elided.
--   esc         the cell is handed to a CALL: it escapes, so it stays.
--   twoAlt      a NON-matching constructor alt first (`Empty`), then the
--               matching one: the first alt provably fails, the second is
--               taken.
--   nobind      the pattern binds NOTHING (`Box _`): the elision is still legal
--               because the constructor's argument is a variable, so skipping
--               its evaluation is unobservable.
--   pair        TWO fields, both bound (element 1 -> first arg, element 2 ->
--               second): the cell layout is `[tag, a1, a2]`.
--   litArg      the constructor's argument is a LITERAL (`Box 7`).
--   retRead     the cell is RETURNED by its binder (`let y = Box x in y`), so
--               the binder's one use is the RETURN: not elided — read back
--               through a `case` in the caller.
--
-- The value rows are the differential; TestMain's AFFINE U2 rows are the
-- structural half.


type Box
    = Box Int
    | Empty


type Pair
    = Pair Int Int


-- shape (B): the scrutinee IS the constructor call.
direct : Int -> Int
direct x =
    case Box x of
        Box n ->
            n + 1

        Empty ->
            0


-- shape (A): a let-bound cell, ONE use, that use is the case scrutinee.
binder : Int -> Int
binder x =
    let
        y =
            Box x
    in
    case y of
        Box n ->
            n + 1

        Empty ->
            0


-- TWO uses of the same binder: not a candidate.
shared : Int -> Int
shared x =
    let
        y =
            Box x
    in
    (case y of
        Box n ->
            n

        Empty ->
            0
    )
        + (case y of
            Box n ->
                n * 2

            Empty ->
                0
          )


-- the only use is a CAPTURE (inside a nested let-function).
captured : Int -> Int
captured x =
    let
        y =
            Box x

        k n =
            case y of
                Box m ->
                    m + n

                Empty ->
                    0
    in
    k 1 + k 2


-- the taken alt's test is a LITERAL sub-pattern: undecidable, so not elided.
nested : Int -> Int
nested x =
    let
        y =
            Pair x 1
    in
    case y of
        Pair 1 n ->
            n

        Pair a b ->
            a + b


-- a wildcard alt AFTER the constructor alt: the constructor alt is taken.
wild : Int -> Int
wild x =
    let
        y =
            Box x
    in
    case y of
        Box n ->
            n

        _ ->
            0


size : Box -> Int
size b =
    case b of
        Box n ->
            n

        Empty ->
            0


-- the cell ESCAPES into a call.
esc : Int -> Int
esc x =
    let
        y =
            Box x
    in
    size y


-- a NON-matching constructor alt first, then the matching one.
twoAlt : Int -> Int
twoAlt x =
    let
        y =
            Box x
    in
    case y of
        Empty ->
            0

        Box n ->
            n + 2


-- the pattern binds NOTHING.
nobind : Int -> Int
nobind x =
    let
        y =
            Box x
    in
    case y of
        Box _ ->
            7

        Empty ->
            0


-- two fields, both bound.
pair : Int -> Int -> Int
pair x y =
    let
        p =
            Pair x y
    in
    case p of
        Pair a b ->
            a * 10 + b


-- the constructor's argument is a literal.
litArg : Int -> Int
litArg x =
    let
        y =
            Box 7
    in
    case y of
        Box n ->
            n + x

        Empty ->
            0


-- the cell is RETURNED by its binder: the one use is the return.
ret : Int -> Box
ret x =
    let
        y =
            Box x
    in
    y


retRead : Int -> Int
retRead x =
    case ret x of
        Box n ->
            n + 5

        Empty ->
            0


main : Int
main =
    direct 10
        + binder 10
        + shared 10
        + captured 10
        + nested 5
        + wild 10
        + esc 10
        + twoAlt 10
        + nobind 10
        + pair 3 4
        + litArg 10
        + retRead 10
