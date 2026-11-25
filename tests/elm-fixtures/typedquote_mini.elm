module TypedQuoteMini exposing (main)

-- POSITIVE (H2 oracle C): THE TYPED STAGED INTERPRETER, in the shape the plan
-- names — a 2-constructor GADT DSL and `compile : Expr a -> Code a` built from
-- typed quotes and splices. What this row proves is the CHECKER half end to end:
-- each branch's quote is typed at the AMBIENT store, each splice's `Code τ'`
-- index determines the hole's type, and the branch RESULT unifies `Code Int`
-- with the signature's `Code a` through the branch's own type equation (the
-- classic GADT result discharge) — no hook, no re-check of emitted text.
--
-- THE RESIDUAL TEXT, and the v1 limit it shows: a template quotes SOURCE, so
-- the `Lit` branch's `.[ n ].` emits the BINDER'S NAME, not the Int it stands
-- for ("(n) + ((n) + (n))" for this tree). Rendering a value INTO a template is
-- H3's AST-building; v1's text route can only carry text through a splice. The
-- sibling fixture `typedquote_residual` carries the leaf as a `Code Int` and
-- prints a real residual, which is the shape a v1 generator can actually use.

import Staging


type Expr a
    = Lit : Int -> Expr Int
    | Add : Expr Int -> Expr Int -> Expr Int


compile : Expr a -> Code a
compile e =
    case e of
        Lit n ->
            .[ n ].

        Add x y ->
            .[ (.~(compile x).) + (.~(compile y).) ].


main : Code Int
main =
    compile (Add (Lit 1) (Add (Lit 2) (Lit 3)))
