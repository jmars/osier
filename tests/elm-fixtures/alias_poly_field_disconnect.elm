module AliasPolyFieldDisconnect exposing (main)

-- RED-FIRST (A4 U0, Finding A — an UNSOUND ACCEPT on the pristine compiler):
-- a type alias whose GENERIC has its FIRST use inside a nested `type` binder
-- expanded DISCONNECTED from its arguments. `convert`'s `TA.Bound` arm restored
-- the whole name map afterwards, so `s`, `t`, `a`, `b` never reached
-- `buildAlias`'s `genericVars`; the expansion's substitution was EMPTY
-- (`EXPAND-ALIAS: "…genericVars=[] … substKeys=[]"`) and the alias's declared
-- arrows were unrelated to its record's field types. The pristine compiler
-- COMPILED this file (MEASURED, rc 0); the same alias with the binder removed
-- (`type alias C s t a b = { run : (a -> Id a2) -> s -> Id t }`, probe Police2)
-- is refused `annotation is too general`, so the binder was the whole difference.
--
-- The native twin (probe Police4, the SAME declarations with `c` added and a
-- String argument) COMPILED and its binary PRINTED
-- `"a string where an Int is declared"` — a String flowed through a declared
-- Int at native speed. Must ERR 'annotation is too general'.
type Id a
    = Id a


type alias C s t a b =
    { run : (type x. (a -> Id x) -> s -> Id t) }


bad3 : C s t a b -> s -> a
bad3 c x =
    case c.run (\y -> Id y) x of
        Id p ->
            p


main : Int
main =
    0
