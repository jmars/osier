module AliassadorCase exposing (main)

-- A4 PATTERN SEATS (the record-ALIAS constructor's `case` arm).
--
-- This fixture was RED before the seat, twice over: `Type/Exhaustive.elm`
-- dropped a `PCon` arm over a record column, so even this fully CONCRETE alias
-- was refused `type error at 15:5: non-exhaustive case: missing _`; and the
-- lowered pattern test (`MVector` + `MTagEq` on payload word 0) can never match
-- a record value, whose runtime representation is an assoc chain with no tag.
--
-- What the seat does: an alias constructor carries no tag, so its pattern is
-- the alias's own FIELD LIST, read by name and matched with NO test — every
-- value of the alias's type matches it, exactly like `{ f }`. The scrutinee
-- here is a plain record LITERAL, not `C 7`, because the two spellings are the
-- same value: `type alias C = { f : Int }` makes `C` a constructor for the
-- record, so `{ f = 7 }` must match `C v` and bind `v = 7`.


type alias C =
    { f : Int }


peek : C -> Int
peek c =
    case c of
        C v ->
            v


main : String
main =
    String.fromInt (peek { f = 7 })
