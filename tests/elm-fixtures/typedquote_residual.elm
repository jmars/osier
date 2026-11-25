module TypedQuoteResidual exposing (main)

-- POSITIVE (H2 oracle C, the EMIT half): a residual SPLICED where its index
-- type is expected, and the emitted text run natively.
--
-- `Leaf` carries a `Code Int` — the only way v1 can put a VALUE's text into a
-- template is to quote it at the site (`.[ 1 ].`), because a splice demands
-- `Code τ'` and the text route has no `Int -> Code Int` producer. `compile`
-- then splices each residual at the position its index names: `Leaf c` splices
-- a `Code Int` where an Int is expected, `Sum` splices two `Code Int`s into the
-- operands of `+`. The printed answer is the residual source
-- `(1) + ((2) + (3))` — the type-safety story and the text route together.

import Staging


type Tree a
    = Leaf : Code Int -> Tree Int
    | Sum : Tree Int -> Tree Int -> Tree Int


compile : Tree a -> Code a
compile t =
    case t of
        Leaf c ->
            .[ .~c. ].

        Sum l r ->
            .[ (.~(compile l).) + (.~(compile r).) ].


main : Code Int
main =
    compile (Sum (Leaf .[ 1 ].) (Sum (Leaf .[ 2 ].) (Leaf .[ 3 ].)))
