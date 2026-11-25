module LabelenvNoeq exposing (main)

-- NEGATIVE (D4b N1): the SAME program with the `Here` case REMOVED.
--
-- `Var lbl _ -> getField lbl r` never matches the witness, so the branch pushes
-- no equation on `env` and there is nothing to discharge: the refusal must stay
-- the historical one. A compiler that licensed the read from the SHAPE of the
-- signature (or from any record-shaped variable) would accept this.
--
-- Pinned substring: `is rigid (from the signature) and cannot be unified with
-- {a:b| c}` — the message main d0912eb answered (the discharge changes it only
-- where an equation exists).

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int


eval : type env a. Expr env a -> env -> a
eval e r =
    case e of
        Lit n ->
            n

        Var lbl _ ->
            getField lbl r


main : Int
main =
    0
