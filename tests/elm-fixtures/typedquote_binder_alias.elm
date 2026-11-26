module TypedQuoteBinderAlias exposing (main)

-- POSITIVE (L1d U2-fix, its ACCEPTANCE half): A FLEX ALIAS OF THE EQUATION
-- BODY STILL UNIFIES THROUGH `Code`.
--
-- The refusal half of the branch-result rule is pinned by
-- `typedquote_binder_branch` (a reference-established `{ x : a | b }` returned
-- where the declared rigid `env` expects the equation's row: `escaping row
-- equation`). This fixture is the OTHER direction, and nothing pinned it: the
-- result presents the equation's own row with its TAIL still a flex alias
-- (`beta := rho`, the flex→rigid tail alias), so the rebuild test must accept
-- it. The `rowgadt_*_rebuild` rows carry the equation's own variables, i.e.
-- identity — not this alias.
--
-- Green on BOTH trees (a432915 and the fix), so it pins against a FUTURE
-- OVER-FREEZE rather than for the fix: a `rebuildMatches` that also marked the
-- row's FIELD TYPE rigid, or that tested syntactic identity instead of
-- unification, would red this row while leaving every refusal row green.
--
-- Source: the U2 re-review's probe (`/tmp/rev-probes/w_alias.elm`).

type Has l t env
    = Here : Label l -> Has l t { l : t | rho }


g : type env l. Has l Int env -> Code env Int
g w =
    case w of
        Here lbl ->
            .[ .~lbl. ].


main : String
main =
    render (.[ .\( Label "q" ) -> .~( g (Here (Label "q")) ). ].)
