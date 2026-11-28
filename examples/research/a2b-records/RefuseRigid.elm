module RefuseRigid exposing (main)

-- NEGATIVE (A2b U4) — THE MODULE'S FIELD IS CHECKED, NOT INFERRED.
--
-- The same `Module` signature as `Records.elm`, with a `twice` that only works
-- at `number`. The field's binder is SKOLEMISED, so `f (f 1)` meets `+`'s flex
-- `number` against a RIGID `a` and refuses in the unifier. A checker that
-- inferred the field and unified it with the signature would accept a module
-- that is polymorphic only where the signature promises more.
--
-- Pinned: `cannot unify number with a`.


type alias Module =
    { twice : (type a. (a -> a) -> a -> a)
    , pair : (type b. b -> ( b, b ))
    }


bad : Module
bad =
    { twice = \f x -> f (f 1)
    , pair = \x -> ( x, x )
    }


main : Int
main =
    0
