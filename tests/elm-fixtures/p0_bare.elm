module P0Bare exposing (main)

-- NEGATIVE (P0_BARE) — a VALUE-type variable does not hold a partially applied
-- CONSTRUCTOR.
--
-- `f` is a nested `type f.` binder that nothing head-applies and that appears
-- at no class parameter position, so the kinding prescans have no arity for it
-- and `f` is kinded `Type`: a value-type variable. The use `k x` then binds it
-- to `Const c` — a constructor of arity 2 applied to ONE argument, kind
-- `Type -> Type` — which is the P10 opening reached through the wrong variable
-- kind: a value-type variable must hold a COMPLETE type, and a constructor
-- application is complete exactly when it is SATURATED.
--
-- The CLASS-POSITION twin of this binder (`type f. Functor f -> …`) is kinded
-- `Type -> Type` by prescan clause (2) and its partial-application bind is P10's
-- legal accept — `lens_view_const` is the positive, and the TestMain row
-- "A3 P6/U4 prescan clause (2) on a NESTED binder" pins the kinding.
--
-- MEASURED (before this unit the program COMPILED — the base-measured accept):
--
--   err type error at 11:1: cannot unify a with P0Bare.Const a
--
-- WOULD FAIL: a `KType` arm that admits anything (`kindAdmitsBinding`'s first
-- arm before this unit), and a tightening that keyed on a NON-EMPTY argument
-- list only (then a bare `Const` binds a constructor to a value variable).

type Const b a
    = Const b


bad : (type f. f -> Int) -> Const c -> Int
bad k x =
    k x


main : String
main =
    "no"
