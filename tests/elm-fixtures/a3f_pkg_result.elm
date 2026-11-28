module A3fPkgResult exposing (main)

-- POSITIVE (A3f U1) — A FUNCTOR THAT BUILDS ITS PACKAGE (P4).
--
-- RED-FIRST on main @860ebf5: the clause's expected RESULT is `{ m : S }`,
-- which CONTAINS a binder, so `checkClauseResultM` sends it to the result seat
-- (`checkResultAgainst`); the seat's non-`TForall` arm is `checkAgainst`, whose
-- record arm dispatched on `isForall` — the field `m` is a RECORD, not a
-- `TForall` — so the literal was inferred and the unifier refused:
--
--   err type error at 4:1: a polymorphic type may not be unified — annotate the
--   argument ((a -> a) -> a -> a vs (type a. (a -> a) -> a -> a))
--
-- With U1's `containsForall` dispatch the same route CHECKS the field, so a
-- function can RETURN a package (the `mk : Int -> { m : S }` shape).
--
-- Output: "3|x!!".


type alias S =
    { twice : (type a. (a -> a) -> a -> a)
    }


mk : Int -> { m : S }
mk n =
    { m = { twice = \f x -> f (f x) } }


main : String
main =
    let
        p =
            mk 0
    in
    String.fromInt (p.m.twice (\n -> n + 1) 1)
        ++ "|"
        ++ p.m.twice (\s -> s ++ "!") "x"
