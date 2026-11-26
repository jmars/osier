module TypedQuoteBinderWronglabel exposing (main)

-- NEGATIVE (L1d U2, N3): A BINDER MUST NAME A LABEL THE CODE'S CONTEXT HAS.
--
-- `tok : Code { x : Int, y : Int } Int`, so the quote's context is the CLOSED
-- row `{ x : Int, y : Int }`; the binder names `z`, which that row does not
-- have. The split `{ x : Int, y : Int } ~ { z : a | b }` cannot succeed, so the
-- binder is refused rather than producing a lambda nothing needs.
--
-- The row pins the NAMED refusal (`a label binder must name a label the code's
-- context has`). A compiler that split a FRESH context instead of the body's —
-- the vacuous binder — would accept this and red the row.

tok : Code { x : Int, y : Int } Int
tok =
    codeOfInt 1


main : String
main =
    render (.[ .\( Label "z" ) -> .~tok. ].)
