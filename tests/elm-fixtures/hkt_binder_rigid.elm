module HktBinderRigid exposing (main)

-- NEGATIVE (A4 U1) — THE KARROW SKOLEM IS RIGID INSIDE THE CHECK.
--
-- The argument `\x -> [ 1 ]` has to answer `f* a*`, whose head `f*` is the
-- RIGID `Type -> Type` skolem the binder allocated. A lambda body that is a
-- concrete constructor is therefore refused by `Unify.bindVar`'s rigid ladder
-- — the same sentence a KType skolem gets, and the reason a body cannot
-- identify the constructor variable with `List`:
--
--   err type error at 13:5: type variable a is rigid (from the signature) and
--   cannot be unified with List
--
-- (`Rep.pretty` renders a KArrow skolem as `a` — P8's naming, not this rule.)


use : (type f. f a -> f a) -> String
use g =
    "ok"


main : String
main =
    use (\x -> [ 1 ])
