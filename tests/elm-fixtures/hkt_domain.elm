module HktDomain exposing (main)

-- NEGATIVE (A5 U2) — A CONSTRUCTOR VARIABLE AS A CONSTRUCTOR VARIABLE'S
-- ARGUMENT (`f g a`).
--
-- Every v1 arrow DOMAIN is `KType` (plan D2's restriction: the representation
-- can hold `Type -> Type` as a domain, the rule does not admit it), so a
-- constructor variable may not take one. The door refuses BY NAME:
--
--   err type error at 18:7: a type constructor variable may not take a
--   constructor variable as an argument
--
-- `f (g Int)` — the SATURATED spelling, whose type is a value type — is legal
-- and is what `hkt_flip` pins; the difference is the argument's shape, not its
-- meaning.


bad : f g a -> g b -> Int
bad x y =
    0


main : String
main =
    "no"
