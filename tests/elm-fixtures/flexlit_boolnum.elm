module FlexlitBoolnum exposing (main)

-- NEGATIVE (O1, MUST STAY RED): a `number` answer at a `BOOL`-indexed branch.
-- The twin of `flexlit_string` with the other non-numeric index, and the same
-- soundness property: the discharge routes the pair through `bindVar`'s
-- `propagate`, which refuses `number ~ Bool`.
--
-- MEASURED: `err type error at 10:1: cannot unify number with a` — the plain
-- path's error again (see `flexlit_string`'s comment: the retry's own words,
-- `cannot unify number with Bool`, are not what is reported).  This is also the
-- shape the doc's "Bool arm with a NUMBER answer" oracle names.


type E a
    = I : E Int
    | B : E Bool


pick : type a. E a -> a
pick e =
    case e of
        I ->
            1

        B ->
            2


main : Int
main =
    pick I
