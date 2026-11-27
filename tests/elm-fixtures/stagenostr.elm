module StageNoStr exposing (main)

import Staging exposing (Code)

-- NEGATIVE 4 (U2): a RAW QUOTE that splices a String LITERAL.  The desugar is
-- `Staging.splice "foo"`, and `Staging.splice : Code -> Code` with `Code` a
-- NOMINAL type whose constructor is private (U1), so this is an ordinary type
-- error rather than a silent rendering — the message names the module's type,
-- which is what pins the no-strings rule by NAME.  `Staging.text` is the only
-- String -> Code door, so the fix a user reads off the diagnostic is
-- `.~ Staging.text "foo" .`.
--
-- (`main = gen` is the stagensp shape: the row is about the `.~` refusal, which
-- the checker reports before it ever looks at `main`.)

gen : Code
gen =
    .< .~ "foo" . >.

main : String
main =
    gen
