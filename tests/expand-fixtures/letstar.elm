module Letstar exposing (main)

import Maybe exposing (andThen, map2)

-- THE OPERAND MATRIX for `let*`: the desugared form is
-- `andThen (\p -> body) <operand>`, so the operand is a FUNCTION ARGUMENT and
-- every non-atom operand shape must come back parenthesized. The body is a
-- lambda body and must NOT be (it extends to the closing parenthesis).


main : Maybe Int
main =
    let
        atomName =
            let* n = value in n

        literal =
            let* n = 1 in n

        application =
            let* n = f 1 2 in n

        operatorApplication =
            let* n = 1 + 2 in n

        ifBlock =
            let* n = if True then Just 1 else Nothing in n

        caseBlock =
            let* n =
                case value of
                    Just v ->
                        v

                    Nothing ->
                        0
            in
            n

        lambda =
            let* n = (\x -> x) 1 in n

        negation =
            let* n = -1 in n

        recordLiteral =
            let* n = { field = 1 } in n

        recordAccess =
            let* n = record.field in n

        listLiteral =
            let* n = [ 1, 2 ] in n

        tupleLiteral =
            let* n = ( 1, 2 ) in n

        alreadyParenthesized =
            let* n = (f 1) in n

        multilineOperand =
            let* n =
                f
                    1
                    2
            in
            n

        multilineBody =
            let* n = value in
            case n of
                Just v ->
                    v

                Nothing ->
                    0
    in
    atomName
