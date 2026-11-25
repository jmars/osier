module StagedTypedOracle exposing (main)

-- L1c — THE BYTE-IDENTITY ORACLE: for every program the typed twin covers, the
-- TYPED route's text must equal the RAW route's text, byte for byte.  Both
-- compilers run in this one binary and are compared at RUN time, so a
-- divergence names the program and prints both texts instead of hiding in a
-- pinned file.
--
-- The two routes are independent by construction: the raw one concatenates
-- (`"(" ++ compile x ++ " + " ++ compile y ++ ")"`), the typed one splices
-- `Code τ` fragments into a template whose text pieces are the SOURCE SLICES
-- between holes.  Nothing makes them agree except the generators' shapes, which
-- is what makes a green row evidence.
--
-- `p1`, `p2`, `pb` are the closed programs (no `Var`): the typed route stages
-- no variable, by the decision recorded in StagedTypedGen's module comment.

import StagedGen
import StagedPrograms exposing (p1, p2, pb)
import StagedTypedGen


-- One program's verdict: `p1=ok`, or `p1=DIFF[<typed>][<raw>]` — the two texts,
-- so a red row is its own diagnosis.
verdict : String -> String -> String -> String
verdict name typed raw =
    if typed == raw then
        name ++ "=ok"

    else
        name ++ "=DIFF[" ++ typed ++ "][" ++ raw ++ "]"


main : String
main =
    verdict "p1" (render (StagedTypedGen.compile p1)) (StagedGen.compile p1)
        ++ ":"
        ++ verdict "p2" (render (StagedTypedGen.compile p2)) (StagedGen.compile p2)
        ++ ":"
        ++ verdict "pb" (render (StagedTypedGen.compile pb)) (StagedGen.compile pb)
