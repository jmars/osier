module TypedQuoteBinderDup exposing (main)

-- NEGATIVE (L1d U2, N4): A LABEL CAN BE BOUND ONCE.
--
-- The INNER binder removes `x` from the inner quote's context, so the inner
-- quote's type is `Code {} (Int -> Int)`; the outer quote splices that value,
-- which fixes the OUTER context to `{}` — and the outer binder then tries to
-- remove `x` from a context that no longer has it.
--
-- The splice is what connects the two contexts: a nested quote spliced into a
-- quote must have the SAME context (Q-SPLICE), so the inner binder's work is
-- visible to the outer split. (A typed quote written directly in a body — not
-- spliced — is a v1 LIMIT: its SOURCE TEXT is sliced into the residual, see the
-- parser's "typed quotes do not nest into each other's pieces".)
--
-- The row pins the NAMED refusal at the second split (`a label binder must name
-- a label the code's context has`). A compiler that split a FRESH context for
-- the outer binder — or one that let a second binder silently shadow the first
-- — would accept this and red the row.

tok : Code { x : Int } Int
tok =
    codeOfInt 1


main : String
main =
    render (.[ .\( Label "x" ) -> .~( .[ .\( Label "x" ) -> .~tok. ]. ). ].)
