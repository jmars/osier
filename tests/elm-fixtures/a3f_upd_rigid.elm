module A3fUpdRigid exposing (main)

-- NEGATIVE (A3f U3) — THE UPDATE SEAT IS A CHECK, NOT AN INFERENCE.
--
-- The same update as `a3f_upd_inline`, with a `twice` that only works at
-- `number`. Because U3 routes the field through `checkAgainst`, `twice`'s
-- binder is SKOLEMISED before its lambda is checked, so `f 1` meets `+`'s flex
-- `number` against a RIGID `a` and refuses in the unifier.
--
-- A dispatch that inferred the update value first (the pre-U3 path) would
-- refuse this program too, but for a different reason (`a polymorphic type may
-- not be unified`) — the row's expected substring is what separates "the check
-- ran" from "the unifier happened to refuse".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


bump : { m : S } -> { m : S }
bump p =
    { p | m = { twice = \f x -> f 1 } }


main : String
main =
    String.fromInt ((bump { m = { twice = \f x -> f (f x) } }).m.twice (\n -> n + 1) 1)
