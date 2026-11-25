module StagedMain exposing (main)

-- L1 — THE STAGE-2 PROGRAM of the staged path.  It knows nothing about the
-- DSL: `StagedEmit` arrives as TEXT from StagedGen.emit through the staging
-- dir, is re-parsed and re-typechecked by the hook, and is the only thing this
-- module imports.  If the residual were wrong, this module would not compile.
--
-- The printed line is the oracle's behavioural half: the corpus answers, then
-- the timed workload's sum (`run` called once per k, so the residual is
-- evaluated afresh each time and nothing is folded away).  The open programs
-- take their variables as ordinary parameters — their residual bodies name
-- those variables by their ROW LABELS.
--
-- `benchIters` MUST equal StagedTwin's (the two binaries' lines are compared
-- byte for byte).

import StagedEmit exposing (answer1, answer2, answer3, answer4, answer5, answer6, run)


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
