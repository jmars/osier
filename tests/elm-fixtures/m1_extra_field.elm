module M1ExtraField exposing (main)

-- NEGATIVE (M1 U2) — THE CLOSED RECORD NARROWS AT THE CALLER (owner-approved
-- semantics, plan §5.6 / §7-f).
--
-- `handle`'s hole closes to `{ user : String }`. `main` is a LATER SCC, so it
-- instantiates the REWRITTEN scheme (the hole quantifier is gone and the closed
-- record is its body), and passing a record with an extra field refuses — the
-- ordinary row-unifier refusal, at the argument.
--
-- BEFORE (M1 U1): the unit door's refusal. AFTER: `missing field extra` at
-- 11:5 (MEASURED; the plan predicted `cannot unify { user : String, extra :
-- Int } with { user : String }` and the unifier's actual words for a closed
-- row that the argument's row cannot supply are the `missing field` ones — the
-- result node records the divergence).
--
-- WOULD FAIL: a close that left the row OPEN (the call would be accepted and
-- this row would compile), which is exactly the shape M2's route table must
-- not have — a handler's request record is the FIELDS IT READS.


handle : _ -> String
handle req =
    req.user


main : String
main =
    handle { user = "x", extra = 1 }
