module P0BareJsArray exposing (main)

-- NEGATIVE (P0_BARE_JSARRAY) — the reviewer's F2 falsifier: an OPAQUE VM type
-- name, whole and unapplied, at a value-type variable.
--
-- `JsArray` is arity 1 (`Builtins.jsArray : Type -> Type`, `TCon "JsArray" [ … ]`)
-- and `Stream` is arity 0 (`Builtins.stream`); neither has a DECLARING unit
-- (JsArray/Array are trusted-skipped, the value is a VM opaque), so
-- `Env.ctorArities` never keys them and the U1 kind table
-- (`Builtins.typeConstructorArities`) is where their arity lives — it was
-- missing both until this fix, and the entries are the truthful data whether or
-- not a source can spell them.
--
-- HOW THE REFUSAL ARRIVES, measured: the converter's `qualifyTypeName` has no
-- JsArray/Stream special case, so a bare `JsArray` spelling resolves through no
-- type table and is SELF-QUALIFIED to `P0BareJsArray.JsArray` — no table
-- (builtin or declared) keys that spelling, so the refusal comes from the
-- value arm's fail-closed fallback rather than from the arity row itself. The
-- table row is therefore not observable from this fixture; it is observable at
-- the U1 seat (`Env.kindOfName`, which dequalifies before its lookup) and it is
-- the truthful data either way. The reviewer said so in advance: "F1's
-- fail-closed fallback may make this row unobservable — if so, say so; the
-- table entry is still the truthful data."
--
-- MEASURED (this arm; the program COMPILED on the pre-fix tree, where an
-- unknown name was admitted):
--
--   err type error at 37:1: cannot unify a with P0BareJsArray.JsArray
--
-- WOULD FAIL: a value arm that admits an unknown name (the pre-fix reading),
-- and a `JsArray`/`Stream` row DELETED from the table on the grounds that the
-- fail-closed fallback answers this probe anyway (the U1 seat would then lose
-- the arity for `given … : Functor JsArray`).


bad : (type f. f -> Int) -> JsArray -> Int
bad k x =
    k x


main : Int
main =
    0
