module TypedQuoteBadsplice exposing (main)

-- NEGATIVE (H2 oracle E): the SPLICE RULE. A hole `.~e.` requires `e : Code τ'`
-- and the hole then has type τ'; splicing a plain number is refused by the
-- unifier, not silently accepted as text.

main : Code Int
main =
    .[ .~5. ].
