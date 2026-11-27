module StageConcat exposing (main)

import Staging exposing (Code)

-- NEGATIVE 5 (U2): `++` on a Code value.  With `Code` a nominal type (U1) the
-- append operator's `String` operands no longer accept staged code, so a raw
-- quote cannot be concatenated as text; composition is `Staging.quote [...]`
-- and the ONE-WAY OBSERVER is `Staging.render`, which is what `main` below
-- would have to use.  The message names `Staging.Code`.

c : Code
c =
    .< x >.

main : String
main =
    "(" ++ c ++ ")"
