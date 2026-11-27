module A2bHolePoly exposing (main)

-- NEGATIVE (A2b U2) — A TYPE HOLE WHOSE DEMAND IS A POLYTYPE (the M1 interaction).
--
-- `f : (type a. a -> a) -> _` with `f g = g`: the result is a type HOLE, and
-- the body `g` is the pattern variable bound to the signature's `TForall`, so
-- the clause's result unify binds the hole's variable to the POLYTYPE. The M1
-- close (`Synthesize.closeTop`) refuses a `TForall` target as rigid — closing a
-- row over it would specialize the binder — instead of absorbing the polytype
-- into the scheme.
--
-- MEASURED: the refusal is `CloseRigid`, NOT `CloseNonRow` (the plan's guess):
-- `closeTop`'s `TForall` arm returns `Err CloseRigid`, so the message is the
-- "cannot be closed over a shape containing a rigid type variable" sentence.
--
-- Pinned: `cannot be closed over a shape containing a rigid type variable`.


f : (type a. a -> a) -> _
f g =
    g


main : Int
main =
    0
