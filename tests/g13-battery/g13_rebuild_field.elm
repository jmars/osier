module G13RebuildField exposing (main)

type W l env
    = Mk : Label l -> W { l : a | rho }


bad : type env l. W l env -> { env | z : Int }
bad w =
    case w of
        Mk _ ->
            { l = 1, z = 2 }


main : Int
main =
    0
