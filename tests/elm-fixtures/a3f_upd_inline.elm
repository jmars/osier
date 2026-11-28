module A3fUpdInline exposing (main)

-- POSITIVE (A3f U3) — THE RECORD-UPDATE SEAT.
--
-- The update `{ p | m = { twice = ... } }` writes a PACKAGE literal into a
-- field whose type CONTAINS a binder without BEING one (`S` is a record of
-- polytyped fields). `Infer.polyFieldOf` dispatched on `isForall`, so the base
-- field was not recognised, the value was inferred and the unifier refused it
-- by name — the same refusal U1 removed at the record-LITERAL seat.
--
-- U3 dispatches on `containsForall` and CHECKS the value against the field
-- type, so the literal re-enters the record seat one level down and `twice`'s
-- binder meets A2b U2's `checkFieldAgainst` (skolemise → check → escape
-- against the immediate enclosing record type → unmark). Both reads below use
-- `twice` at a DIFFERENT instantiation (Int and String), so a seat that shared
-- one instantiation per field would red the second read with the rank-1 wall.
--
-- Output: "3|x!!".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


bump : { m : S } -> { m : S }
bump p =
    { p | m = { twice = \f x -> f (f x) } }


main : String
main =
    String.fromInt ((bump { m = { twice = \f x -> f (f x) } }).m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ (bump { m = { twice = \f x -> f (f x) } }).m.twice (\s -> s ++ "!") "x"
