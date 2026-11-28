module AliasrowBoguswitness exposing (main)

-- RED-FIRST: a SATISFIABLE body (reads `n`) at an UNSATISFIABLE witness — the
-- record carries no field for the witness's label, and the type-level equation
-- says the row HAS one. PRISTINE: COMPILED, printed 1 (the record was never
-- connected to the witness at all). After the fix the call is refused, which
-- is the inline twin's verdict (probe i4, same message). Must ERR 'cannot
-- determine label a from a row with no fields'.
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
    String.fromInt (read Here { n = 1 })
