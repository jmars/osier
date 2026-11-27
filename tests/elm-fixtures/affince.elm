module Affince exposing
    ( main, relink, maphead, trunc, shared, param, callarg, emptyArg, consTail, deep
    )

-- AFFINE U3 — THE VALUE HALF of RULE C1 (cons-spine relink,
-- `src/Mid/Qbe/Affine.elm`): a list that is built in this frame and handed to a
-- SPINE-REBUILDING callee — `f xs = … y :: f rest …` — has its own cells
-- relinked in place instead of a fresh spine being allocated cell by cell.
--
-- Every function below is ONE shape of the rule, and every row in the gate
-- (`run affince <fn> "<expected>" [args]`) is the same program compiled twice by
-- the measurement: once with the pass ON (the default word-arm compile) and once
-- with `QBE_NOAFFINE=0`.  THE GOLDEN IS THE KNOB-OFF ANSWER — the differential is
-- the oracle, because the pass must not change what a program MEANS.  The
-- structural half (the lifted `affine$…` variant and the two stores, and the
-- four refused shapes keeping their copying body) lives in TestMain's AFFINE U3
-- rows, which red when the knob is off.
--
-- What each row pins:
--
--   relink      an APPEND-shaped seat (`base` is a parameter, the head is the
--               pattern binder): the cdr is relinked, the head is not rewritten.
--   maphead     a MAP-shaped seat (the head is a CALL): BOTH slots are
--               rewritten, and the head is evaluated before the recursion.
--   trunc       a TAKE-shaped seat (the base is `[]`, behind an `if`): the walk
--               stops where the base is stored, so the tail is cut off.
--   shared      the SAME list is handed to TWO calls: not one use, so neither
--               call may relink it — the copying body runs twice.
--   param       the argument is the CALLER's own parameter: refused, because
--               proving it dead needs whole-program ownership this pass does
--               not claim (U3 MEASURED that population at 2 sites).
--   callarg     the argument is a CALL RESULT, not a fresh list: refused.
--   emptyArg    the fresh list is EMPTY: the empty alt is taken, nothing is
--               relinked, and the base comes back.
--   consTail    a fresh `cons` whose tail is a fresh literal: still wholly
--               fresh, so it fires.
--   deep        twenty cells relinked in one walk (the shape the young-arm
--               write barrier has to survive).
--
-- The value rows are the differential; TestMain's AFFINE U3 rows are the
-- structural half.


-- APPEND-shaped: the base is a PARAMETER, the head is the pattern binder.
myAppend : List Int -> List Int -> List Int
myAppend xs ys =
    case xs of
        y :: rest ->
            y :: myAppend rest ys

        [] ->
            ys


-- MAP-shaped: the head is a CALL, so the head slot is rewritten too.
mapPlus : Int -> List Int -> List Int
mapPlus n xs =
    case xs of
        y :: rest ->
            (y + n) :: mapPlus n rest

        [] ->
            []


-- TAKE-shaped: the base is `[]`, behind an `if` the shape matcher sees through.
takeN : Int -> List Int -> List Int
takeN n xs =
    if n <= 0 then
        []

    else
        case xs of
            y :: rest ->
                y :: takeN (n - 1) rest

            [] ->
                []


-- a fresh list, one use: the spine is relinked in place.
relink : Int
relink =
    let
        xs =
            [ 1, 2, 3 ]

        ys =
            myAppend xs [ 9 ]
    in
    sum ys


-- a fresh list, a head-writing seat: both slots rewritten.
maphead : Int
maphead =
    let
        xs =
            [ 1, 2, 3 ]

        ys =
            mapPlus 10 xs
    in
    sum ys


-- a fresh list, truncated: the last relinked cdr is the base (`[]`).
trunc : Int
trunc =
    let
        xs =
            [ 10, 20, 30, 40 ]

        ys =
            takeN 2 xs
    in
    sum ys


-- TWO uses of the same list: neither call may relink it.
shared : Int
shared =
    let
        xs =
            [ 5, 6 ]

        a =
            myAppend xs [ 7 ]

        b =
            myAppend xs [ 8 ]
    in
    sum a + sum b


-- the argument is the CALLER's own parameter: refused.
param : List Int -> Int
param xs =
    let
        ys =
            myAppend xs [ 0 ]
    in
    sum ys


-- the argument is a CALL RESULT, not a fresh list: refused.
callarg : Int
callarg =
    let
        xs =
            mapPlus 0 [ 3, 2, 1 ]

        ys =
            myAppend xs [ 4 ]
    in
    sum ys


-- the fresh list is EMPTY: the empty alt is taken.
emptyArg : Int
emptyArg =
    let
        xs =
            []

        ys =
            myAppend xs [ 4 ]
    in
    sum ys


-- a fresh `cons` whose tail is a fresh literal: wholly fresh.
consTail : Int
consTail =
    let
        xs =
            1 :: [ 2, 3 ]

        ys =
            myAppend xs [ 4 ]
    in
    sum ys


-- twenty cells, one walk: the barrier's shape.
deep : Int
deep =
    let
        xs =
            [ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 ]

        ys =
            myAppend xs [ 21 ]
    in
    sum ys


main : Int
main =
    relink
        + maphead
        + trunc
        + shared
        + param [ 1, 2 ]
        + callarg
        + emptyArg
        + consTail
        + deep
