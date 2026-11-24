module LetStarMixed exposing (main)

-- NEGATIVE: MIXED MONADS.  `map2` here is Maybe's (the only one in scope), and
-- the second operand is a `Result` value, so the checker refuses the
-- unification.  This is the type error the model wants: the desugar has no
-- notion of "which monad", so nothing can be silently coerced.
--
-- `Ok`/`Err` need no import (Result's constructors are in scope by default),
-- which is why this fixture does NOT import Result — importing it would expose
-- a SECOND `andThen`/`map2` and trip the ambiguity check first.

import Maybe exposing (map2)


main : Maybe Int
main =
    let+ x = Just 1 and+ y = Ok 2 in
    x + y
