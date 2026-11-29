module HktBinderArity exposing (main)

-- NEGATIVE (A4 U1) — ONE NAME AT TWO ARITIES INSIDE A NESTED BINDER'S BODY.
--
-- A4 U1 admits a `type f.` binder whose constructor variable is kinded by its
-- uses, and the kind is the FIRST arity (`collectHeadArities`). A second arity
-- for the same name is still A5 U2's rule (2) — `VarId.kind` is immutable, so
-- the door refuses BY NAME instead of unifying two kinds:
--
--   err type error at 13:26: f is applied to 1 argument and to 2


bad : (type f. f Int -> (f Int Int -> Int) -> Int) -> Int
bad g =
    0


main : String
main =
    "no"
