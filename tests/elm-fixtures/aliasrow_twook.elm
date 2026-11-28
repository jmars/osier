module AliasrowTwook exposing (main)

-- STAY-GREEN: one DECLARATION, TWO calls at different row shapes. The body
-- reads the field the alias body names (`n`) and BOTH calls satisfy the
-- witness's equation (each record carries an `l`), so the declaration is sound
-- at both and the fix must keep it green: connecting the tail must not close
-- the row. PRISTINE printed 4 (probe dis1); the fix must print 4 too. (w411
-- kept only dis1's output, not its source; this is the program's shape from
-- handoff-alias-row-sound-plan §0, re-measured on both.)
type alias State marker =
    { marker | n : Int }


f : type rho. State rho -> State rho -> Int
f a b =
    a.n + b.n


main : String
main =
    String.fromInt (f { n = 1, l = 2 } { n = 3, l = 4 })
