module M1Unchecked exposing (main)

-- NEGATIVE (M1 U1) — THE ANNOTATION HOLE'S SURFACE WITHOUT THE CLOSE.
--
-- The bare `_` in a TYPE ANNOTATION now PARSES (it is a `HoleType`), and the
-- CHECKER refuses it by name until M1 U2 closes the hole over the body's
-- demands. This fixture pins the refusal, not the feature: a checker that
-- allocated the fresh variable and went on (U2's arm landed early) would accept
-- the program — `handle`'s selector prevents nothing here, it is the DEMAND the
-- close will use — and this row would go red.
--
-- The row is `elmerr`, so the fixture has to PARSE: a parse-level reject would
-- contain the words by accident and prove nothing about the checker. It also
-- registers NO compile group (the `labelenvget` shape: it owns its compile), so
-- the corpus baseline's artifact set stays at 167 — no pre-existing program
-- spells `_` in an annotation, because it was a parse error before this unit.
--
-- Pinned substring: `an annotation hole `_` is not closed yet (M1 U2)`.


handle : _ -> String
handle req =
    req.user


main : String
main =
    handle { user = "x" }
