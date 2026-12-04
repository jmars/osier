module P0BareUndecl exposing (main)

-- NEGATIVE (P0_BARE_UNDECL) — a name NOBODY declares is not a value type
-- either.
--
-- The residual class the P0_BARE rows left open: `P0Bare`/`P0BareBuiltin` are
-- closed because their constructor names are IN the arity table, but a name
-- NEITHER table knows had no arity, and the value arm read "no arity" as "no
-- information" — so any spelling at all was admitted. `Foo` here is declared
-- NOWHERE: the converter resolves it through no type table and self-qualifies
-- it (`P0BareUndecl.Foo`), no constructor scheme keys it, so the arity table
-- has nothing and the bind `f ~ Foo` was admitted. `Foo` is the same shape as
-- a bare `List`: a type constructor with no arguments, at a variable that must
-- hold a COMPLETE type — the class-position kind is unknowable, and an
-- unmeasurable application is exactly what the value arm's arity test exists
-- to refuse.
--
-- The fix is fail-closed: when the table is AUTHORITATIVE (non-empty — the
-- checker seeds `Env.ctorArities` unioned with `Builtins.typeConstructorArities`,
-- which now also carries the primitives, so an ordinary `Int`/`String` bind
-- still answers) a name it does not know is refused there. An empty table is
-- "no table" (the `emptyState` readings) and keeps the historical admission.
--
-- MEASURED (before this fail-closed arm the program COMPILED — the
-- reviewer's probe on the branch's own compiler.js, `w588` F1):
--
--   err type error at 36:1: cannot unify a with P0BareUndecl.Foo
--
-- WOULD FAIL: the historical `Nothing -> True` fallback (the base compiled
-- this program), and a fail-closed arm added without the primitives/builtin
-- rows to `Builtins.typeConstructorArities` (every ordinary `Int` bind would
-- then red as an unknown name).


bad : (type f. f -> Int) -> Foo -> Int
bad k x =
    k x


main : Int
main =
    0
