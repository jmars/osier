module RefuseAlias exposing (main)

-- NEGATIVE (A2b U4) — A MODULE SIGNATURE IS A RECORD, NOT A BARE POLYTYPE.
--
-- `type alias M = (type a. a -> a)` would name a polytype as a type synonym.
-- The top of an alias body is still refused BY NAME: a module's signature must
-- spell its fields (`Records.elm`), so each binder sits in a legal position —
-- a record field — rather than at the top of a type.
--
-- Pinned: `a `type` binder is allowed only in a function's argument or result
-- position, a record field, or a let annotation`.


type alias M =
    (type a. a -> a)


main : Int
main =
    0
