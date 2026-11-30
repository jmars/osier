module HktPartialOverapply exposing (main)

-- NEGATIVE (P10) — an OVER-APPLIED constructor is not a constructor either, and
-- a constructor variable is not bound to a PREFIX of it.
--
-- `Const` takes two type parameters, so `Const Int String Int` is not a type at
-- all (a plain over-applied `TCon`, legal to WRITE — the parked P2 arity check).
-- P10 must not turn it into an opening: `f String ~ Const Int String Int` would
-- otherwise bind `f := Const Int String` — a SATURATED application, kind `Type`,
-- under a `Type -> Type` variable. The arity table refuses it: `Const` is 2,
-- the prefix would be 2 arguments, so `2 - 2 = 0 /= 1`.
--
-- MEASURED:
--
--   err type error at 29:5: cannot unify a with HktPartialOverapply.Const Int
--   String (kind mismatch: a type-constructor variable of kind Type -> Type vs
--   a value type)
--
-- WOULD FAIL: a rule that bound the head to `take (|args| - |as|) args` without
-- consulting the constructor's arity — the prefix would be the whole saturated
-- application and the row would compile.

type Const b a
    = Const b


over : Const Int String Int -> (type f. f String -> f String) -> Const Int String Int
over v k =
    k v


main : String
main =
    "no"
