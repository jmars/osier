module M1Unchecked exposing (main)

-- NEGATIVE (M1 U2) — THE HOLE THE CLOSE CANNOT REACH, STILL REFUSED BY NAME.
--
-- THIS FIXTURE MOVED (it is the M1 U1 door row, and U2 narrowed the door). A
-- `_` in a FUNCTION SIGNATURE is now CLOSED at the clause (m1_handler is that
-- positive), so the door no longer refuses it. The positions with NO clause to
-- close at — a type alias's body, a constructor's argument or result, a port's
-- type — are still refused at the unit's door with the same sentence:
--
--     an annotation hole `_` is not closed yet (M1 U2)
--
-- A hole there would put a free variable into an alias body or a constructor
-- scheme that nothing ever rewrites away, so the refusal is the guard behind
-- the rule. The row is `elmerr` and registers NO compile group, so the corpus
-- baseline's artifact set stays at 167.
--
-- WOULD FAIL: a door that admitted every position (the alias's hole would leak
-- into every expansion), and a door that still refused SIGNATURE holes (every
-- `m1_*` positive would go red).


type alias Req =
    { user : _ }


main : String
main =
    "x"
