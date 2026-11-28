module AliasrowTailread exposing (main)

-- RED-FIRST (U1, ledger #861/#865): the hole with NO witness at all. ONE
-- alias occurrence, a `type rho.` binder, and a body that reads a field the
-- alias body does not spell. The PRISTINE compiler COMPILED this and the
-- binary HALTED (native rc=1, `qbe-rt: halt (a Mid prim reached its halt
-- arm)`); after the fix the declaration is refused, which is the inline
-- spelling's verdict (probe i1, same message). Must ERR 'is rigid'.
type alias State marker =
    { marker | n : Int }


f : type rho. State rho -> Int
f rec =
    rec.l


main : String
main =
    String.fromInt (f { n = 3 })
