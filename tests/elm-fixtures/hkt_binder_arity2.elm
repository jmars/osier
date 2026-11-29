module HktBinderArity2 exposing (main)

-- POSITIVE (A4 U1) — THE BINDER'S KIND IS BODY-DETERMINED, NOT FIXED AT ONE.
--
-- `f Int Int` makes `f` a `Type -> Type -> Type` variable in the binder's body
-- (`collectHeadArities` reads arity 2), so the skolem is that kind and
-- `\x -> x` checks against `f* Int Int -> f* Int Int`. Pin: the program runs
-- and prints `1` — the arity comes from the uses, so a second arity is not a
-- special case of the rule, it is the same rule.


use : (type f. f Int Int -> f Int Int) -> Int
use g =
    1


main : String
main =
    String.fromInt (use (\x -> x))
