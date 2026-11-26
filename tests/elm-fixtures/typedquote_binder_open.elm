module TypedQuoteBinderOpen exposing (main)

-- NEGATIVE (L1d U2, N5): ONE BINDER IS NOT ENOUGH FOR TWO LABELS.
--
-- `tok : Code { x : Int, y : Int } Int` fixes the context to `{ x : Int, y :
-- Int }`; the binder removes `x`, so the quote's type is `Code { y : Int } (Int
-- -> Int)` — the result is still OPEN, and `render` takes `Code {} a`.
--
-- The row pins the NAMED refusal (`open code cannot be rendered: bind y
-- first`), and the label it names is the one still in the context: the split
-- happened (x is gone) and the residue is what the message reports. A compiler
-- whose binder dropped the WHOLE context instead of one label would accept this
-- and red the row.

tok : Code { x : Int, y : Int } Int
tok =
    codeOfInt 1


main : String
main =
    render (.[ .\( Label "x" ) -> .~tok. ].)
