module A2bFieldEscape exposing (main)

-- NEGATIVE (A2b U2) — THE FIELD POSITION'S ESCAPE CHECK (scope half).
--
-- `use { g = y }` checks the field's value `y` against the skolemised field
-- type; `y` is the ENCLOSING lambda's parameter, a monomorphic variable in
-- scope, so binding it to the skolem would let the field's type variable
-- outlive its position. The escape check's SCOPE surface (`ctx.locals`) catches
-- it — the same half `rank2_escape_neg` pins at the argument position, with the
-- RECORD TYPE as this position's result surface.
--
-- Pinned: the generalized summary
-- `the polymorphic binder's type variable escapes its position`.


use : { g : (type a. a -> a) } -> Int
use r =
    r.g 1


main : Int
main =
    (\y -> use { g = y }) (\x -> x)
