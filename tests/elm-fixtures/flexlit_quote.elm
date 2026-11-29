module FlexlitQuote exposing (main)

-- POSITIVE (O1, the minimal typed-quote reproducer): the PLAIN literal shape
-- with the literal inside a TYPED QUOTE.  `.[ 1 ].` is `Code Λ number` (the
-- body's type is the flex `number`), so the branch's result unify against the
-- signature's rigid `Code a` meets `number ~ a` — the same `FlexConflict` the
-- no-quote `flexlit_int` row meets, reached through the quote.
--
-- MEASURED before the fix: `err type error at 13:1: cannot unify number with a`.
-- The flagship's masked form (`flexlit_flagship`) reports the OTHER mask,
-- `cannot unify Bool with Int`, because a multi-index case's plain path is what
-- gets reported when the retry fails; this row is the minimal shape where the
-- real refusal is the one on screen.
--
-- `core-libs/Staging.elm` must be in the source group (the `stagerow` shape):
-- without it the desugar's `Staging.quote` is `unknown name` and masks the type
-- error.


import Staging


type E a
    = I : E Int
    | J : E Int


pick : type a. E a -> Code a
pick e =
    case e of
        I ->
            .[ 1 ].

        J ->
            .[ 2 ].


main : Code Int
main =
    pick I
