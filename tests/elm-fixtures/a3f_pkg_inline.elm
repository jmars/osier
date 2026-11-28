module A3fPkgInline exposing (main)

-- POSITIVE (A3f U1) — THE PACKAGE WRITTEN INLINE AT THE APPLICATION (P3).
--
-- RED-FIRST on main @860ebf5: the package literal `{ m = { twice = ... } }`
-- meets the functor domain `{ m : S }`, whose field type CONTAINS a nested
-- `type` binder without being one. `checkRecordAgainst` dispatched on
-- `isForall`, so the field fell to infer-then-unify and the unifier refused it:
--
--   err type error at 6:8: a polymorphic type may not be unified — annotate the
--   argument ((a -> a) -> a -> a vs (type a. (a -> a) -> a -> a))
--
-- U1 dispatches on `containsForall` and CHECKS the field's value against the
-- field type, so the record literal re-enters `checkRecordAgainst` one level
-- down and `twice`'s binder meets A2b U2's field seat (skolemise → check →
-- escape against the immediate enclosing record type → unmark).
--
-- Output: "2|x!!" — and both halves matter: the two reads instantiate
-- `twice`'s binder independently (a seat that shared one instantiation reds the
-- String read with the rank-1 wall).


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


apply : { m : S } -> String
apply p =
    String.fromInt (p.m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ p.m.twice (\s -> s ++ "!") "x"


main : String
main =
    apply { m = { twice = \f x -> f (f x) } }
