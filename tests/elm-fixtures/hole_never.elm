module HoleNever exposing (main)

-- NEGATIVE (HOLESYNTH U2) — AN UNINHABITED TARGET IS REFUSED BY NAME.
--
-- `Never` has no constructors at all, so the candidate table is EMPTY and the
-- refusal says so: `candidates tried: (none)`. That is the diagnostic's other
-- end — `hole_toodeep` lists a candidate that ran out of depth, this one lists
-- nothing because there is nothing to try, and a reader can tell the two apart.
--
-- BEFORE (U1): `err type error at 6:5: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `cannot synthesize a term of type Never after depth 3
-- - candidates tried: (none)`.
--
-- WOULD FAIL: a search that invented a bottom (`Never` has no term — an emitted
-- crash would be the "never a bottom" rule broken), or a diagnostic that
-- printed an empty candidate list as `candidates tried: `.


pick : Never
pick =
    _
