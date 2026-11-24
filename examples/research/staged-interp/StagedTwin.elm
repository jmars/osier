module StagedTwin exposing (main)

-- L1 — THE GENERIC TWIN: the same static programs, evaluated by the ordinary
-- interpreter (`StagedDsl.eval`) at RUN time.  This is the baseline the staged
-- program must agree with (behaviourally) and must beat (economically): the
-- same line, produced by a tag-dispatching walk over the DSL value instead of
-- by code emitted at compile time.
--
-- `benchIters` MUST equal StagedMain's.

import StagedDsl exposing (eval)
import StagedPrograms exposing (benchProg, p1, p2, p3, p4, p5, pb)


benchIters : Int
benchIters =
    2000


benchSum : Int
benchSum =
    List.foldl (\k acc -> acc + eval benchProg [ k ]) 0 (List.range 1 benchIters)


main : String
main =
    String.fromInt (eval p1 [])
        ++ ":"
        ++ String.fromInt (eval p2 [])
        ++ ":"
        ++ String.fromInt (eval p3 [])
        ++ ":"
        ++ String.fromInt (eval p4 [])
        ++ ":"
        ++ String.fromInt (eval p5 [])
        ++ ":"
        ++ (if eval pb [] then
                "true"

            else
                "false"
           )
        ++ ":"
        ++ String.fromInt benchSum
