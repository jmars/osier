module M1Undetermined exposing (main)

-- NEGATIVE (M1 U2) — NOTHING DETERMINES THE HOLE.
--
-- `f : _ -> String; f x = "s"` never touches `x`, so the hole is still a BARE
-- flexible variable at the clause tail: there is no record to close. The
-- refusal is `CloseUndetermined`, reported at the `_`'s own range (4:5).
--
-- BEFORE (M1 U1): the unit door refused the unit with `an annotation hole `_`
-- is not closed yet (M1 U2)`. AFTER: this named refusal, which a reader can
-- tell apart from the rigid/non-row/shared ones.
--
-- WOULD FAIL: a close that defaulted to an EMPTY closed record (`{}`), which
-- would accept the program and let any caller pass any record.


f : _ -> String
f x =
    "s"


main : String
main =
    f 1
