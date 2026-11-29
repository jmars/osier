module HktBinder exposing (main)

-- POSITIVE (A4 U1) — A CONSTRUCTOR VARIABLE BOUND BY A NESTED `type` BINDER
-- TAKES ITS KIND FROM ITS USES IN THE BINDER'S BODY.
--
-- A5 U2's refusal — `a type constructor variable cannot be bound by a nested
-- `type` binder (f)` — is RETIRED. `bindBinderNames` kinds each binder name by
-- the INNER annotation's prescans (A5 U2's clause (1), restricted to the
-- binder's body): `f a` has kind `Type -> Type` (`collectHeadArities` +
-- `arrowKindOf`), a record tail is `KRow`, everything else `KType`. The
-- skolem `skolemise` allocates for `f` is therefore a RIGID `Type -> Type`
-- variable, which is what makes `use (\x -> x)` check.
--
-- `type a.` over a KType variable stays exactly as A2/A2b left it, and the
-- rules that keep a binder's body sound are pinned by the sibling rows:
-- hkt_binder_arity (one name, two arities), hkt_binder_typepos (a bare use of
-- a constructor variable), hkt_binder_rigid (the body needs `f = List`) and
-- hkt_binder_escape (the skolem reaching an outer variable).


use : (type f. f a -> f a) -> String
use g =
    "ok"


main : String
main =
    use (\x -> x)
