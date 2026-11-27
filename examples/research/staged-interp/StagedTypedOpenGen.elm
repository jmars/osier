module StagedTypedOpenGen exposing (emit)

-- L1d U3 — THE NEGATIVE CONTROL: the SAME typed generator, driven by an OPEN
-- program (p3 reads `Var (Label "x") tok Here`) with NO BINDER.  The token
-- makes the fragment `Code { x : Int } Int` — OPEN code — and `render` takes
-- `Code {} a`, so stage 1 must answer the CHECKER'S refusal BY NAME instead of
-- writing a residual; `stagedtypedopen` pins that, which is what makes "a token
-- reaches the residual only inside a binder naming its label" a MEASURED claim
-- rather than a comment.  A future lift that let open code out would red this
-- row on purpose.
--
-- It lives beside the generator rather than in tests/ so the two `emit`s sit
-- next to the code they differ about.

import StagedPrograms exposing (p3)
import StagedTypedGen exposing (compile, ref)
import Staging


-- The hook's stage 1 needs TEXT, so the entry is annotated `String`: this
-- module keeps `Code` unexposed (it must stay the BUILTIN `Code ctx τ` for the
-- typed signatures above), and the alias spelling is not needed here.
emit : String
emit =
    Staging.render (.<module StagedTypedOpenEmit exposing (answer3)

answer3 : Int -> Int
answer3 = .~ Staging.text (render (compile (p3 (ref (Label "x"))))) .
>.)
