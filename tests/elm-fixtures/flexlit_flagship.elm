module FlexlitFlagship exposing (main)

-- POSITIVE (O1, the flagship shape): the staged typed interpreter's twin
-- (`examples/research/staged-interp/StagedTypedGen.elm`), with the `Var` arm
-- answering a FLEX LITERAL instead of a concrete `Code τ`.  This is the exact
-- shape `TestMain`'s `typedLiftRows` row 8 pinned as the DELETE-OR-INVERT
-- boundary and `docs/staging.md`'s "two shape constraints" bullet told authors
-- to avoid.
--
-- MEASURED before the fix: `err type error at 32:13: cannot unify Bool with
-- Int` at the `Lt` arm — and that message is NOT the defect's.  A multi-index
-- GADT case cannot be joined bottom-up: the plain path unifies every branch
-- against ONE fresh result variable, the first Int-indexed branch fixes it, and
-- the Bool-indexed branch fails `Bool ~ Int`; the declaration-directed RETRY
-- then fails on the flex literal, and `orElse (\_ -> fail plainErr)` reports the
-- PLAIN path's error.  The real refusal was invisible.  (The masking is a
-- separate, still-open diagnostics defect — see label-variables.md §15.6.)
--
-- After the fix the retry SUCCEEDS, so the mask cannot arise: every branch's
-- answer discharges through its own equation, and the residual below is
-- `main`'s — `compile` applied to a `Var`, i.e. the flex-literal branch really
-- RUNS, it is not merely checked.


import Staging


type Has l t rho
    = Here : Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int
    | Add : Expr env Int -> Expr env Int -> Expr env Int
    | Lt : Expr env Int -> Expr env Int -> Expr env Bool
    | If : Expr env Bool -> Expr env a -> Expr env a -> Expr env a


compile : type env a. Expr env a -> Code a
compile e =
    case e of
        Lit n ->
            codeOfInt n

        -- THE FLEX LITERAL: `Code number`, discharged against the branch's
        -- `env ~ …`/`a ~ Int` equations and the signature's `Code a`.
        Var _ _ ->
            .[ 1 ].

        Add x y ->
            .[ (.~(compile x). + .~(compile y).) ].

        Lt x y ->
            .[ (.~(compile x). < .~(compile y).) ].

        If c t f ->
            .[ (if .~(compile c). then .~(compile t). else .~(compile f).) ].


main : Code Int
main =
    compile (Var (Label "x") Here)
