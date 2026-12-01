module AliassadorXas exposing (main)

-- A4 PATTERN SEATS — the IMPORT-AS spelling with the DEFINING MODULE ABSENT
-- from the compilation: refused loudly (`unknown name: Y.W`) for the same
-- reason as the qualified spelling — the fixture is compiled alone, so nothing
-- declares `W` for the checker to resolve. The refusal is fail-closed (never a
-- runtime death) and it is the contract this row pins.
--
-- WHAT IT DOES NOT PIN (corrected by the A4 review, MEASURED): with the defining
-- module in the program, `import AliassadorXaux as Y` + pattern `Y.W v` is
-- ACCEPTED and works end to end (interp/native/js all print 5). The
-- `aliassador_xqualrun` row pins the qualified end-to-end spelling; the
-- import-as rewrite is the same `resolveModuleAlias` token in
-- `aliasCtorFields`.


import AliassadorXaux as Y exposing (mk)


peek : Y.W -> Int
peek x =
    case x of
        Y.W v ->
            v


main : String
main =
    String.fromInt (peek mk)
