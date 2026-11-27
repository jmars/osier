module A2bPolyUnify exposing (main)

-- NEGATIVE (A2b U2) — THE UNIFIER STILL REFUSES TO DECOMPOSE A POLYTYPE.
--
-- The new seats are CHECKS; they do not widen the unifier. `pass g = g` returns
-- a polytype at the monotype `Int -> Int`, which is a first-class-polytype use
-- the checker does not have (no impredicativity), so `Unify.PolyUnify` refuses
-- by name. A seat that let the clause result accept the polytype — instead of
-- checking the body against the skolemised body — would red this row.
--
-- Pinned: `a polymorphic type may not be unified`.


pass : (type a. a -> a) -> (Int -> Int)
pass g =
    g


main : Int
main =
    0
