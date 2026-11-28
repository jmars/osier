module A3fPkgEscape exposing (main)

-- NEGATIVE (A3f U1) — A PACKAGE'S FIELD MAY NOT ESCAPE AS THE RESULT (P7).
--
-- The functor returns a first-class polytype `(type a. a -> a)` by handing back
-- one of its package's fields. That is a polytype flowing OUT of the checked
-- position, which the escape check refuses: the result seat skolemises the
-- result's `a`, and `p.m.twice`'s instantiation is a function type, so the
-- skolem cannot meet it.
--
-- The refusal is the SOUND direction and it STAYS RED after U1 — the row pins
-- that the new dispatch does not turn a leak into an accept.


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


esc : { m : S } -> (type a. a -> a)
esc p =
    p.m.twice


main : Int
main =
    0
