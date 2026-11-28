module A2bTupleEscape exposing (main)

-- NEGATIVE (A2b U3) — THE TUPLE SEAT ROUTES THROUGH THE FIELD CHECK, escape and
-- all.
--
-- The tuple element's expected type is `{ g : (type a. a -> a) }`, so the element
-- is CHECKED, the record literal reaches U2's field seat, and the field's value
-- `y` — the enclosing lambda's MONOMORPHIC parameter — is unified with the
-- field's skolem. The escape check refuses, with the RECORD type as the seat's
-- result surface.
--
-- Without the tuple arm the same program refuses EARLIER and for a different
-- reason (`a polymorphic type may not be unified`, MEASURED on main @8db3d7c), so
-- this row pins that the seated route keeps the escape discipline rather than
-- trading it for an infer-and-unify step.
--
-- Pinned: `the polymorphic binder's type variable escapes its position`.


use : ( { g : (type a. a -> a) }, Int ) -> String
use ( r, n ) =
    String.fromInt (r.g n)


main : String
main =
    (\y -> use ( { g = y }, 1 )) (\x -> x)
