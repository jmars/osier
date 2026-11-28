module A3fRefuseUpdate exposing (main)

-- REFUSAL (A3f, the PARKED follow-up — ledger #844) — a record UPDATE whose
-- base field type CONTAINS a binder still refuses.
--
-- A3f widened the CHECKER's field dispatch from `isForall` to `containsForall`
-- at the record-LITERAL seat and its result twin. The record UPDATE seat
-- (`Infer.polyFieldOf`) still dispatches on `isForall`, so a field whose type
-- merely CONTAINS a binder takes infer-then-unify and dies in `PolyUnify` — the
-- same refusal the pre-A3f literal path gave. The fix is the same one-arm
-- treatment (`containsForall` + `checkAgainst`) at that seat; it is its own unit
-- because it moves the matrix past this unit's ratified count.
--
-- Measured (this tree, `QBE_ENTRY=A3fRefuseUpdate.main node run.js …`):
--
--   err type error at 30:11: a polymorphic type may not be unified — annotate
--   the argument ((a -> a) -> a -> a vs (type a. (a -> a) -> a -> a))
--
-- The sound direction: nothing is accepted that should not be, so this is an
-- over-refusal pinned rather than a hole.


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


bump : { m : S } -> { m : S }
bump p =
    { p | m = { twice = \f x -> f (f x) } }


main : String
main =
    String.fromInt (bump { m = { twice = \f x -> f (f x) } }.m.twice (\n -> n + 1) 1)
