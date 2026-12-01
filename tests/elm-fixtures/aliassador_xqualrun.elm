module AliassadorXqualrun exposing (main)

-- A4 PATTERN SEATS — the QUALIFIED spelling END TO END, with the DEFINING
-- MODULE IN THE PROGRAM (the A4 review's S2 missing pin: no gate row
-- exercised `aliasCtorFields`' qualified branch, so emptying its token list
-- left every row green).
--
-- Compiled together with `aliassador_xaux.elm` under a PLAIN, NON-EXPOSING
-- import, the pattern `AliassadorXaux.W v` is ACCEPTED by the checker
-- (program-wide `env.ctors`) and the lowering's qualified branch finds the
-- alias table — so the arm binds field `f` with NO tag test. This program
-- prints "5"; before the seat (or with the qualified token dropped from
-- `aliasCtorFields`) it compiles and DIES `non-exhaustive case` rc=1.
--
-- REDS: emptying `aliasCtorFields`' qualified token list, or a lowering that
-- falls back to the ADT tag test for a qualified alias constructor.


import AliassadorXaux


peek : AliassadorXaux.W -> Int
peek x =
    case x of
        AliassadorXaux.W v ->
            v


main : String
main =
    String.fromInt (peek { f = 5 })
