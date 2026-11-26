module M1Handler exposing (main)

-- POSITIVE (M1 U2) — THE ANNOTATION HOLE, CLOSED OVER THE BODY'S DEMAND, RUN.
--
-- `handle : _ -> String` — the `_` is a fresh type variable of the signature's
-- scheme. The clause's freshening renames it to a fresh flex variable, the body
-- selects `.user` of it (the ordinary `RecordAccess` seat extends it with a
-- field and a flex row tail), and the CLOSE at the clause tail
-- (`Type.Infer.closeTypeHoles` -> `Type.Synthesize.closeRow`) narrows that row
-- to `REmpty`. The scheme is then rewritten (quantifier := the closed record)
-- before the NEXT SCC is checked, which is why `main`'s argument unifies
-- against `{ user : String }` and not against an open row.
--
-- BEFORE (M1 U1, main 2141157): `err type error at 4:10: an annotation hole `_`
-- is not closed yet (M1 U2)` — the unit door refused every hole. AFTER: the
-- program compiles and prints `"x"`, and the checker REPORTS
-- `{ user : String } -> String` for `handle` (`CheckedUnit.inferredHoles`).
--
-- WOULD FAIL: a close that left the tail open (this row would still print "x",
-- which is why `m1_extra_field` is the row that pins the NARROWING), a close
-- that produced a different field set (the `.user` selection would refuse), and
-- the U1 refusal (the row would not compile).


handle : _ -> String
handle req =
    req.user


main : String
main =
    handle { user = "x" }
