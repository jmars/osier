module TypedQuoteBinderOk exposing (main)

-- POSITIVE (L1d U2): THE BINDER, THE REFERENCE, AND THE RESIDUAL.
--
-- `.[ .\( Label "x" ) -> .~(Label "x"). + 1 ].` is a quote that BINDS the label
-- its reference names: the reference `.~(Label "x").` stands for the label's
-- TYPE (an Int, forced by `+ 1`) and records `x` in the quote's context; the
-- binder removes it, so the quote is `Code {} (Int -> Int)` and `render` may
-- take it.
--
-- What the row pins is the RESIDUAL'S BYTES, produced by a RUNNING program: the
-- reference's piece is the label's runtime value — a label IS its string (A7b),
-- so the token prints as `x` — and the binder's pieces are `(\` … ` -> ` … `)`.
-- The text is `(\x -> x + 1)`, which is real Osier source: it re-parses, and it
-- is the raw route's residual body under exactly the lambda a residual binder
-- spells.
--
-- This is the unit's end-to-end claim in one row: a token that only typechecks
-- because a binder names the label it references, in text nothing re-checked.

main : String
main =
    render (.[ .\( Label "x" ) -> .~(Label "x"). + 1 ].)
