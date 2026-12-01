module G13RebuildNested exposing (main)

type W env
    = Mk : W { l : { q : Int | s } | rho }


bad : type env. W env -> { env | y : Int }
bad w =
    case w of
        Mk ->
            { l = { q = 1, z = 2 }, y = 3 }


main : Int
main =
    0
