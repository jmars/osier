module HoleSynthAdt exposing (main)

-- POSITIVE (HOLESYNTH U2) — A NULLARY ADT HOLE, SYNTHESIZED AND RUN.
--
-- `pick : Color; pick = _` — the hole's type comes from the SIGNATURE's result
-- (`unifyClauseResultM` binds the body's fresh variable to `Color`), and the
-- clause-end search (`Type.Infer.synthesizeHoles`) enumerates `Color`'s
-- constructors through `Type.Exhaustive.ctorsOf` — the same table the coverage
-- check reads — in (arity, table) order. All three are nullary, so the first in
-- the table wins: `Red`. The term is then RE-INFERRED by the ordinary
-- `inferExpr` and unified with the hole's variable (the re-check: plan §7-i),
-- and the AST node the lowering sees is `Red`, not a hole.
--
-- BEFORE (U1, main 743e703): `err type error at 31:5: a hole is not
-- synthesized yet (holesynth U2)`. AFTER: `Red`, and the program prints
-- `"red"`.
--
-- WOULD FAIL: a search that returned a ctor of the wrong type (the run prints
-- another colour), one that answered the LAST constructor (`Blue` -> "blue",
-- the order pinned the other way), a re-check that accepted the term without
-- unifying it (the emitted value would be garbage), and the U1 refusal.


type Color
    = Red
    | Green
    | Blue


pick : Color
pick =
    _


main : String
main =
    case pick of
        Red ->
            "red"

        Green ->
            "green"

        Blue ->
            "blue"
