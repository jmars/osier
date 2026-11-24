module LetStarNobind exposing (main)

-- NEGATIVE: `let*` with NO `andThen` in scope.  The desugar emits an ordinary
-- unqualified reference, so the failure is the checker's own `unknown name:
-- andThen` — positioned at the `let*` KEYWORD (the synthesized name's range),
-- which is what makes the message point at the construct the user wrote
-- instead of at an invented name they cannot see.

main : Maybe Int
main =
    let* x = Just 1 in
    Just (x + 1)
