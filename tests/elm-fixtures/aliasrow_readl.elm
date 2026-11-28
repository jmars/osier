module AliasrowReadl exposing (main)

-- RED-FIRST (the FSM example's `read`): the body reads the LITERAL field `l`,
-- which the witness's abstract label does NOT name — so as a FUNCTION the
-- declaration is unsound, whatever record it is called at. The PRISTINE
-- compiler COMPILED it and `... { n = 1, l = 7 }` printed 7; with the extra
-- field named `k` instead (probe k1) the same declaration still compiled and
-- HALTED natively. Must ERR 'is rigid'.
type alias State marker =
    { marker | n : Int }


type Has l t rho
    = Here : Has l t { l : t | rho }
    | There : Has l t rho -> Has l t { k : s | rho }


read : type l t rho. Has l t rho -> State rho -> t
read w rec =
    case w of
        Here ->
            rec.l

        There rest ->
            read rest rec


main : String
main =
    String.fromInt (read Here { n = 1, l = 7 })
