module G13RebuildForeign exposing (main)

type Has l t env
    = Here : Has l t { l : t | rho }


bad : type env l. Has l Int env -> { env | y : Int }
bad h =
    case h of
        Here ->
            { l = 1, z = 2 }


main : Int
main =
    0
