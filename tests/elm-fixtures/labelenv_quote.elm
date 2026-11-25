module LabelenvQuote exposing (main)

-- NEGATIVE (D4b N9): THE TYPED-QUOTE BOUNDARY — the use-discharge sits BEHIND
-- the ambient store (§9.3's staging rule, `codeTierR_forces_escape`).
--
-- The template `.[ getField lbl r ].` is inferred with the store SWAPPED to the
-- AMBIENT one (the store as it was before the branch), so the branch's record
-- equation on `env` is not visible inside it: the quote's body needs the
-- branch-local refinement and is refused BY NAME.
--
-- The row must name `CodeResult tier_R`, NOT the unifier's rigid message: a
-- discharge that read the LIVE store inside a template would accept the quote
-- and let a branch fact escape into staged code. The clean twin (`.[ r.y ].` in
-- the same branch) is `typedquote_clean`.
--
-- The row compiles core-libs/Staging.elm beside this file (the desugar names
-- `Staging.quote`); pinned substring: `CodeResult tier_R`.

type Has l t rho
    = Here : Label l -> Has l t { l : t | rho }


type Expr env a
    = Lit : Int -> Expr env Int
    | Var : Label l -> Has l Int env -> Expr env Int


eval : type env. Expr env Int -> env -> Code Int
eval e r =
    case e of
        Lit n ->
            .[ n ].

        Var lbl w ->
            case w of
                Here _ ->
                    .[ getField lbl r ].


main : Int
main =
    0
