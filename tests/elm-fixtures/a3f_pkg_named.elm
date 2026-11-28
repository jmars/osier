module A3fPkgNamed exposing (main)

-- POSITIVE (A3f U1) — THE PACKAGE AS A NAMED VALUE (P2).
--
-- A FUNCTOR's domain is a one-field record whose FIELD TYPE is a record of
-- polytyped fields: `S` is the package SIGNATURE (a record alias whose one
-- field is a nested `type` binder), and `{ m : S }` is the functor's domain.
-- The field type CONTAINS a binder without BEING one, which is the shape the
-- pre-U1 checker dispatched to infer-then-unify (`isForall`), so the literal
-- died in the unifier's `PolyUnify` arm.
--
-- `impl` is the package's IMPLEMENTATION, annotated `S`, so this route already
-- worked on main (the field's binder is at the TOP of the field type — A2b
-- U2's seat). The row PINS that route while the INLINE twin below
-- (`a3f_pkg_inline`) is the one U1's dispatch makes work.
--
-- Output: "3|x!!".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


impl : S
impl =
    { twice = \f x -> f (f x) }


apply : { m : S } -> String
apply p =
    String.fromInt (p.m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ p.m.twice (\s -> s ++ "!") "x"


main : String
main =
    apply { m = impl }
