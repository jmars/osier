module HktWrongarg exposing (main)

-- NEGATIVE (A5 U2) — THE DECLARATION SEAT: A COMPLETE TYPE WHERE A CONSTRUCTOR
-- IS EXPECTED.
--
-- `Wrapped`'s parameter f is `Type -> Type`, and `Int` is a type. Nothing at a
-- USE site would catch this (the signature is never applied), which is exactly
-- why the rule lives at the DECLARATION:
--
--   err type error at 22:13: Int is a type, not a type constructor: Wrapped's
--   parameter f expects Type -> Type
--
-- An argument whose kind cannot be read is the same refusal — never a default
-- (`Functor Foreign` would otherwise reach a use site with someone else's
-- message).


type Wrapped f
    = W (f Int)


w : Wrapped Int
w =
    W 5


main : String
main =
    "no"
