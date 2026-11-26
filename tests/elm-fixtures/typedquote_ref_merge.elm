module TypedQuoteRefMerge exposing (main)

-- POSITIVE (L1d U2): TWO REFERENCES' CONTEXTS MERGE.
--
-- The inner quote references TWO labels — `x` and `y` — so its context is the
-- row `{ x : Int, y : Int | b }`: the first reference binds the fresh context
-- to `{ x : Int | b1 }`, the second unifies that open row with `{ y : Int | b2 }`,
-- and the row unifier merges them (two open rows with different literal heads,
-- both tails flex — MEASURED). The inner binder removes `y`, leaving `{ x :
-- Int }`; the outer quote splices the value, so the OUTER context is `{ x : Int
-- }`; the outer binder removes `x` and `render` takes the closed result.
--
-- The residual is `(\x -> (\y -> x + y))` — the flagship's two-variable shape,
-- produced here by a program whose only tokens are the label terms the binders
-- name. A compiler that made the context a LABEL SET (no row unification) could
-- not merge the two references, and one whose splice did not carry the context
-- through would leave the outer quote open and red the row at `render`.

main : String
main =
    render (.[ .\( Label "x" ) -> .~( .[ .\( Label "y" ) -> .~(Label "x"). + .~(Label "y"). ]. ). ].)
