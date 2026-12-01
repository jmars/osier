module G13PosQuoteAmbient exposing (main)

type Box rho
    = MkBox : Box { x : Int | rho }


q : type rho. { rho | y : Int } -> Box rho -> Code Int
q r b =
    case b of
        MkBox ->
            .[ r.y + 1 ].


main : String
main =
    render (q { x = 0, y = 1 } MkBox)
