module M1Multifield exposing (main)

-- POSITIVE (M1 U2) — TWO SELECTORS, TWO FIELDS, ONE CLOSED ROW.
--
-- The body reads BOTH `first` and `last` of the hole, so the close sees two
-- fields in the row and keeps them in the order the demands inserted them
-- (source order: `first`, then `last`). The reported type is
-- `{ first : String, last : String } -> String`.
--
-- BEFORE (M1 U1): the unit door's `an annotation hole `_` is not closed yet`.
-- AFTER: prints `"ab"`.
--
-- WOULD FAIL: a close that kept only the LAST demanded field (the row unifier
-- would have dropped `first`, and the program would refuse to compile at the
-- call), and a field ORDER that disagrees with the demand order (the reported
-- type is pinned in TestMain, not here).


multi : _ -> String
multi req =
    req.first ++ req.last


main : String
main =
    multi { first = "a", last = "b" }
