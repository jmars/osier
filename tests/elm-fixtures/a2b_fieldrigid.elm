module A2bFieldRigid exposing (main)

-- NEGATIVE (A2b U2) — THE FIELD CHECK IS A CHECK, not a bind.
--
-- The field's binder is SKOLEMISED, so `\x -> x + 1` meets `+`'s flex
-- `number` against a RIGID variable and refuses in the unifier. A seat that
-- bound the skolem, or that inferred the field first and generalized
-- `number -> number`, would accept a field that is `a -> a` only for
-- `a = number`.
--
-- Pinned: `cannot unify number with a`.


mk : { g : (type a. a -> a) }
mk =
    { g = \x -> x + 1 }


main : Int
main =
    0
