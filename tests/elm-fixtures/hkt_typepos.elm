module HktTypepos exposing (main)

-- NEGATIVE (A5 U2) — A CONSTRUCTOR VARIABLE USED AS A TYPE.
--
-- `f` is applied at the first arrow's DOMAIN (`f a`) and then used BARE
-- (`f ->`), where a value type belongs. A bare occurrence has no argument to
-- apply the kind to, so the door refuses BY NAME:
--
--   err type error at 16:7: f is applied as a type constructor elsewhere in this
--   annotation and cannot also be used as a type
--
-- The legal bare spelling is an argument at a known ADT's constructor parameter
-- (`Wrapped f`, `Functor f`), which the rule exempts by construction.


bad : f -> f a -> Int
bad x y =
    0


main : String
main =
    "no"
