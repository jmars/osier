module StagedPrograms exposing (..)

-- L1 — the STATIC PROGRAMS: values of the DSL in StagedDsl, built once and
-- never interpreted by the staged path (the generator cases over them at
-- compile time).  The twin interprets the same values at run time, so a
-- difference between the two programs' answers is a difference in the two
-- interpreters, not in the data.
--
-- THE CORPUS covers every constructor and every index.  `p1` arithmetic and
-- `p2` a comparison with a branch over the EMPTY row `{}` (no variables); `p3`
-- and `p4` read one variable through its label (`Var (Label "x") tok Here` over
-- the row `{ x : Int }`), `p4` also exercising `If`/`Lt` over a variable; `p5`
-- is THE ROW-STORY PROGRAM — two DISTINCT names in one residual, `(x + y)`,
-- each carried by its own `Label` term over the two-field row; `pb` is
-- Bool-valued (the Bool result index).
--
-- AN OPEN PROGRAM IS A FUNCTION OF ITS TOKEN (L1d U3): `p3`, `p4`, `p5`, `tree`
-- and `benchProg` take the `Code env Int` values they will be staged with, so
-- the same program drives both routes — the raw one passes a dummy
-- (`codeOfInt 0`, which its `Var` arm ignores) and the typed one passes a
-- REFERENCE (`ref`, an ordinary function whose soundness is the checker's
-- reference rule), and the residual's variable name is the token's text either
-- way.  `p1`, `p2` and `pb` are closed and take nothing.
--
-- `benchProg` is the TIMED workload: the same DSL value, but OPEN in one Int
-- variable `x` (`Var (Label "x") tok Here`), so both sides can call their
-- program repeatedly with a fresh argument and no side can constant-fold the
-- answer away.  It is a balanced tree of `2 ^ 8` leaves — the shape the classic
-- staged-interpreter result is about: the generic twin walks 511 nodes per
-- call, the staged residual is 511 straight-line adds.

import StagedDsl exposing (Add, Expr, Has(..), If, Lit, Lt, Var)


p1 : Expr {} Int
p1 =
    Add (Lit 1) (Lit 2)


p2 : Expr {} Int
p2 =
    If (Lt (Lit 1) (Lit 2)) (Lit 10) (Lit 20)


p3 : Code { x : Int } Int -> Expr { x : Int } Int
p3 tokx =
    Add (Var (Label "x") tokx Here) (Lit 3)


p4 : Code { x : Int } Int -> Expr { x : Int } Int
p4 tokx =
    If (Lt (Var (Label "x") tokx Here) (Lit 5)) (Add (Var (Label "x") tokx Here) (Lit 100)) (Lit 0)


-- THE ROW-STORY PROGRAM: two labels, one row, `(x + y)`.  Both witnesses are
-- `Here` — the row splits at whichever field the label names (a record row is
-- unordered); the `There` chain that would walk past the first field cannot be
-- CONSTRUCTED on this compiler (StagedDsl's module comment, MEASURED).
p5 : Code { x : Int, y : Int } Int -> Code { x : Int, y : Int } Int -> Expr { x : Int, y : Int } Int
p5 tokx toky =
    Add (Var (Label "x") tokx Here) (Var (Label "y") toky Here)


pb : Expr {} Bool
pb =
    Lt (Add (Lit 1) (Lit 2)) (Lit 4)


-- A balanced tree of `2 ^ d` leaves, all reading the argument `x`; `d = 0` is
-- the argument itself.  The builder runs at stage 1 (in the generator) and at
-- start-up (in the twin) and produces the SAME value either way.
tree : Code { x : Int } Int -> Int -> Expr { x : Int } Int
tree tokx d =
    if d <= 0 then
        Var (Label "x") tokx Here

    else
        Add (tree tokx (d - 1)) (tree tokx (d - 1))


-- 8 levels = 256 leaves + 255 adds.
benchProg : Code { x : Int } Int -> Expr { x : Int } Int
benchProg tokx =
    tree tokx 8
