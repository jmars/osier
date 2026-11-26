module TypedQuoteBinderEscape exposing (main)

-- NEGATIVE (L1d U2, N6): THE §9.2 COUNTEREXAMPLE THROUGH A BINDER — STILL REFUSED.
--
-- This is typedquote_escape's shape with a LABEL BINDER around the splice. The
-- splice's value is `compile w : Code env Int`, which fixes the quote's context
-- to the signature's rigid `env`; the binder then splits it at the label `l` the
-- `Here` branch's witness refined (`env ~ { l : Int | rho }`).
--
-- The split RUNS AT THE SITE STORE, so it resolves through the branch's record
-- equation and the result is `Code rho (Int -> Int)` — a context whose tail is
-- the BRANCH-LOCAL row. The branch result is `Code env (Int -> Int)`, so the
-- tail has to be the whole rigid `env`: refused BY NAME as the escaping row.
--
-- What this row is for: the binder must not become a door around the tier_R
-- escape. A compiler that split at the BODY store (inside the quote, where the
-- branch equation is not visible) would refuse earlier for the wrong reason;
-- one that split a fresh context would accept the program and red this row.

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


compile : type env. Has l Int env -> Code env Int
compile w =
    .[ 1 ].


escape : type env l. Label l -> Has l Int env -> Code env (Int -> Int)
escape lbl w =
    case w of
        Here _ ->
            .[ .\( lbl ) -> .~(compile w). ].


main : Int
main =
    0
