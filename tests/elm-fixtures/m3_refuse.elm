module M3Refuse exposing (main)

-- NEGATIVE (M3 U1) — THE MODEL'S PROPOSALS ARE RE-CHECKED, AND A BAD ONE IS
-- REFUSED BY NAME.
--
-- The hole's target (`L1`) is the depth-bound case: `L1 -> L2 -> L3 -> L4` has
-- no nullary alternative, so the bounded search (D=3) refuses it. With the
-- hatch ON and `OSIER_HOLE_MODEL` pointing at the stub, the stub answers this
-- hole's key with the candidate `0` — an Int at a type that is not an Int — and
-- the re-check (`inferExpr` + `unifyM` with the hole's variable, the search's
-- OWN accept path) refuses it. The diagnostic must therefore be the search's
-- refusal EXTENDED with what the model proposed:
--
--   cannot synthesize a term of type M3Refuse.L1 after depth 3
--   - candidates tried: MkL1/1 + model: 0
--
-- BEFORE M3 (hatch off): the same message without ` + model: 0`.
--
-- WOULD FAIL: a model candidate that was spliced WITHOUT the re-check (this
-- program would compile and print garbage — the accept path is the whole
-- soundness argument, plan §5-i), a refusal that dropped the model's proposals
-- (a failed proposal must be reported, never silently ignored), and a model
-- consulted for a hole the SEARCH could fill (this fixture would then never
-- reach the model at all).


type L1
    = MkL1 L2


type L2
    = MkL2 L3


type L3
    = MkL3 L4


type L4
    = MkL4 Int


pick : L1
pick =
    _


main : Int
main =
    case pick of
        MkL1 (MkL2 (MkL3 (MkL4 n))) ->
            n
