module A2bTupleField exposing (main)

-- POSITIVE (A2b U3) — THE TUPLE-NESTED FIELD, SETTLED BY SEATING IT.
--
-- The door legalizes `( { g : type a. a -> a }, Int )` — a record field's type is
-- a legal position however the record is nested, and both validator walks agree
-- on it (U1's review measured the two record arms hard-coding `( True, True )`).
-- The CHECKER did not reach it: `checkAgainst` descended into a record literal
-- only when the expected type was the record ITSELF, so a record inside a TUPLE
-- was inferred and the unifier refused its field by name — a door/checker split.
--
-- MEASURED before this unit (main @8db3d7c): `err type error at 9:5: a
-- polymorphic type may not be unified — annotate the argument (a -> a vs
-- (type a. a -> a))`, the same through a type alias.
--
-- The seat is `checkAgainst`'s TUPLE arm: an expected `TTuple` whose elements
-- CONTAIN a nested binder is walked element by element, and the element that
-- contains one is CHECKED (so the record literal there reaches U2's field seat,
-- `checkRecordAgainst` → `checkFieldAgainst`: skolemise → check → escape →
-- unmark). The other elements keep the pre-existing infer-then-unify step, and a
-- tuple that contains no binder never enters this path at all.
--
-- `use` reads the SAME field at an Int and a String, so a shared instantiation
-- would red the second read with the rank-1 wall (`cannot unify Int with
-- String`).
--
-- Output: "1|x".


use : ( { g : (type a. a -> a) }, Int ) -> String
use ( r, n ) =
    String.fromInt (r.g n) ++ "|" ++ r.g "x"


main : String
main =
    use ( { g = \x -> x }, 1 )
