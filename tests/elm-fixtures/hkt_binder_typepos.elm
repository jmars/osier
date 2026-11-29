module HktBinderTypepos exposing (main)

-- NEGATIVE (A4 U1) — A CONSTRUCTOR VARIABLE USED AS A TYPE UNDER A BINDER.
--
-- The binder is admitted (A4 U1), but `f` is applied at the first arrow's
-- domain (`f Int`) and then used BARE (`f ->`), where a value type belongs. A
-- bare occurrence has no argument to apply the kind to, so A5 U2's rule (6)
-- still refuses BY NAME:
--
--   err type error at 13:16: f is applied as a type constructor elsewhere in
--   this annotation and cannot also be used as a type
--
-- The legal bare spelling is an argument at a known ADT's constructor
-- parameter (`Wrapped f`, `Functor f`), which the rule exempts by construction.


bad : (type f. f -> f Int -> Int) -> Int
bad g =
    0


main : String
main =
    "no"
