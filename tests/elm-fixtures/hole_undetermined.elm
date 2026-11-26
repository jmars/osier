module HoleUndetermined exposing (main)

-- NEGATIVE (HOLESYNTH U2) — A HOLE NOTHING CONSTRAINS IS REFUSED BY NAME.
--
-- `main = _` has NO signature, so the clause's result type is the fresh
-- monomorphic variable `seedTop` gave the unsignatured definition; the hole's
-- variable unifies with it and stays FLEXIBLE. There is no type to synthesize
-- at, and v1 does NOT guess one (a default choice here would be a silent
-- semantic decision the programmer never wrote down): the refusal names the
-- cause instead.
--
-- BEFORE (U1): the same source was refused `a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `cannot synthesize a term for a hole whose type is
-- not determined by its context`, at the hole's own range.
--
-- WOULD FAIL: a checker that answered a default type (accepts the program), one
-- that searched at the RAW variable and picked something (accepts), or one that
-- reported the clause's range instead of the hole's.


main =
    _
