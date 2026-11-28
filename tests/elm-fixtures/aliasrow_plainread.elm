module AliasrowPlainread exposing (main)

-- RED-FIRST: the same hole with a PLAIN signature (no `type rho.` binder).
-- PRISTINE: COMPILED, native HALT rc=1. After the fix the HM rule refuses it
-- (`annotation is too general`) — there is no inline twin to compare against
-- because a plain signature has no binder to keep the tail abstract. Must ERR
-- 'annotation is too general'.
type alias State marker =
    { marker | n : Int }


f : State rho -> Int
f rec =
    rec.l


main : String
main =
    String.fromInt (f { n = 3 })
