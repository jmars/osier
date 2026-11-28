module HktOverapply exposing (main)

-- NEGATIVE (A5 U2) — A CONSTRUCTOR VARIABLE APPLIED BEYOND ITS DECLARED ARITY.
--
-- `Wrapped f` gives f kind `Type -> Type` (clause (2), the ADT's parameter) and
-- `f Int Int` applies it to two arguments (clause (1)). The two prescans must
-- AGREE, and here they cannot, so the door refuses BY NAME:
--
--   err type error at 21:20: f has kind Type -> Type but is applied to 2
--   arguments
--
-- The kind comes from the DECLARATION, not from the head's arity: letting the
-- head win would admit `Wrapped f` at a `Type -> Type -> Type` f and break the
-- `f Int` field W declares.


type Wrapped f
    = W (f Int)


use : Wrapped f -> f Int Int -> Int
use w x =
    0


main : String
main =
    "no"
