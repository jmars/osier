module HktFlip exposing (main)

-- POSITIVE (A5 U2) — A CONSTRUCTOR VARIABLE APPLIED TO A CONSTRUCTOR-VARIABLE
-- APPLICATION.
--
-- `type Flip f g = F (f (g Int))`: f is applied to `(g Int)`, a SATURATED
-- application whose type is a VALUE type, so f's domain is `KType` and v1's
-- domain rule — which refuses `f g a`, a BARE constructor variable as an
-- argument — admits this shape. That is the whole difference between the legal
-- `f (g Int)` and the refused `f g a`.
--
-- `Flip List Maybe` resolves BOTH heads at once: rule (ii) binds `f := List`,
-- then (recursively, on the argument) `g := Maybe`.
--
-- Output: "1".


type Flip f g
    = F (f (g Int))


v : Flip List Maybe
v =
    F [ Just 3 ]


main : String
main =
    case v of
        F xs ->
            String.fromInt (List.length xs)
