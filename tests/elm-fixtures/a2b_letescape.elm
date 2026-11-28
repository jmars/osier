module A2bLetEscape exposing (main)

-- NEGATIVE (A2b U3) — THE LET POSITION'S ESCAPE CHECK (plan §4).
--
-- `f = y` checks `y` — the ENCLOSING lambda's parameter, a monomorphic variable
-- in scope — against the skolemised annotation `a -> a`, so the skolem is stored
-- in a binding that outlives the let. The escape check's SCOPE surface
-- (`ctx.locals`) refuses it: the skolem would escape the let-bound scheme's body,
-- which is this position's result surface.
--
-- This row is the LET SEAT's own proof: it COMPILED before this unit (MEASURED
-- on main @8db3d7c — the annotation was ignored, so `f` was just `y` and no
-- skolem existed). A checker that drops a `let` signature accepts it.
--
-- Pinned: `the polymorphic binder's type variable escapes its position`.


main : Int
main =
    (\y ->
        let
            f : (type a. a -> a)
            f =
                y
        in
        f 1
    )
        (\x -> x)
