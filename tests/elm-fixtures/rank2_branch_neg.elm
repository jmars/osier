module Rank2BranchNeg exposing (main)

-- NEGATIVE (RANK-2 U2) — THE STAYS-RED ROW: a rank-2 argument selecting a
-- record field, at a call made INSIDE a GADT branch.
--
-- The skolem is a FRESH id created at the argument check, so the enclosing
-- `Here` branch's equations say nothing about it: `Unify.dischargeRow` looks up
-- equations on the TARGET variable the failure names, finds none, and the
-- selection is refused by the row unifier's own words. That is the SOUND
-- answer, not a limitation: the callee may instantiate `a` at a record type
-- that has no `x` field, so accepting this would let the program read a field
-- that need not exist.
--
-- A checker that let the branch's refinement reach the skolem (discharging
-- `{x:Int|_}` from the `Here` witness) accepts this and the native binary reads
-- past the record. Pinned substring:
-- `is rigid (from the signature) and cannot be unified with {x:a| b}`.


type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


use : (type a. a -> Int) -> Int
use g =
    g 1


main : Int
main =
    case Here (Label "x") of
        Here _ ->
            use (\s -> s.x)
