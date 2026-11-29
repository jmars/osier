module HktBinderEscape exposing (main)

-- NEGATIVE (A4 U1) — THE KARROW SKOLEM CANNOT ESCAPE ITS POSITION.
--
-- The argument `\x -> y x` applies the ENCLOSING lambda's parameter `y` (a
-- monomorphic variable) to the skolem-headed `f* a*`, so the unification
-- stores the skolem in an OUTER variable that outlives the argument check.
-- `escapeCheck`'s scope walk sees it (`Rep.occurs` descends a `TApp`'s head, so
-- a skolem-headed application is not invisible) and refuses:
--
--   err type error at 13:12: the polymorphic binder's type variable escapes
--   its position
--
-- The legal shape is one the checker can pass along or generalize:
-- `use (\x -> x)` (hkt_binder) or a lambda the checker generalizes itself.


use : (type f. f a -> f a) -> String
use g =
    "ok"


main : String
main =
    (\y -> use (\x -> y x)) (\x -> x)
