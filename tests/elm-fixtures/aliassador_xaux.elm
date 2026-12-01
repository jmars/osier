module AliassadorXaux exposing (W, mk)

-- A4 PATTERN SEATS — the IMPORTED side of the alias-constructor pattern. The
-- alias's field list is not in the importing module's own declarations, so the
-- pattern compiler's table is merged over EVERY unit (`Mid.Module.aliasCtorTable`);
-- without that merge this spelling would fall back to the tag test and die at
-- runtime (the base build refused it as `non-exhaustive case: missing _`).


type alias W =
    { f : Int }


mk : W
mk =
    { f = 5 }
