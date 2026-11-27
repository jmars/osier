module StageNsp exposing (main)

import Staging exposing (Code)

-- NEGATIVE 3: a NON-Code splice.  `Staging.splice : Code -> Code` and `Code` is
-- a NOMINAL type with a private constructor, so splicing a NUMBER is an ordinary
-- type error rather than a silent rendering of it — and the message names the
-- module's type (`Staging.Code`), which is what pins the discipline by NAME.
-- (H2 is what will turn this into a `Code τ` check; at this seam the nominal
-- type IS the discipline, and the diagnostic points at the `.~` the user wrote.)

gen : Code
gen =
    .< .~1. >.

main : String
main = gen
