module A2bFieldAlias exposing (main)

-- POSITIVE (A2b U2) — THE ALIAS-COMPOSED FIELD, at the field's TOP.
--
-- `type alias R = { g : (type a. a -> a) }` composes the binder into a record
-- field BY NAME: the syntactic walk cannot see through the alias, and only the
-- converted walk (`Env.firstBadPolyPosition`, whose `expandAliases` resolves the
-- name) can. A2b U1 legalized the field position there; this row pins the CHECK
-- through the alias — the clause's expected type is the alias, the field zonks
-- to `TForall`, and the literal's `\x -> x` is checked against its skolemised
-- body.
--
-- A BARE `type alias G = (type a. a -> a)` is still refused (the top of a
-- scheme is not a position — `a2b_aliastop`); the alias body here is a RECORD
-- whose field is legal.
--
-- Output: "1|x".


type alias R =
    { g : (type a. a -> a) }


mk : R
mk =
    { g = \x -> x }


main : String
main =
    String.fromInt (mk.g 1) ++ "|" ++ mk.g "x"
