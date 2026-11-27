module A3GivenAmbig exposing (main)

-- NEGATIVE (A3 U2) — AMBIGUITY, REFUSED BY NAME, LISTING BOTH MODULES.
--
-- The unit's scoped table holds TWO `Show Int` instances: its own `showLocal`
-- and `a3_given_ambiglib`'s `showLib`, bare-exposed by the import. The
-- constraint `Show a` has a FLEX `a`, so BOTH candidates unify with it — the
-- plan's uniqueness-per-resolution rule (White/Bour/Yallop §2.2: "the module
-- returned by resolution to be unique") requires exactly one, so resolution
-- refuses at the CONSTRAINT's own node and names every candidate's module in
-- table order (self first, then the import).
--
-- Ambiguity refusals are ADMITTED INCOMPLETE (primary §2.2, plan §10-iii):
-- over-refusal is the documented price, never a soundness hole.
--
-- Pinned substring: `ambiguous instance for A3GivenAmbiglib.Show a:
-- A3GivenAmbig, A3GivenAmbiglib`.

import A3GivenAmbiglib exposing (Show(..), showLib)


given showLocal : Show Int
showLocal =
    Show { show = \n -> "local" }


render : (given Show a) -> a -> String
render d x =
    case d of
        Show r ->
            r.show x


main : String
main =
    render showLocal 7
