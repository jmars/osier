module AliassadorXas exposing (main)

-- A4 PATTERN SEATS — the IMPORT-AS spelling, MEASURED: refused loudly
-- (`unknown name: Y.W`) for the same reason as the qualified spelling —
-- no cross-module alias-ctor scheme exists for the checker to find, so the
-- compiles-then-dies hole cannot occur; the refusal is the pinned contract.


import AliassadorXaux as Y exposing (mk)


peek : Y.W -> Int
peek x =
    case x of
        Y.W v ->
            v


main : String
main =
    String.fromInt (peek mk)
