module G13RebuildDupSwap exposing (main)

type HDup rho
    = HNil : HDup {}
    | HDupCons : Int -> String -> HDup rho -> HDup { x : Int, x : String | rho }


bad : type rho. HDup rho -> HDup rho
bad xs =
    case xs of
        HDupCons i s rest ->
            HDupCons s i rest

        HNil ->
            xs


main : Int
main =
    0
