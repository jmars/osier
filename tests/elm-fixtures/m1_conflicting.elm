module M1Conflicting exposing (main)

-- NEGATIVE (M1 U2) — CONFLICTING DEMANDS ON ONE FIELD.
--
-- `String.fromInt x.n` demands `n : Int`; `++` demands the SAME field be
-- `String`. The conflict is the ORDINARY unifier's, not a close refusal: there
-- is no new message for it (plan §5.5), and the range is the offending
-- selection. The close never runs — the body's unify fails first.
--
-- BEFORE (M1 U1): the unit door's refusal (the hole was refused before any
-- demand was checked). AFTER: `cannot unify Int with String`.
--
-- WOULD FAIL: a close that absorbed the second demand by REOPENING the field
-- (it would accept a program with no single type), and a new bespoke message
-- here (the ordinary unifier's words are the honest ones).


f : _ -> String
f x =
    String.fromInt x.n ++ x.n


main : String
main =
    f { n = 1 }
