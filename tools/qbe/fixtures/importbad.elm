module ImportBad exposing (main)

-- M4 (goal 2): the LOUD class-misuse fixture.  This Osier module imports
-- Midmath (resolved to Midmath.mid by the reader) and calls its `word -> val`
-- export `doubleIt` with a String — the declared type says Word, so the
-- compile must be REFUSED loudly (an Osier call is checked against the
-- DECLARED types, not just arity).  (The export was `float -> val` until the
-- `-> float` unit made a `float` PARAMETER a J11 reject; see Midmath.mid.)
import Midmath

main =
    Midmath.doubleIt "hello"
