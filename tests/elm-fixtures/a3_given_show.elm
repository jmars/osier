module A3GivenShow exposing (main)

-- POSITIVE (A3 U2) — A SHOW-LIKE INSTANCE, RESOLVED AT THE CLAUSE AND RUN.
--
-- `given showInt : Show Int` is an INSTANCE DECLARATION: the marker makes the
-- declaration a row of the instance table (the signature `Show Int` is the
-- class constraint), while the value itself stays the ordinary dictionary it
-- names (`Show { show = … }`). `render : (given Show a) -> a -> String` is a
-- USE SITE: its first parameter is the IMPLICIT parameter, and at the clause
-- (`inferClause`) the constraint is resolved ONCE against the scoped table —
-- the unit's own `given` declarations, then bare-exposed imports, then the
-- implicit Prelude — which here holds exactly one `Show` instance, so the
-- resolution succeeds and records its choice (`CheckedUnit.givenChoices`; the
-- TestMain `a3GivenU2Rows` rows read it).
--
-- The dictionary is an ORDINARY ARGUMENT (v1, plan §6): the clause's pattern
-- list spells the binder, and the call site passes `showInt` explicitly until
-- U3 inserts the resolved instance at each call. Nothing here needs a new
-- runtime construct — the dictionary is an assoc-list record like any other.
--
-- WOULD FAIL: a resolution that refused a unique candidate (no positive), one
-- that picked a DIFFERENT instance (the printed value would be another
-- dictionary's), a table that never collected the `given` declaration (the
-- `no instance for A3GivenShow.Show a` refusal), and a converter that left the
-- `$given` marker in the clause's types (the binder would not unify with the
-- dictionary at the call site).


type Show a
    = Show { show : a -> String }


given showInt : Show Int
showInt =
    Show { show = \n -> String.fromInt n ++ "!" }


render : (given Show a) -> a -> String
render d x =
    case d of
        Show r ->
            r.show x


main : String
main =
    render showInt 7
