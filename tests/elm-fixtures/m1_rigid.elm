module M1Rigid exposing (main)

-- NEGATIVE (M1 U2) — A RIGID VARIABLE IN THE SHAPE.
--
-- `f : type a. a -> _` binds `a` with the `type` prefix, so it is a SKOLEM at
-- the clause; the body puts it INTO the record the hole becomes
-- (`{ n = x }`), so the hole's zonked shape is `{ n : a }` with `a` rigid.
-- Closing that record would let the hole specialize a variable the annotation
-- promises to keep general, so `closeRow` refuses with `CloseRigid` at the
-- `_`'s own range (4:18).
--
-- BEFORE (M1 U1): the unit door's refusal. AFTER: this named refusal.
--
-- WOULD FAIL: a close that skipped the rigid-membership guard (it would accept
-- the program and the scheme would quantify a skolem).


f : type a. a -> _
f x =
    { n = x }


main : { n : Int }
main =
    f 1
