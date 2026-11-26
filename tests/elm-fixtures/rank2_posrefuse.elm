module Rank2PosRefuse exposing (main)

-- NEGATIVE (RANK-2 U2) — THE POSITION RULE, by name.
--
-- The parser (U1) accepts a nested `type` binder in ANY parenthesized type —
-- argument, tuple element, record field, ctor argument — and the CHECKER is
-- what refuses the positions it does not implement: a binder may appear only as
-- the DOMAIN of a function's arrow chain (`Env.firstBadBinder`'s
-- `mispositioned` walk, run at the unit's door before any inference).
--
-- This fixture spells the RESULT position — `Int -> (type a. a -> a)`, a
-- function that RETURNS a polytype — which is a first-class polytype and is
-- parked as A2b. A parser-only surface with a signature-only refusal would
-- silently type it at the binder-dropped monotype.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- position`.


use : Int -> (type a. a -> a)
use n =
    \x -> x


main : Int
main =
    0
