module G13PosSpliceLabelvar exposing (main)

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


g : type env l. Label l -> Has l Int env -> Code env Int
g lbl w =
    case w of
        Here _ ->
            .[ .~lbl. ].


bad : type env l. Label l -> Has l Int env -> Code env Int
bad lbl w =
    case w of
        Here _ ->
            .[ .~(g lbl w). ].


main : Int
main =
    0
