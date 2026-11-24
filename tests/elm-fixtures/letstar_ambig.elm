module LetStarAmbig exposing (main)

-- NEGATIVE, and it is the FEATURE: two modules exposing `andThen`.  The
-- desugar emits a bare name, so this program has no way to say which monad it
-- meant — and rather than silently picking the first row (the pre-existing
-- footgun `Lower.Resolve.checkAmbiguousImports` exists to kill), the compile
-- refuses and names both modules.  The remedy the message gives is to qualify
-- at use sites, which for `let*` means: use the plain `andThen` call for the
-- other monad (see letstar_res.elm for the one-monad-per-module shape).

import Maybe exposing (andThen)
import Result exposing (andThen)


main : Maybe Int
main =
    let* x = Just 1 in
    Just (x + 1)
