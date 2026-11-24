module Letplus exposing (main)

import Maybe exposing (andThen, map2)

-- MULTI-BINDING `let+ … and+`: ONE replacement carries both binders in one
-- lambda and both operands as arguments — `map2 (\a b -> body) e1 e2`. The
-- second operand is the one a `map`-only desugar would drop, so both operand
-- positions are exercised, atom and non-atom.


main : Maybe Int
main =
    let
        atoms =
            let+ p = Just 1 and+ q = Just 2 in p + q

        firstOperandNonAtom =
            let+ p = f 1 and+ q = Just 2 in p + q

        secondOperandNonAtom =
            let+ p = Just 1 and+ q = f 1 2 in p + q

        bothOperandsNonAtom =
            let+ p = if cond then Just 1 else Nothing and+ q = (\x -> x) 2 in p + q

        multilineOperands =
            let+ p =
                f
                    1
             and+ q =
                g
                    2
             in
            p + q

        nestedBody =
            let+ p = Just 1 and+ q = Just 2 in let* r = Just 3 in p + q + r
    in
    atoms
