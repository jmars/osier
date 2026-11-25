module Labelenvget exposing (main)

-- D4b — THE USE-SITE RECORD DISCHARGE (docs/research/label-variables.md
-- §13.2.4, R-APP-RECORD-DISCH).
--
-- `eval`'s `env` is the SIGNATURE's generic type variable (a rigid skolem), and
-- the `Here` branch's witness refines it: `env ~ { l : Int | rho' }`. The body
-- then reads `getField lbl r` where `r : env` — the record type lives in the
-- equation STORE, not in the substitution, so before the fix the use was
-- refused `type variable a is rigid (from the signature) and cannot be unified
-- with {a:b| c}`. The discharge re-checks the two sides of the application with
-- `env` one-way replaced by the equation's body and its free variables FROZEN
-- (rigid), so only the wanted side's own fresh variables bind.
--
-- Two different labels over ONE record, so the read is genuinely dynamic: a
-- compiler that answered a wrong field (or the first field) moves the sum.

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int


eval : type env. Expr env Int -> env -> Int
eval e r =
    case e of
        Lit n ->
            n

        Var lbl w ->
            case w of
                Here _ ->
                    getField lbl r


env : { x : Int, y : Int }
env =
    { x = 41, y = 1 }


ex1 : Expr { x : Int, y : Int } Int
ex1 =
    Var (Label "x") (Here (Label "x"))


ex2 : Expr { x : Int, y : Int } Int
ex2 =
    Var (Label "y") (Here (Label "y"))


main : String
main =
    String.fromInt (eval ex1 env + eval ex2 env + eval (Lit 10) env)
