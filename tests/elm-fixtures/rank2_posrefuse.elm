module Rank2PosRefuse exposing (main)

-- POSITIVE (A2b U2) — THE RESULT POSITION, CHECKED. This row was the NEGATIVE
-- `rank2_posrefuse`; it keeps its NAME (the plan's "rank2_posrefuse flips to a
-- positive") and pins the accept instead.
--
-- Under rank-2 U2 the position rule refused a binder in an arrow's RESULT
-- ("a `type` binder is allowed only in a function's argument position"). A2b U1
-- legalized the position, and the CHECKER still refused the program: the
-- clause's body was INFERRED (`\x -> x` at a fresh variable) and then unified
-- with the expected `(type a. a -> a)`, which the unifier refuses by name
-- (`a polymorphic type may not be unified`, MEASURED at 21:1 on main @9dd9607).
--
-- A2b U2's result seat CHECKS the body instead: the expected result
-- skolemises, the body is checked against the skolemised body (a lambda
-- annotation-directed), the escape check runs with the clause's own type as
-- the result surface, and the skolems are un-marked. `use` is then used at two
-- types — the same value, two instantiations.
--
-- Output: "2|x".


use : Int -> (type a. a -> a)
use n =
    \x -> x


main : String
main =
    String.fromInt (use 1 2) ++ "|" ++ use 1 "x"
