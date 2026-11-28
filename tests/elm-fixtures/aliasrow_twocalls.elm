module AliasrowTwocalls exposing (main)

-- RED-FIRST: one DECLARATION, TWO calls at different row shapes. The body
-- reads the field the alias body names (`n`), so the declaration is sound at
-- the first call `{ n = 1, l = 2 }` — where the witness's label commits to the
-- abstract tail — but the SECOND call's row has no field for that label, so
-- the type-level equation is unsatisfiable and the fix refuses the call. The
-- PRISTINE compiler COMPILED it and printed 4 (dis1), i.e. it never connected
-- the row to the witness. Must ERR 'missing field l' — the same message as the
-- INLINE twin aliasrow_inline_twin (probe dis3), which is the invariant.
--
-- (w411 kept only dis1's OUTPUT, not its source; this is the program's shape
-- from handoff-alias-row-sound-plan §0, re-measured on both compilers.)
type alias State marker =
    { marker | n : Int }


f : type rho. State rho -> State rho -> Int
f a b =
    a.n + b.n


main : String
main =
    String.fromInt (f { n = 1, l = 2 } { n = 3 })
