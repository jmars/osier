module Rank2RigidNeg exposing (main)

-- NEGATIVE (RANK-2 U2): a rank-2 argument that SPECIALIZES the binder.
--
-- `(\x -> x + 1)` needs `x` to be a number. The argument is checked against the
-- SKOLEM (a fresh rigid variable), so `+`'s `number` variable meets a rigid one
-- and the unifier refuses — the same words as the rank-1 control
-- (`f : a -> String / f x = String.fromInt (x + 0)`): `cannot unify number with
-- a`. A checker that bound the skolem (or that inferred the lambda first and
-- accepted the generalized `number -> number`) reds here.
--
-- Pinned substring: `cannot unify number with a`.


use : (type a. a -> a) -> Int
use g =
    g 0


main : Int
main =
    use (\x -> x + 1)
