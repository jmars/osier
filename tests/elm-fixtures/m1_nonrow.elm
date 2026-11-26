module M1NonRow exposing (main)

-- NEGATIVE (M1 U2) — CONSTRAINED TO A NON-RECORD.
--
-- `f : _ -> String; f x = String.fromInt (x + 1)`: `+` demands `number` of the
-- hole, so the demands bound it to a NUMBER variable, not to a record. There
-- is no row to close: `CloseNonRow`, at the `_`'s own range (4:5).
--
-- BEFORE (M1 U1): the unit door's refusal. AFTER: this named refusal.
--
-- WOULD FAIL: a close that treated ANY non-rigid variable as closable (it
-- would bind the number variable to `{}` and the program would then fail
-- somewhere far from the hole), and a close that answered the UNDETERMINED
-- message here (the two are different demands and must stay distinguishable).


f : _ -> String
f x =
    String.fromInt (x + 1)


main : String
main =
    f 1
