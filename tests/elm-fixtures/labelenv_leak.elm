module LabelenvLeak exposing (main)

-- NEGATIVE (D4b N6): THE REFINED RECORD RETURNED — the RESULT rule still holds.
--
-- The `Here` branch hands `r : env` to `sameTail : { x : Int | rho } -> { x :
-- Int | rho }` (a use the new discharge licenses) and RETURNS the result at a
-- signature row variable `{ x : Int | rho_sig }`. Discharging at the USE must
-- not turn into a discharge at the RESULT: the branch's refinement of `env`
-- would escape the branch, which is the row-escape rule (`tier_R`'s seat).
--
-- A compiler that made the equation readable by `unifyResultM` too (or that
-- bound `env` during the use re-check) accepts this.
--
-- Pinned substring: `cannot be unified with {a:Int| b}`.

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int


sameTail : { x : Int | rho } -> { x : Int | rho }
sameTail r =
    r


leak : type env rho_sig. Expr env Int -> env -> { x : Int | rho_sig }
leak e r =
    case e of
        Lit _ ->
            { x = 0 }

        Var lbl w ->
            case w of
                Here _ ->
                    sameTail r


main : Int
main =
    0
