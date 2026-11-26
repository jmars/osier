module Rank2AliasField exposing (main)

-- NEGATIVE (RANK-2 U2-fix) — THE ALIAS ROUTE INTO A RECORD FIELD, by name.
--
-- `type alias F = (type a. a -> a) -> Int` is LEGAL on its own: the binder is
-- F's own arrow domain. A NAME then hides it from the syntactic position walk,
-- so `type alias R = { g : F }` composes it into a RECORD FIELD — the parked
-- A2b position — and the direct spelling `{ g : (type a. a -> a) -> Int }`
-- aside, no rule named it. MEASURED at U2: this exact program (with
-- `use r = r.g (\x -> x)` and `mk : F`) COMPILED end-to-end and ran natively.
--
-- The fix (`Env.firstBadPolyPosition`) re-runs the position rule on the
-- CONVERTED type AFTER alias expansion, at every scheme boundary: a `TForall`
-- may sit only on the scheme's OWN arrow spine, so the alias body R is refused
-- where the composed polytype first appears. The field is never read here, so
-- the refusal cannot be the unifier's: it is the position rule's name.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- position`.


type alias F =
    (type a. a -> a) -> Int


type alias R =
    { g : F }


mk : F
mk h =
    h 0


use : R -> Int
use r =
    0


main : Int
main =
    use { g = mk }
