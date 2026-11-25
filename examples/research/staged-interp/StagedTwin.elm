module StagedTwin exposing (main)

-- L1 — THE GENERIC TWIN: the same static programs, evaluated by the ordinary
-- interpreter (`StagedDsl.eval`) at RUN time.  This is the baseline the staged
-- program must agree with (behaviourally) and must beat (economically): the
-- same line, produced by a tag-dispatching walk over the DSL value instead of
-- by code emitted at compile time.
--
-- The twin's run-time environment is a NAME→Int association list, keyed by the
-- label's own name (`labelName` at run time): the same names the residual text
-- carries, so the two paths are looking up the same variables by the same
-- words — not one by name and the other by position.
--
-- `benchIters` MUST equal StagedMain's.

import StagedDsl exposing (Binding, eval)
import StagedPrograms exposing (benchProg, p1, p2, p3, p4, p5, pb)


benchIters : Int
benchIters =
    2000


bindX : Int -> List Binding
bindX x =
    [ { name = "x", value = x } ]


benchSum : Int
benchSum =
    List.foldl (\k acc -> acc + eval benchProg (bindX k)) 0 (List.range 1 benchIters)


main : String
main =
    String.fromInt (eval p1 [])
        ++ ":"
        ++ String.fromInt (eval p2 [])
        ++ ":"
        ++ String.fromInt (eval p3 (bindX 4))
        ++ ":"
        ++ String.fromInt (eval p4 (bindX 4))
        ++ ":"
        ++ String.fromInt (eval p5 [ { name = "x", value = 4 }, { name = "y", value = 5 } ])
        ++ ":"
        ++ (if eval pb [] then
                "true"

            else
                "false"
           )
        ++ ":"
        ++ String.fromInt benchSum
