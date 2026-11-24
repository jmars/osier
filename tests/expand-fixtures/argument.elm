module Argument exposing (main)

import Maybe exposing (andThen, map2)
import Staging

-- THE CORRECTNESS-CRITICAL ROW: a construct that was an UNPARENTHESIZED
-- argument in its original context. The grammar admits it (`f let* x = e in b`
-- parses as `f` applied to the whole construct), and the replacement is an
-- APPLICATION, so without the parentheses the application re-associates and the
-- program is silently WRONG: `f andThen (\x -> x) (Just 1)` applies `f` to
-- three arguments instead of one.
--
-- The same argument-position rule covers an operator operand (`1 + let* …`),
-- a negation operand and a record-access target — all MEASURED to parse
-- unparenthesized in the source.


main : Maybe Int
main =
    let
        secondArgument =
            f let* x = Just 1 in x

        thirdArgument =
            f 0 let* x = Just 1 in x

        operatorOperand =
            1 + let* x = Just 1 in x

        operatorInBody =
            let* x = Just 1 in x + 1

        quoteAsArgument =
            f .< a .~x. b >.
    in
    secondArgument
