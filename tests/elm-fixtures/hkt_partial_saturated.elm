module HktPartialSaturated exposing (main)

-- NEGATIVE (P10's SOUNDNESS BAR) — a SATURATED application is still a TYPE, not
-- a constructor, and is still refused at a `Type -> Type` parameter.
--
-- P10 admits a partially applied constructor (`Const a`) where a constructor
-- variable is wanted. The one shape it must NOT admit is the saturated
-- application (`List Int`): `f := List Int` would equate a constructor variable
-- with a COMPLETE type, the direction `bindVar`'s kind guard exists to refuse.
-- The two are the same `TCon` shape in the representation, which is why the
-- guard needs the constructor's ARITY (`Env.ctorArities` -> `State.ctorArities`):
-- `List` is arity 1 with one argument given, so the remaining kind is `Type`,
-- not `Type -> Type`.
--
-- MEASURED:
--
--   err type error at 33:27: List is a type, not a type constructor:
--   Functor's parameter f expects Type -> Type
--
-- (The DECLARATION seat refuses it — the same rule `hkt_wrongarg` pins for
-- `Int`; the sentence names the head, `List`, and the kind test is what makes
-- `List Int` a value type there. The unifier would refuse the bare position
-- identically, which TestMain's P10 rows pin directly.)
--
-- WOULD FAIL: a guard that admitted any `TCon n args` under a `Type -> …`
-- variable, and a "restoring" of the pre-P10 arity rule that refused even the
-- partial application (then the row's own program would still be refused, but
-- `lens_view_const` would red).

type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


notAConstructor : Functor (List Int)
notAConstructor =
    { fmap = \g xs -> xs }


main : String
main =
    "no"
