module HktArity exposing (main)

-- NEGATIVE (A5 U2) — ONE NAME AT TWO ARITIES.
--
-- A constructor variable's kind is its FIRST-USE arity, and `VarId.kind` is
-- immutable (kinds cannot flow through the substitution, which maps ids to
-- TYPES), so `f a` and `f a b` cannot both be right. The door refuses BY NAME,
-- reporting the second occurrence's own node:
--
--   err type error at 13:14: f is applied to 1 argument and to 2


bad : f a -> f a b -> Int
bad x y =
    0


main : String
main =
    "no"
