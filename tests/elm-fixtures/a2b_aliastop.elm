module A2bAliasTop exposing (main)

-- NEGATIVE (A2b U1) — THE TOP OF AN ALIAS BODY IS STILL REFUSED, BY NAME.
--
-- An alias body is a TYPE, not a scheme: `type alias P = (type a. a -> a)`
-- would name a polytype as a type synonym, which is the top-of-scheme position
-- the rule refuses (a binder there IS one of A2b's three new positions only
-- when it sits inside a scheme — an argument, an arrow's result, or a field).
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- or result position, a record field, or a let annotation`.


type alias P =
    (type a. a -> a)


main : Int
main =
    0
