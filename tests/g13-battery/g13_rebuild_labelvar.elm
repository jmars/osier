module G13RebuildLabelvar exposing (main)

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


bad : type env l. Label l -> Has l Int env -> { env | y : Int }
bad lbl h =
    case h of
        Here _ ->
            { x = 1, y = 2 }


main : Int
main =
    0
