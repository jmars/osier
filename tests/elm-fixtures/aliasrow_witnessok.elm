module AliasrowWitnessok exposing (main)

-- STAY-GREEN: the same witness and the same k-call as aliasrow_readl, but the
-- body reads the field the ALIAS BODY names (`n`), which is sound: the
-- witness's label commits to `k` at the call and `n` is read from the row the
-- type spells. Must print 1.
type alias State marker =
    { marker | n : Int }


type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


read : type l t rho. Has l t rho -> State rho -> Int
read w rec =
    case w of
        Here ->
            rec.n

        There rest ->
            read rest rec


main : String
main =
    String.fromInt (read Here { n = 1, k = 7 })
