module A3fRefuseUpdate exposing (main)

-- REFUSAL (A3f U3) — what the record UPDATE seat still refuses.
--
-- U3 widened the update seat's dispatch from `isForall` to `containsForall`
-- (mirroring U1 at the record-LITERAL seat), so a PACKAGE-valued update —
-- `{ p | m = { twice = \f x -> f (f x) } }`, the field's type CONTAINING a
-- binder without being one — is now CHECKED and ACCEPTED. What stays refused
-- at that seat is a value that only works at ONE instantiation: the field's
-- binder is skolemised before the lambda is checked, so `f 1` meets `+`'s flex
-- `number` against a rigid `a`.
--
-- Measured (this tree, `QBE_ENTRY=A3fRefuseUpdate.main node run.js …`):
--
--   err type error at 34:33: cannot unify number with a
--
-- Before U3 the SAME program was refused one seat earlier and for a different
-- reason — `a polymorphic type may not be unified — annotate the argument
-- ((number -> a) -> b -> a vs (type a. (a -> a) -> a -> a))` at 30:11, the
-- update value inferred and then unified. The message moved because the check
-- now runs; gate row `a3f_upd_rigid` pins the moved one.
--
-- The sound direction: nothing is accepted that should not be, so this is an
-- over-refusal pinned rather than a hole.


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


bump : { m : S } -> { m : S }
bump p =
    { p | m = { twice = \f x -> f 1 } }


main : String
main =
    String.fromInt ((bump { m = { twice = \f x -> f (f x) } }).m.twice (\n -> n + 1) 1)
