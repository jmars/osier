module HktMismatch exposing (main)

-- NEGATIVE (A5 U2) — THE SOUND REFUSAL AFTER THE HEAD IS RESOLVED.
--
-- The signature says `Wrapped List`, so the constructor's field is `List Int`;
-- the body passes `Just 5` (`Maybe number`). Rule (ii) binds `f := Maybe` from
-- the ARGUMENT and the annotation demands `List`, so the two heads clash after
-- reduction — a plain `cannot unify`-class refusal, not a kind error:
--
--   err type error at 22:1: cannot unify Prelude.Maybe with List
--
-- The row is the guard on the guard: an implementation that let `f` be bound
-- TWICE (or that unified the two constructor VALUES as if they were the same
-- kind of thing) would accept this program.


type Wrapped f
    = W (f Int)


w : Wrapped List
w =
    W (Just 5)


main : String
main =
    "no"
