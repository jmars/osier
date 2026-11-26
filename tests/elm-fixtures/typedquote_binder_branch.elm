module TypedQuoteBinderBranch exposing (main)

-- NEGATIVE (L1d U2-fix, the review's BLOCKER): A REFERENCE-ESTABLISHED CONTEXT
-- CANNOT ESCAPE A BRANCH THROUGH THE RESULT.
--
-- The quote's context is established by the REFERENCE `.~(Label "x").`, i.e.
-- `{ x : a | b }` — a field and a FLEX tail — while the declared result is the
-- signature's rigid `env`, refined by the `Here` branch to `{ l : Int | rho }`.
-- The plain result unify fails on the rigid `env`; the declaration-directed
-- RETRY then asks `rebuildMatches` whether the presented row IS the equation's
-- refinement re-built. It is NOT: a different label is a domain change.
--
-- A `rebuildMatches` that tests the equation body UNFROZEN lets the row
-- unifier push `x` into the equation's flex tail and accept — and the program
-- then renders `"(\q -> x)"`, an identifier bound by nothing in a
-- type-checked residual (MEASURED: /tmp/l1du2rev/u2_lie_binder.elm).
--
-- The row pins the ESCAPE rule's refusal at the branch result. A compiler that
-- froze nothing here accepts the program and reds the row; one that refused
-- the reference instead reds the `not` half of the TestMain row (the
-- reference is legitimate — it is what establishes the context).

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


f : type env l. Label l -> Has l Int env -> Code env (Int -> Int)
f lbl w =
    case w of
        Here _ ->
            .[ .\( lbl ) -> .~(Label "x"). + 1 ].


main : String
main =
    render (.[ .\( Label "q" ) -> .~( f (Label "q") (Here (Label "q")) ). ].)
