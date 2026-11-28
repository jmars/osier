module A3fPkgHof exposing (main)

-- POSITIVE (A3f U1) — THE FUNCTOR PASSED AS A HIGHER-ORDER ARGUMENT (P6).
--
-- The domain is `({ m : S } -> String)`, which CONTAINS a binder, so the
-- argument (a lambda) is CHECKED rather than inferred: its parameter meets the
-- package type before its body is inferred, and `p.m.twice` instantiates
-- inside. This route worked on main already (the `containsForall` arm of
-- `applyPolyArgs` predates U1); the row PINS it so U1's dispatch change cannot
-- regress it.
--
-- Output: "3".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


impl : S
impl =
    { twice = \f x -> f (f x) }


run : ({ m : S } -> String) -> String
run k =
    k { m = impl }


main : String
main =
    run (\p -> String.fromInt (p.m.twice (\n -> n + 1) 1))
