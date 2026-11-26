module HoleSynthRecord exposing (main)

-- POSITIVE (HOLESYNTH U2) — A RECORD HOLE BOTTOMS OUT IN THE ATOM DEFAULTS.
--
-- `point : { name : String, age : Int }; point = _` — the search builds the
-- record LITERAL the target names, one field per row field, each a recursive
-- hole at depth-1. Both fields are ATOM types, so they take the owner's D1
-- default literals (`""`, `0`): without D1 the search could not bottom out and
-- this positive would refuse.
--
-- BEFORE (U1): `err type error at 21:5: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `{ name = "", age = 0 }`, printed `"|0"`.
--
-- WOULD FAIL: a search that defaulted atoms to something else (the run's second
-- half), one that dropped a field (the re-check refuses a closed record with
-- the field missing), or one that invented a field the target does not have.


point : { name : String, age : Int }
point =
    _


main : String
main =
    point.name ++ "|" ++ String.fromInt point.age
