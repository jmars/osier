module StagedTypedOpenGen exposing (emit)

-- L1c — THE NEGATIVE CONTROL for the Var decision: the SAME typed generator,
-- driven by an OPEN program (p3 reads `Var (Label "x") Here`).  Its `Var` arm
-- is a loud trap at stage 1, so the hook must answer an `err` payload instead
-- of writing a residual — the gate row `stagedtypedopen` pins that, which is
-- what makes "the typed route refuses variables" a MEASURED claim rather than a
-- comment.  A future label lift (docs/staging.md, "the Var position") reds this
-- row on purpose: the refusal is the thing that must change together with the
-- trust argument.
--
-- It lives beside the generator rather than in tests/ so the two `emit`s sit
-- next to the code they differ about.

import StagedPrograms exposing (p3)
import StagedTypedGen exposing (compile)
import Staging


-- The hook's stage 1 needs TEXT, so the entry is annotated `String`: this
-- module keeps `Code` unexposed (it must stay the BUILTIN `Code τ` for the
-- typed signatures above), and the alias spelling is not needed here.
emit : String
emit =
    .<module StagedTypedOpenEmit exposing (answer3)

answer3 : Int -> Int
answer3 x = .~ render (compile p3) .
>.
