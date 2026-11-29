module HktNoarity exposing (main)

-- NEGATIVE (A5 U3) — NO CONVERT-TIME ARITY CHECK SNEAKED IN (plan §7 R-c).
--
-- `List` takes ONE type argument and this signature applies it to two; the
-- refusal is the UNIFIER's ordinary message, exactly as it was before A5:
--
--   err type error at 26:1: cannot unify number with List Int Int
--
-- The U2 review's nice-to-have pin (handoff-a5-u2-review, finding 2): R-c is
-- asserted in the door's doc comment but no gate row pinned it, so a future
-- unit that "cleans up" `List Int Int` at CONVERT time (the parked P2
-- tightening) would change this message with zero rows moving. It is a
-- TIGHTENING with row-moving risk precisely because an unsaturated or
-- over-applied `TCon` is legal today (plan §0 P18: `given showList : Show
-- (List)` collects), so it gets its own unit — and this row is the tripwire
-- that makes its first attempt loud.
--
-- WOULD FAIL: a `kindOfAnn`-style arity check wired into `convert` or into a
-- signature validator (the message would become a named kind error), and a
-- "helpful" rewrite of the TCon arm's arity comparison in `unifyGeneral` (the
-- row pins the exact sentence, both type names and the order).


l : List Int Int
l =
    1


main : String
main =
    "no"
