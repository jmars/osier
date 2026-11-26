module TypedQuoteBinderDup exposing (main)

-- NEGATIVE (L1d U2, N4): A BINDER MUST FIND ITS LABEL IN THE CODE'S CONTEXT.
--
-- Not "a label is bound once": the rule is "a binder must FIND its label in
-- the zonked context". The INNER binder removes `x` from the inner quote's
-- context (`Code {} (Int -> Int)`); the outer quote splices that value,
-- fixing the OUTER context to `{}` — and the outer binder then looks for `x`
-- in a context that no longer has it. (A REFERENCE-established inner context
-- keeps a FLEX tail, where a second binder of the same label IS accepted as
-- a VACUOUS binder — sound, and a different program: the review's b8 probe.)
--
-- The splice is what connects the two contexts (Q-SPLICE), so the inner
-- binder's work is visible to the outer split. (A typed quote written
-- directly in a body — not spliced — is a v1 LIMIT: its SOURCE TEXT is
-- sliced into the residual.) The row pins the NAMED refusal at the second
-- split (`a label binder must name a label the code's context has`): a
-- compiler that split a FRESH context or let a second binder shadow the first
-- would accept this and red the row.

tok : Code { x : Int } Int
tok =
    codeOfInt 1


main : String
main =
    render (.[ .\( Label "x" ) -> .~( .[ .\( Label "x" ) -> .~tok. ]. ). ].)
