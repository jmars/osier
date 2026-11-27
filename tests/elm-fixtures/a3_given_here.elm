module A3GivenHere exposing (main)

-- POSITIVE (A3 U2) — THE DICTIONARY CONSUMED INSIDE A GADT `Here` BRANCH.
--
-- The interaction the plan's §4e names: an implicit parameter whose class is
-- consumed inside a GADT branch. `Expr` is a GADT (`Here : Int -> Expr Int`), so
-- the `Here` branch pushes its equation at pattern-vs-scrutinee
-- (`Infer.unifyBranchM`) and the branch body is checked with the scrutinee's
-- index refined to `Int` — while the clause's resolved dictionary (`Has Int`,
-- resolved ONCE at the clause head, before the body) is in scope. No new rule:
-- the branch equation and the dictionary's concrete type meet in the ordinary
-- unifier.
--
-- A constraint over the GADT INDEX ITSELF (`(given Has a)` with `a` a direct
-- `Expr` argument) is NOT this row: the index is RIGID in the signature
-- (`Env.gadtIndexVars` puts it in the scheme's `bound`), so no instance can
-- unify with it and the wrong-type refusal fires — a real interaction, recorded
-- in the unit's result rather than pinned here.
--
-- WOULD FAIL: a resolution that ran after the branch (the choice is recorded
-- once, at the clause), a branch check that lost the dictionary (the use of
-- `r.get n` would not typecheck), and a table that only collected instances of
-- non-GADT modules.


type Expr a
    = Here : Int -> Expr Int
    | Other : String -> Expr String


type Has a
    = Has { get : a -> Int }


given hasInt : Has Int
hasInt =
    Has { get = \n -> n }


probe : (given Has Int) -> Expr a -> Int
probe d e =
    case e of
        Here n ->
            case d of
                Has r ->
                    r.get n

        Other _ ->
            0


main : Int
main =
    probe hasInt (Here 42) + probe hasInt (Other "x")
