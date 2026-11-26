module M1TwoHole exposing (main)

-- NEGATIVE (M1 U2) — TWO HOLES THAT SHARE A ROW.
--
-- `pair : _ -> _` with the body `a` makes the result hole's variable BE the
-- argument hole's variable, so the two holes share one row. Holes close
-- independently and in source order, so closing the first would silently pick
-- a shape for both: `CloseShared`, at the FIRST hole's range (4:8).
--
-- BEFORE (M1 U1): the unit door's refusal. AFTER: this named refusal.
--
-- WOULD FAIL: a close that closed each hole over whatever it saw (the first
-- would close to an EMPTY record because the second was still a bare
-- variable), and one that keyed the two `_` by name so they were ONE variable
-- from the start (TestMain's convert row pins that they are two).


pair : _ -> _
pair a =
    a


main : String
main =
    pair "x"
