module LetStarThree exposing (main)

-- NEGATIVE: the v1 SHAPE.  `let+` takes exactly two bindings.  A general n-ary
-- `and+` chain is NOT right-nestable with `map2` alone — the later binders'
-- body has to sit INSIDE the earlier binder's lambda, so the obvious
-- `map2 (\a acc -> acc) e …` leaves the inner expression outside that scope
-- and its names unbound — so the parser refuses 1 and 3+ bindings with this
-- named message instead of mis-desugaring them.  Pinned so that a later unit
-- generalising the chain has an asymmetry proof.

import Maybe exposing (map2)


main : Maybe Int
main =
    let+ a = Just 1 and+ b = Just 2 and+ c = Just 3 in
    a + b + c
