module HktFunctorWrongarity exposing (main)

-- NEGATIVE (A5 U3) — THE INSTANCE'S ARGUMENT IS A CONSTRUCTOR OF THE WRONG
-- KIND: THE DECLARATION SEAT REFUSES BY NAME.
--
-- `Functor`'s parameter `f` expects `Type -> Type`; `Map` here is arity 2
-- (`Type -> Type -> Type`). Nothing at a USE site would catch this — the
-- instance is never applied in this program — which is why the rule lives at
-- the DECLARATION (`Env.firstHigherKinded`'s rule (7), `checkConstructorArgument`
-- over `kindOfAnn`), and why the message quotes BOTH kinds:
--
--   err type error at 37:28: Map has kind Type -> Type -> Type but Functor's
--   parameter f expects Type -> Type
--
-- `Map` is DECLARED HERE, and deliberately: the builtin arity table carries
-- List/Maybe/Result/Array/Dict/Set/Code/Label, and an unknown name gets no
-- row — it takes the other, fail-closed sentence instead ("Map is a type, not a
-- type constructor: …", pinned by `hkt_wrongarg` with `Int`). A local arity-2
-- ADT is the only spelling that reaches the KIND-MISMATCH branch, i.e. the
-- branch that must read the argument's actual kind rather than default it.
--
-- WOULD FAIL: a declaration seat that defaulted an unknown or a multi-arity
-- name to `Type -> Type` (this program would COMPILE and the failure would
-- move to a use site with someone else's message), a `kindOfAnn` that read a
-- bare name's arity from the class parameter instead of the table, and a
-- message that named only the expected kind (the row pins both halves).


type Functor f
    = Functor { fmap : (a -> b) -> f a -> f b }


type Map k v
    = M k v


given functorMap : Functor Map
functorMap =
    Functor { fmap = map }


main : String
main =
    "no"
