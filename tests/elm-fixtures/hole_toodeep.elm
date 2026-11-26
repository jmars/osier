module HoleToodeep exposing (main)

-- NEGATIVE (HOLESYNTH U2) — A HOLE PAST THE DEPTH BOUND IS REFUSED BY NAME.
--
-- `L1 -> L2 -> L3 -> L4 -> Int` is a four-constructor chain with NO nullary
-- alternative, so the search needs depth 4 and the bound is D=3: the refusal
-- names the target, the bound, and the candidates it actually tried
-- (`MkL1/1`) — a failed search says what it looked for.
--
-- BEFORE (U1): `err type error at 22:5: a hole is not synthesized yet
-- (holesynth U2)`. AFTER: `cannot synthesize a term of type HoleToodeep.L1
-- after depth 3 - candidates tried: MkL1/1`, at the hole's own range.
--
-- WOULD FAIL: a bound deep enough to accept the program, a search that recursed
-- without decrementing (it would not terminate, or it would pass), or a
-- diagnostic without the candidate list (the next reader could not tell "too
-- deep" from "no constructors" — `hole_never` is that other case).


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
