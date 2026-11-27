module A2bLetSigOk exposing (main)

-- POSITIVE (A2b U1) — A `let` ANNOTATION AT A LEGAL POSITION IS NOT OVER-REFUSED.
--
-- The walk now descends into `let` signatures, so this row pins that the descent
-- does not start refusing the annotations it newly sees: the binder sits at the
-- let annotation's own arrow DOMAIN, which has been a legal position since A2.
--
-- HONEST SCOPE: the walk VALIDATES this annotation; the checker does not yet
-- CHECK it (a `let` signature is ignored by the type checker on main @898f8ac —
-- MEASURED: `f : Int` beside `f x = x` compiles). The let-RHS CHECK SEAT is
-- A2b U3's; this row reds if the new walk refuses a legal let annotation.
--
-- Output: 3 (`f` applies its polymorphic argument at Int).


main : Int
main =
    let
        f : (type a. a -> a) -> Int
        f g =
            g 3
    in
    f (\x -> x)
