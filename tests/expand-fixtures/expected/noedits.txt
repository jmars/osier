module Noedits exposing (main)

-- THE NO-EDITS ROW: a module with no Osier-only syntax must come back BYTE
-- IDENTICAL, and the shapes that LOOK like a construct must not be touched.
-- This is what keeps the expansion a no-op on today's `src/` (the landing-time
-- check's premise) and what pins the identification rule: a real `andThen`,
-- `map2` or `Staging.quote` call is recognised by the SOURCE at its range
-- start, which spells the call's own head, never `let*` / `let+` / `.<`.

import Staging


main : Maybe Int
main =
    let
        realAndThen =
            andThen (\x -> x) (Just 1)

        realMap2 =
            map2 (\a b -> a + b) (Just 1) (Just 2)

        realQuote =
            Staging.quote [ Staging.text "x", Staging.splice "y" ]

        plainLet =
            let
                x =
                    1
            in
            x

        literalText =
            "a let* b let+ c .< d >. e"

        commentText =
            1
    in
    realAndThen
