module StagedPrograms exposing (..)

-- L1 — the STATIC PROGRAMS: values of the DSL in StagedDsl, built once and
-- never interpreted by the staged path (the generator cases over them at
-- compile time).  The twin interprets the same values at run time, so a
-- difference between the two programs' answers is a difference in the two
-- interpreters, not in the data.
--
-- THE CORPUS covers every constructor and every index: `p1` arithmetic, `p2`
-- a let, `p3` nested lets with a shadowed variable (`There Here`), `p4` a
-- comparison and a branch, `p5` a let whose body tests the bound variable
-- (both `Var` positions in one program), `pb` a Bool-valued program (the Bool
-- index, and the `If` that consumes it is in `p4`).
--
-- `benchProg` is the TIMED workload: the same DSL value, but OPEN in one Int
-- variable `x` (`Var Here`), so both sides can call their program repeatedly
-- with a fresh argument and no side can constant-fold the answer away.  It is
-- a balanced tree of `2 ^ 8` leaves — the shape the classic staged-interpreter
-- result is about: the generic twin walks 511 nodes per call, the staged
-- residual is 511 straight-line adds.

import StagedDsl exposing (Add, Expr, If, Idx(..), Let, Lit, Lt, Nil, Var)


p1 : Expr Nil Int
p1 =
    Add (Lit 1) (Lit 2)


p2 : Expr Nil Int
p2 =
    Let (Lit 7) (Add (Var Here) (Lit 3))


p3 : Expr Nil Int
p3 =
    Let (Lit 1) (Let (Lit 2) (Add (Var Here) (Var (There Here))))


p4 : Expr Nil Int
p4 =
    If (Lt (Lit 1) (Lit 2)) (Lit 10) (Lit 20)


p5 : Expr Nil Int
p5 =
    Let (Lit 4) (If (Lt (Var Here) (Lit 5)) (Add (Var Here) (Lit 100)) (Lit 0))


pb : Expr Nil Bool
pb =
    Lt (Add (Lit 1) (Lit 2)) (Lit 4)


-- A balanced tree of `2 ^ d` leaves, all reading the argument `x`; `d = 0` is
-- the argument itself.  The builder runs at stage 1 (in the generator) and at
-- start-up (in the twin) and produces the SAME value either way.
tree : Int -> Expr ( Int, Nil ) Int
tree d =
    if d <= 0 then
        Var Here

    else
        Add (tree (d - 1)) (tree (d - 1))


-- 8 levels = 256 leaves + 255 adds.
benchProg : Expr ( Int, Nil ) Int
benchProg =
    tree 8
