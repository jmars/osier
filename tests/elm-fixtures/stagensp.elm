module StageNsp exposing (main)

import Staging exposing (Code)

-- NEGATIVE 3: a NON-Code splice.  `Staging.splice : Code -> Code` and
-- `Code = String` at v1, so splicing a NUMBER is an ordinary type error rather
-- than a silent rendering of it.  (H2 is what will turn this into a `Code τ`
-- check; at this seam the alias IS the discipline, and the diagnostic points at
-- the `.~` the user wrote.)

gen : Code
gen =
    .< .~1. >.

main : String
main = gen
