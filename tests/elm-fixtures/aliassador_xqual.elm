module AliassadorXqual exposing (main)

-- A4 PATTERN SEATS — the QUALIFIED spelling with the DEFINING MODULE ABSENT
-- from the compilation. This fixture is compiled ALONE, so `AliassadorXaux`
-- declares nothing the checker can see and the pattern is refused loudly
-- (`unknown name: AliassadorXaux.W`). That is the contract this row pins: a
-- qualified spelling with no definition in the program fails CLOSED, and never
-- compiles into a runtime death.
--
-- WHAT IT DOES NOT PIN (corrected by the A4 review, MEASURED): the checker
-- does NOT refuse qualified alias-ctor patterns in general. With the defining
-- module compiled in the same program (`import AliassadorXaux` + pattern
-- `AliassadorXaux.W v`), `env.ctors` is merged program-wide, the checker
-- accepts it (`Infer.resolveScheme`'s non-empty-`modName` branch finds
-- `AliassadorXaux.W`), and `aliasCtorFields`' qualified branch hits the table —
-- `aliassador_xqualrun` is the end-to-end row that pins THAT (it prints 5, no
-- tag test). An earlier header claimed "no cross-module alias-ctor scheme
-- exists for the checker to find"; that was the wrong mechanism.


import AliassadorXaux


peek : AliassadorXaux.W -> Int
peek x =
    case x of
        AliassadorXaux.W v ->
            v


main : String
main =
    String.fromInt (peek { f = 5 })
