module LabelenvTwolabels exposing (main)

-- NEGATIVE (D4b N8): TWO DISTINCT RIGID LABELS over one `env`.
--
-- `Var2` carries two witnesses, so the branch pushes TWO record equations on the
-- same rigid `env` whose head labels are two DISTINCT rigid label skolems
-- (`l`, `l2`). Nothing equates them, so `getField lbl r` (whose wanted label IS
-- `l`) must stay refused: the re-unify meets the second equation's label and
-- fails. The fix deliberately does NOT compare labels modulo the store — §2's
-- measurement showed D4's program needs no label rule (its one label is a
-- single variable joined by a flex alias), and this shape SHOULD refuse.
--
-- A compiler that tried every equation, or that committed a rigid label, would
-- accept it.
--
-- Pinned substring: `cannot be unified with {a:Int| b}`.

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var2 : Label l -> Has l Int env -> Has l2 Int env -> Expr env Int


eval : type env. Expr env Int -> env -> Int
eval e r =
    case e of
        Lit n ->
            n

        Var2 lbl w w2 ->
            case w of
                Here _ ->
                    case w2 of
                        Here _ ->
                            getField lbl r


main : String
main =
    "0"
