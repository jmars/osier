module AliassadorXmod exposing (main)

-- A4 PATTERN SEATS — the CROSS-MODULE alias-constructor pattern: `W` is
-- `AliassadorXaux`'s record alias, cased in this module. Compiled together
-- with aliassador_xaux.elm (a `run2` row).

import AliassadorXaux exposing (W, mk)


peek : W -> Int
peek x =
    case x of
        W v ->
            v


main : String
main =
    String.fromInt (peek mk)
