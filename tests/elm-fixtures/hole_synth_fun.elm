module HoleSynthFun exposing (main)

-- POSITIVE (HOLESYNTH U2) — A FUNCTION HOLE IS A LAMBDA.
--
-- `main = apply _` puts the hole at `Int -> Int` (apply's argument). The search
-- tries the LAMBDA first: a pattern variable the clause cannot shadow
-- (`holeArg0`) and a body synthesized at the codomain (an Int hole -> `0`), so
-- the term is `\holeArg0 -> 0`. The re-check types the lambda against
-- `Int -> Int` and the ordinary application rule takes it from there.
--
-- BEFORE (U1): `err type error at 28:11: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `apply (\holeArg0 -> 0)` = `0`.
--
-- WOULD FAIL: a search that answered a FUNCTION VALUE from scope (`apply`
-- itself has type `(Int -> Int) -> Int` and does not unify here), one whose
-- lambda body was built at the ARGUMENT type instead of the codomain (also
-- refused by the re-check), or a lambda parameter named after a local (the body
-- would be captured).


apply : (Int -> Int) -> Int
apply f =
    f 3


main : Int
main =
    apply _
