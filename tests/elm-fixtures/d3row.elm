module D3Row exposing (main)

-- D3b — THE ADT-LEVEL KIND FIX (docs/research/label-variables.md §13.1.4).
--
-- `env` is a ROW parameter: `Let` spells it at a record-tail position
-- (`{ k : Int | env }`), so the ADT's declaration makes it `KRow` in EVERY
-- constructor. Before the fix `Lit`'s `env` fell through to the default result
-- and was kinded `KType`, so `Let … (Lit …)` unified a row variable with a value
-- type variable and was refused `cannot unify a with a (kind mismatch: a row
-- variable vs a value type variable)`.
--
-- The program is the DSL the refusal was recorded on, RUN: each `Let` extends
-- the environment and the body is a literal, so the value is the sum of the
-- bound literals (7 + 5 + 3).


type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int
    | Let : Label k -> Expr env Int -> Expr ({ k : Int | env }) a -> Expr env a


eval : type env a. Expr env a -> Int
eval e =
    case e of
        Lit n ->
            n

        Var _ _ ->
            0

        Let _ n body ->
            eval n + eval body


prog : Expr {} Int
prog =
    Let (Label "y") (Lit 7) (Let (Label "z") (Lit 5) (Lit 3))


main : Int
main =
    eval prog
