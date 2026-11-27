module A2bFieldUpdate exposing (main)

-- POSITIVE (A2b U2) — THE UPDATE SEAT (`{ r | g = v }`).
--
-- The base's field is a nested binder (`r : { g : (type a. a -> a) }`), so the
-- new value is CHECKED against the SKOLEMISED field type instead of being
-- inferred and unified with the field's `TForall` — the same five steps as the
-- literal seat (`checkFieldAgainst`), with the record type as the escape
-- surface.
--
-- MEASURED BEFORE this seat landed: `err type error at 13:19: a polymorphic
-- type may not be unified — annotate the argument (a -> a vs (type a. a -> a))`
-- (the setter's inferred `b -> b` met the field's `TForall` in `inferSetter`).
--
-- Output: "1|x".


mk : { g : (type a. a -> a) }
mk =
    { g = \x -> x }


upd : { g : (type a. a -> a) } -> String
upd r =
    let
        r2 =
            { r | g = \x -> x }
    in
    String.fromInt (r2.g 1) ++ "|" ++ r2.g "x"


main : String
main =
    upd mk
