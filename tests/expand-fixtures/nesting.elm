module Nesting exposing (main)

import Maybe exposing (andThen, map2)
import Staging

-- INNERMOST-FIRST: a construct inside another construct's part must be
-- expanded BEFORE the outer replacement's text exists, or the outer slice
-- carries the inner construct through unexpanded (and real elm then refuses the
-- output). The three nesting positions are the ones the parts give: the body
-- (a lambda body), the operand (a function argument) and a splice's expression.


main : Maybe Int
main =
    let
        chain =
            let* a = Just 1 in let* b = Just 2 in a + b

        nestedInOperand =
            let* a = (let* b = Just 1 in b) in a

        nestedInBody =
            let* a = Just 1 in
            let+ p = Just 2 and+ q = Just 3 in
            a + p + q

        nestedInIfBranch =
            let* a = if cond then (let* b = Just 1 in b) else Nothing in a

        quoteInOperand =
            let* s = .< a .~x. b >. in s

        quoteInSplice =
            .< before .~(let* a = Just 1 in a). after >.

        letStarInSplice =
            let* s = .< x .~(f (let* a = Just 1 in a)). y >. in s
    in
    chain
