module AliassadorNest exposing (main)

-- A4 PATTERN SEATS — THE LOUD WALL. An alias constructor's arm can BIND its
-- fields, but it cannot NEST a refutable pattern in one: `C (Just v)` would
-- need a second test on the field's value, and the pattern path a field bind
-- carries (`VField`) has no continuation — the record-pattern seat (`{ f }`)
-- cannot express a nested pattern either.
--
-- The refusal is a NAMED sentence from the PATTERN COMPILER (this is a
-- lowering judgment, not a type judgment: the checker accepts the program, and
-- `Type/Exhaustive` reports it exhaustive, correctly — the arm does match
-- every `C`). Before the seat the same program was refused `non-exhaustive
-- case: missing _`, which named the wrong wall.
--
-- REDS: emitting the arm anyway (a nested test that cannot be written), or
-- reporting it exhaustive and writing no test (the field silently unread).


type alias C =
    { f : Maybe Int }


peek : C -> Int
peek c =
    case c of
        C (Just v) ->
            v

        _ ->
            0


main : String
main =
    String.fromInt (peek { f = Just 4 })
