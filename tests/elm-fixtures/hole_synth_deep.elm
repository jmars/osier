module HoleSynthDeep exposing (main)

-- POSITIVE (HOLESYNTH U2) — A NESTED HOLE AT THE DEPTH BOUND.
--
-- `pick : Wrap; pick = _` needs TWO constructor levels (`Wrap`, `Pair`) before
-- the atoms bottom out: depth 3 is exactly enough (Wrap at 3, Pair at 2, the two
-- Ints at 1). `Pair` has no nullary alternative, so the search cannot take a
-- shorter route than the nested literal — this row is the D=3 bound's positive
-- side, and `hole_toodeep` is its negative.
--
-- BEFORE (U1): `err type error at 30:5: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `Wrap (Pair 0 0)`, printed `"0|0"`.
--
-- WOULD FAIL: a depth bound of 1 or 2 (the row would refuse with the named
-- depth error), a search that recursed WITHOUT decrementing the bound (this
-- program would still pass, but `hole_toodeep` would loop or pass), or a ctor
-- candidate order that preferred a wrong-arity ctor (the re-check refuses).


type Pair
    = Pair Int Int


type Wrap
    = Wrap Pair


pick : Wrap
pick =
    _


main : String
main =
    case pick of
        Wrap (Pair a b) ->
            String.fromInt a ++ "|" ++ String.fromInt b
