module M1Nested exposing (main)

-- POSITIVE (M1 U2) — A NESTED DEMAND, TWO CLOSED ROWS.
--
-- `req.a.b` demands a field of the hole (`a`), and then a field of THAT
-- (`b`), so the hole's zonked shape is `{ a : { b : String | r2 } | r1 }`.
-- `closeRow` recurses through the field types, so BOTH tails become `REmpty`
-- and the reported type is `{ a : { b : String } } -> String` — the inner row
-- is closed too, which is what makes `m1_extra_field`'s nested twin refuse.
--
-- BEFORE (M1 U1): the unit door's refusal. AFTER: prints `"deep"`.
--
-- WOULD FAIL: a close that only closed the OUTERMOST tail (the reported type
-- would keep `| r2`, and a caller with an extra INNER field would be accepted
-- — the probe recorded in the result node shows the refusal that pins it).


nested : _ -> String
nested req =
    req.a.b


main : String
main =
    nested { a = { b = "deep" } }
