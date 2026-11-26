module HoleUnchecked exposing (main)

-- NEGATIVE (HOLESYNTH U1) — THE SURFACE WITHOUT THE SEARCH.
--
-- The bare `_` in expression position now PARSES (it is a `HoleExpr`, the
-- synthesis hole), and the CHECKER refuses it by name until holesynth U2
-- implements the bounded search that fills it from its context. This fixture
-- pins the refusal, not the feature: a checker that answers a fresh flex
-- variable here (U2's arm landed early) would accept the program and this row
-- would go red.
--
-- The row is `elmerr`, so the fixture has to PARSE: a parse-level reject would
-- contain the words by accident and prove nothing about the checker. It also
-- registers NO compile group (the `labelenvget` shape: it owns its compile), so
-- the corpus baseline's artifact set stays at 167 — no pre-existing program
-- spells `_` in expression position, because it was a parse error before this
-- unit.
--
-- Pinned substring: `a hole is not synthesized yet (holesynth U2)`.


main =
    _
