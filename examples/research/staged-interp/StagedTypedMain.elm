module StagedTypedMain exposing (main)

-- L1d U3 — THE STAGE-2 PROGRAM of the TYPED path, the twin of StagedMain.  It
-- knows nothing about the DSL: `StagedTypedEmit` arrives as TEXT from
-- StagedTypedGen.emit through the staging dir, is re-parsed and re-typechecked
-- by the hook, and is the only thing this module imports.  A wrong typed
-- residual would not compile here.
--
-- The printed line is the oracle's behavioural half over the WHOLE flagship —
-- every program, both indices, the two-variable row story and the 511-node
-- workload — in StagedMain's format and order, so the two routes' lines are the
-- same bytes.  `stagedtyped` pins the raw route's full line here, which is what
-- makes "the typed route covers the flagship" a measured claim rather than a
-- claim about the three closed programs it used to cover.
--
-- The open programs' residual bodies are LAMBDAS (`answer3 = (\x -> (x + 3))`),
-- so the calls below pass the arguments exactly as StagedMain does.
--
-- `benchIters` MUST equal StagedMain's and StagedTwin's (the three binaries'
-- lines are compared byte for byte).

import StagedTypedEmit exposing (answer1, answer2, answer3, answer4, answer5, answer6, run)


benchIters : Int
benchIters =
    2000


benchSum : Int
benchSum =
    List.foldl (\k acc -> acc + run k) 0 (List.range 1 benchIters)


main : String
main =
    String.fromInt answer1
        ++ ":"
        ++ String.fromInt answer2
        ++ ":"
        ++ String.fromInt (answer3 4)
        ++ ":"
        ++ String.fromInt (answer4 4)
        ++ ":"
        ++ String.fromInt (answer5 4 5)
        ++ ":"
        ++ (if answer6 then
                "true"

            else
                "false"
           )
        ++ ":"
        ++ String.fromInt benchSum
