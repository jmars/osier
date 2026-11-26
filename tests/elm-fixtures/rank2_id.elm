module Rank2Id exposing (main)

-- RANK-2 U2 (A2) — THE FLAGSHIP ACCEPT: ONE parameter used at TWO types.
--
-- `use` takes a rank-2 argument — `(type a. a -> a)`, the nested `type` binder
-- U1's parser admits and this unit's checker now CONVERTS into a `TForall`.
-- The body calls `g` at Int and at String; each call is an INSTANTIATION of the
-- binder with FRESH flexible variables (`applyPolyArgs`'s head arm), which is
-- what makes the pair legal instead of P5's rank-1 wall
-- (`cannot unify Int with String`, the version of this program WITHOUT the
-- nested binder). Sharing one instantiation across the two calls — the
-- plausible wrong implementation — rejects this program with exactly P5's
-- error, so this row is the per-use-freshening proof.
--
-- The argument `(\x -> x)` is CHECKED, not inferred: its pattern variable meets
-- the SKOLEM (a fresh rigid variable `Unify.markRigid`'d for the check), so the
-- lambda may use `x` only at the polymorphic type. `use (\x -> x + 1)` is the
-- negative (`rank2_rigid_neg`).
--
-- Value: `String.fromInt (g 1) ++ "|" ++ g "x"` = "1|x".


use : (type a. a -> a) -> String
use g =
    String.fromInt (g 1) ++ "|" ++ g "x"


main : String
main =
    use (\x -> x)
