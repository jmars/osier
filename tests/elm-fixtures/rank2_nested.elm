module Rank2Nested exposing (main)

-- RANK-2 U2 (A2) — THE NESTED ARGUMENT POSITION.
--
-- `apply`'s domain CONTAINS a nested binder instead of being one:
-- `((type a. a -> a) -> Int)`. Inference cannot produce that type (rank-2 types
-- are never inferable), so the argument must be CHECKED against it: the
-- lambda's own pattern `g` is unified with the polytype BEFORE its body is
-- inferred (`containsForall` routes it to `checkAgainst`), and only then is
-- `g "hi"` a use-site instantiation.
--
-- Without the checking mode the body infers first, `g` is `String -> String` by
-- the time the polytype meets it, and the refusal is the unifier's
-- `a polymorphic type may not be unified` — MEASURED on this fixture before the
-- `ParenthesizedExpression` unwrap landed in `checkAgainst`, which is why the
-- spelling `(\g -> ...)` (a lambda in an argument position is always
-- parenthesized) is part of what this row pins.
--
-- `apply f = f (\x -> x)` is the INNER check: `(\x -> x)` is checked against
-- the bare `(type a. a -> a)` domain inside the callee's own body.
--
-- Value: `String.length (g "hi")` = 2.


apply : ((type a. a -> a) -> Int) -> Int
apply f =
    f (\x -> x)


main : Int
main =
    apply (\g -> String.length (g "hi"))
