module A2bResArrow exposing (main)

-- POSITIVE (A2b U2) — THE RESULT SEAT's "CONTAINS" HALF: an arrow DOMAIN inside
-- the result position.
--
-- `f : Int -> ((type a. a -> a) -> String)` puts the binder at the DOMAIN of an
-- arrow that is itself the clause's RESULT. The position has been legal since
-- A2 (an arrow's domain always was), and the binder is not at the top of the
-- result, so this is the half of the result seat where the expected type
-- CONTAINS a `TForall` rather than being one: `checkResultAgainst` dispatches to
-- `checkAgainst`, which peels the clause's own arrow and checks the returned
-- lambda ANNOTATION-DIRECTED — so the lambda's parameter `g` meets the
-- polytype BEFORE its body is inferred and `g` is usable at two types.
--
-- BEFORE (main @9dd9607, MEASURED): `err type error at 6:42: cannot unify Int
-- with String` — the rank-1 wall (P5's shape), because the body was inferred
-- rank-1 and `g` was already `Int -> …` at the second use.
--
-- Output: "7|x".


f : Int -> ((type a. a -> a) -> String)
f n =
    \g -> String.fromInt (g n) ++ "|" ++ g "x"


main : String
main =
    f 7 (\x -> x)
