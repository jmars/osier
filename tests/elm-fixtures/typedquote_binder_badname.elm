module TypedQuoteBinderBadname exposing (main)

-- NEGATIVE (L1d U2, N7): A BINDER NAMES A LABEL TERM, NOT AN EXPRESSION.
--
-- The PARSER accepts any expression between the binder's parens (U1: a pattern
-- would have no expression image to hand the checker), so `.[ .\( "x" ) -> 1 ].`
-- parses and the CHECKER owns the refusal. `"x"` is a String, not a label term.
--
-- The row pins the NAMED refusal (`a label binder's name must be a label term`).
-- A compiler that accepted any expression and used its text as the residual's
-- name would accept this — and would then have an unchecked binder, which is
-- the hole this unit exists to close.

main : Code Int
main =
    .[ .\( "x" ) -> 1 ].
