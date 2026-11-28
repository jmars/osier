module AliasrowKnown exposing (main)

-- STAY-GREEN: reads only the field the alias body names; the tail stays
-- free. The `{ n = 4, l = 7 }` call proves the tail is still an open row (the
-- fix CONNECTS it, it does not close it). Must print 7.
type alias State marker =
    { marker | n : Int }


f : type rho. State rho -> Int
f rec =
    rec.n


main : String
main =
    String.fromInt (f { n = 3 } + f { n = 4, l = 7 })
