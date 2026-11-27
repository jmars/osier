module StagedTypedOracle exposing (main)

-- L1d U3 — THE BYTE-IDENTITY ORACLE, OVER THE WHOLE FLAGSHIP: for every static
-- program, the TYPED route's text must equal the RAW route's text, byte for
-- byte, ONCE THE BINDER'S LAMBDA IS SPELLED — the typed residual is the raw
-- residual's BODY under `(\name -> …)`, which is exactly what the binder lowers
-- to (the owner's D1: a checked binder cannot live on a raw template's
-- definition LHS, so the typed route's residual is lambda-shaped).
--
-- Both compilers run in this one binary and are compared at RUN time, so a
-- divergence names the program and prints both texts instead of hiding in a
-- pinned file.  The two routes are independent by construction: the raw one
-- concatenates (`"(" ++ compile x ++ " + " ++ compile y ++ ")"`), the typed one
-- splices `Code ctx τ` fragments into a template whose text pieces are the
-- SOURCE SLICES between holes.  Nothing makes them agree except the generators'
-- shapes, which is what makes a green row evidence.
--
-- THE TOKENS: the typed side passes a REFERENCE (`ref (Label "x")` — an ordinary
-- function whose body is the checker's reference rule), the raw side a DUMMY
-- (`codeOfInt 0`) its `Var` arm never reads.  The names in both residuals are
-- the same row labels, which is the point of the row.

import StagedGen
import StagedPrograms exposing (benchProg, p1, p2, p3, p4, p5, pb)
import StagedTypedGen exposing (compile, ref)
import Staging


-- One program's verdict: `p1=ok`, or `p1=DIFF[<typed>][<raw>]` — the two texts,
-- so a red row is its own diagnosis.
verdict : String -> String -> String -> String
verdict name typed raw =
    if typed == raw then
        name ++ "=ok"

    else
        name ++ "=DIFF[" ++ typed ++ "][" ++ raw ++ "]"


-- THE BINDER'S LAMBDA, spelled as stage-1 text: the wrapper the residual binder
-- emits (`(\x -> …)`), so the two routes are compared modulo exactly that.
wrap : String -> String -> String
wrap name body =
    "(\\" ++ name ++ " -> " ++ body ++ ")"


main : String
main =
    verdict "p1" (render (compile p1)) (Staging.render (StagedGen.compile p1))
        ++ ":"
        ++ verdict "p2" (render (compile p2)) (Staging.render (StagedGen.compile p2))
        ++ ":"
        ++ verdict "pb" (render (compile pb)) (Staging.render (StagedGen.compile pb))
        ++ ":"
        ++ verdict "p3"
            (render (.[ .\( Label "x" ) -> .~(compile (p3 (ref (Label "x")))). ].))
            (wrap "x" (Staging.render (StagedGen.compile (p3 (codeOfInt 0)))))
        ++ ":"
        ++ verdict "p4"
            (render (.[ .\( Label "x" ) -> .~(compile (p4 (ref (Label "x")))). ].))
            (wrap "x" (Staging.render (StagedGen.compile (p4 (codeOfInt 0)))))
        ++ ":"
        ++ verdict "p5"
            (render (.[ .\( Label "x" ) -> .~( .[ .\( Label "y" ) -> .~(compile (p5 (ref (Label "x")) (ref (Label "y")))). ]. ). ].))
            (wrap "x" (wrap "y" (Staging.render (StagedGen.compile (p5 (codeOfInt 0) (codeOfInt 0))))))
        ++ ":"
        ++ verdict "bench"
            (render (.[ .\( Label "x" ) -> .~(compile (benchProg (ref (Label "x")))). ].))
            (wrap "x" (Staging.render (StagedGen.compile (benchProg (codeOfInt 0)))))
