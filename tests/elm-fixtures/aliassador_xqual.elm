module AliassadorXqual exposing (main)

-- A4 PATTERN SEATS — the QUALIFIED spelling, MEASURED: the checker REFUSES it
-- loudly (`unknown name: AliassadorXaux.W`, resolveCtorType -> resolveScheme's
-- non-empty-modName branch finds no cross-module alias-ctor scheme). The
-- review-blocker fear (the checker accepting while the LOWERING missed the
-- token, so the program compiled and then died `non-exhaustive case`) cannot
-- happen: the refusal is fail-closed, and the spellings the checker DOES take
-- (the self-qualified `T.W`, the alias-rewritten token) are resolved by
-- `aliasCtorFields`'s qualified branch — pinned by TestMain's A4 PATSEAT (f).


import AliassadorXaux


peek : AliassadorXaux.W -> Int
peek x =
    case x of
        AliassadorXaux.W v ->
            v


main : String
main =
    String.fromInt (peek { f = 5 })
