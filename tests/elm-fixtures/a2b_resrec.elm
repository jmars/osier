module A2bResRec exposing (main)

-- POSITIVE (A2b U2) — THE RECORD RESULT POSITION (both seats in one program).
--
-- `mk : Int -> { g : (type a. a -> a) }`: after the clause's own arrow is
-- peeled, the expected RESULT is a RECORD containing a binder — not a bare
-- `TForall` — so the result seat dispatches to `checkAgainst` on the body and
-- the FIELD seat checks the literal's field against the skolemised field type.
--
-- The read is `(mk 1).g 2`: the access instantiates the field's polytype, so
-- the same field answers an Int and a String.
--
-- Output: "2|x".


mk : Int -> { g : (type a. a -> a) }
mk n =
    { g = \x -> x }


main : String
main =
    String.fromInt ((mk 1).g 2) ++ "|" ++ (mk 1).g "x"
