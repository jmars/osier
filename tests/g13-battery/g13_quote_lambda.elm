module G13QuoteLambda exposing (main)

type Box rho
    = MkBox : Box { x : Int | rho }


bad : type rho. { rho | y : Int } -> Box rho -> Code (Int -> Int)
bad r b =
    case b of
        MkBox ->
            .[ \n -> r.x + n ].


main : Int
main =
    0
