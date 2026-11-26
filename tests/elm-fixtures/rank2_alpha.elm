module Rank2Alpha exposing (main)

-- POSITIVE (RANK-2 U2-fix) — TWO INDEPENDENT binders REUSING one name.
--
-- `(type a. a -> a) -> (type a. a -> a) -> Int` is alpha-equivalent to the
-- spelling whose second binder is named `b`: each `a` is scoped to its own
-- parenthesized type, so the two binders are INDEPENDENT.
--
-- THE U2 RULE COUNTED NAME OCCURRENCES ANNOTATION-WIDE and refused this
-- spelling with the no-shadowing message — a MEASURED FALSE POSITIVE. The
-- converter is not the constraint: `Env.bindBinderNames` binds each binder's
-- names to fresh variables and the `TA.Bound` arm RESTORES the outer map, so
-- the two `a`s are two distinct variables there as well. The fix makes the
-- rule scope-aware (`Env.shadowingBinder`): a binder is refused only when its
-- name is bound by an ENCLOSING binder or occurs FREE outside its own body —
-- which is exactly what keeps `rank2_shadow` red.
--
-- Pinned: the native value (`1`).


use : (type a. a -> a) -> (type a. a -> a) -> Int
use f g =
    g (f 1)


main : Int
main =
    use (\x -> x) (\y -> y)
