module G13QuoteRefined exposing (main)

type Box rho
    = MkBox : Box { x : Int | rho }


bad : type rho. { rho | y : Int } -> Box rho -> Code Int
bad r b =
    case b of
        MkBox ->
            .[ r.x ].


main : Int
main =
    0
