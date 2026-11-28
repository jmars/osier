module A3fPkgDirect exposing (main)

-- POSITIVE (A3f U1) — THE PACKAGE AS THE DOMAIN ITSELF (P5).
--
-- `S` is the whole domain, so the argument literal meets a record type whose
-- field IS a nested binder at the field's top — A2b U2's field seat, which
-- works on main (P5 was ACCEPTED before this unit). The row PINS the one-level
-- seat while `a3f_pkg_inline` pins the nested one U1 adds: the two together
-- show the difference between a field type that IS a binder and one that
-- CONTAINS one.
--
-- Output: "2|x!!".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


use : S -> String
use s =
    String.fromInt (s.twice (\n -> n + 1) 1)
        ++ "|"
        ++ s.twice (\s2 -> s2 ++ "!") "x"


main : String
main =
    use { twice = \f x -> f (f x) }
