module AliassadorPoly exposing (main)

-- A4 PATTERN SEATS — THE POLYTYPE-FIELD TWIN (`type alias W = { f : a -> a }`,
-- no declared generics). Its own seat is `Env.recordAliasCtorScheme` (the A4
-- ALIAS ROWS), which quantifies the private variable AT THE FIELD; the pattern
-- seat is what gives that field a projection at all.
--
-- Before the pattern seat this program was refused `non-exhaustive case:
-- missing _` — the quantification seat had made `mk : W` type-check and the
-- COVERAGE wall was the next thing in the way, which is why the alias
-- spelling had no observable `case` seat. After it, the arm binds `f` (the
-- field's polytype is instantiated per use, as at `.f`) and `f 42` is 42.


type alias W =
    { f : a -> a }


mk : W
mk =
    W (\x -> x)


use : W -> Int
use w =
    case w of
        W f ->
            f 42


main : String
main =
    String.fromInt (use mk)
