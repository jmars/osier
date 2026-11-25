module StagedTypedMain exposing (main)

-- L1c — THE STAGE-2 PROGRAM of the TYPED path, the twin of StagedMain.  It
-- knows nothing about the DSL: `StagedTypedEmit` arrives as TEXT from
-- StagedTypedGen.emit through the staging dir, is re-parsed and re-typechecked
-- by the hook, and is the only thing this module imports.  A wrong typed
-- residual would not compile here.
--
-- The printed line is the oracle's behavioural half for the programs the typed
-- route covers (p1, p2, pb) — the same three fields StagedMain prints first, in
-- the same order and format, so the two rows' values can be compared by eye and
-- the typed route's answers are the raw route's answers.

import StagedTypedEmit exposing (answer1, answer2, answer6)


main : String
main =
    String.fromInt answer1
        ++ ":"
        ++ String.fromInt answer2
        ++ ":"
        ++ (if answer6 then
                "true"

            else
                "false"
           )
