module A3fPkgRigid exposing (main)

-- NEGATIVE (A3f U1) — THE INLINE PACKAGE IS CHECKED, NOT INFERRED.
--
-- The same inline package as `a3f_pkg_inline`, with a `twice` that only works
-- at `number`. Because U1 routes the field through `checkAgainst`, `twice`'s
-- binder is SKOLEMISED before its lambda is checked, so `f (f 1)` meets `+`'s
-- flex `number` against a RIGID `a` and refuses in the unifier.
--
-- A dispatch that inferred the package first (the pre-U1 path) would refuse
-- this program too, but for a different reason (`a polymorphic type may not be
-- unified`) — the row's expected substring is what separates "the check ran"
-- from "the unifier happened to refuse".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


apply : { m : S } -> String
apply p =
    String.fromInt (p.m.twice (\n -> n + 1) 1)


main : String
main =
    apply { m = { twice = \f x -> f (f 1) } }
