module LabelenvWildcard exposing (main)

-- NEGATIVE (D4b N7): THE WILDCARD SIBLING — the escape shape with no signature.
--
-- Same `sameTail r` as `labelenv_leak`, but the result is an UNCONSTRAINED
-- `{ x : Int }` and the `Here` branch has a `_ -> { x = 1 }` sibling, so the
-- branch result flows through a shared result variable instead of a signature
-- row. The refined tail must still be refused: the use-discharge licenses the
-- READ, never the return.
--
-- A compiler that let the re-unify BIND the body's tail (no freeze) accepts the
-- `Here` arm and then meets the wildcard arm at the same result variable — the
-- measured prototype v1 refused it only by leaking a `$<id>` label
-- (`missing field $10`), which the `$`-guard in TestMain pins against.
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


leak : Expr env Int -> env -> { x : Int }
leak e r =
    case e of
        Lit _ ->
            { x = 0 }

        Var lbl w ->
            case w of
                Here _ ->
                    sameTail r

                _ ->
                    { x = 1 }


main : Int
main =
    0
