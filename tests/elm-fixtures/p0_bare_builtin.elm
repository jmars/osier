module P0BareBuiltin exposing (main)

-- NEGATIVE (P0_BARE_BUILTIN) — a BUILTIN type name is not an "unknown name".
--
-- Same shape as `p0_bare`: `f` is a nested `type f.` binder that nothing
-- head-applies and that appears at no class parameter position, so it is
-- kinded `Type`. The value supplied is a BARE BUILTIN CONSTRUCTOR, `List` —
-- arity 1, no arguments, kind `Type -> Type` — which a value-type variable
-- must not hold.
--
-- The arity has to come from somewhere: `List` has no declaring type, so the
-- merged environment's constructor table (`Env.ctorArities`, keyed by
-- QUALIFIED result name) omits it and the unifier's "unknown name" fallback
-- admitted it. The checker seeds that table UNIONED with
-- `Builtins.typeConstructorArities` (the unqualified builtin spellings), so
-- `List`'s arity answers and the bind is refused like any other partial
-- application. A SATURATED builtin application (`List c`) is a complete type
-- and still binds — that is the legal accept this row's sibling shape keeps
-- (`P0_BARE (j)` in TestMain).
--
-- MEASURED (before the union the program COMPILED — the base-measured accept):
--
--   err type error at 29:1: cannot unify a with List
--
-- WOULD FAIL: a state seeded from `Env.ctorArities` alone, and any fallback
-- that treats a known builtin as an unknown name.

bad : (type f. f -> Int) -> List -> Int
bad k x =
    k x


main : Int
main =
    0
