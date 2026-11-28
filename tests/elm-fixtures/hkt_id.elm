module HktId exposing (main)

-- POSITIVE (A5 U2) — THE DOOR OPENED.
--
-- This is A5 U1's `hkt_door` fixture, FLIPPED. The same `idk : f a -> f a`
-- that U1's door refused by name now TYPE-CHECKS: f is a `Type -> Type`
-- constructor variable (kinded by `signatureScheme`'s arity prescan,
-- quantified by the scheme, applied through `TApp`) and the program runs,
-- printing `ok`.
--
-- THE RED-FIRST EVIDENCE: on the base (main @ 2a929e7, A5 U1 landed) this file
-- answers
--   err type error at 4:7: a type constructor variable is applied to arguments
--   — higher-kinded types are checked from A5 U2; this unit only parses them …
-- and after U2 it is a natrun. `idk` is deliberately UNUSED: the row is about
-- the SIGNATURE being admitted, not about a call site.
--
-- The row registers a compile group (the `run` shape), so the corpus
-- baseline's artifact set gains one group.


idk : f a -> f a
idk x =
    x


main : String
main =
    "ok"
