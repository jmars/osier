module HktBinder exposing (main)

-- NEGATIVE (A5 U2) — A CONSTRUCTOR VARIABLE BOUND BY A NESTED `type` BINDER.
--
-- The rank-2 binder machinery (`bindBinderNames`) kinds a binder's names `KRow`
-- or `KType` only, and v1 has no kind-polymorphic binder (plan §8), so
-- `type f.` cannot carry the `Type -> Type` the body needs. The door refuses BY
-- NAME rather than binding f at a kind the binder cannot express:
--
--   err type error at 16:16: a type constructor variable cannot be bound by a
--   nested `type` binder (f)
--
-- `type a.` over a KType variable stays exactly as A2/A2b left it.


bad : (type f. f a -> f a) -> Int
bad g =
    0


main : String
main =
    "no"
