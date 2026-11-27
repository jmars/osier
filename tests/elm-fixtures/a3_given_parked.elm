module A3GivenParked exposing (main)

-- NEGATIVE (A3 U1) — THE IMPLICIT PARAMETER'S PARKED SEAT, by name.
--
-- `(given Decode a)` is the modular-implicits marker (A3): the constraint a use
-- site would resolve against the instance table. The parser (U1) accepts the
-- prefix in every parenthesized type — it is the rank-2 `Bound`'s twin, and it
-- is parsed as an OPTIONAL prefix of the parens arm so an ordinary `(List Int)`
-- is untouched. The CHECKER is what refuses the positions it does not
-- implement, at the unit's door, before any inference (`Env.firstGiven`).
--
-- This fixture spells the PARKED seat: the constraint sits inside a nested
-- `type a.` binder, i.e. under a SKOLEM. Resolving an instance against a
-- skolemised variable is a rule of its own, not a smaller version of U2's
-- table — so it is refused with its own name (parked with A2b) and it must
-- STAY refused when U2 lands, which is why this is the gate's row and not a
-- TestMain row. The unresolved-constraint refusal
-- (`a `given` constraint is not resolved yet (A3 U2: the instance table)`) is
-- the U1 placeholder for the work U2 does, and it is pinned in TestMain's
-- `a3GivenRows` instead: it is the row that MOVES.
--
-- Pinned substring: `a `given` constraint inside a polymorphic `type` binder is
-- parked (A2b)`.


use : (type a. (given Decode a) -> a -> a) -> Int
use g =
    0


main : Int
main =
    0
