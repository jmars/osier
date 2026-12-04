module A3GivenWildcard exposing (main)

-- NEGATIVE (A3 U4) — THE WILDCARD-IMPORT ESCAPE, PINNED (the U2 review's
-- should-fix; plan §10-ii).
--
-- The instance `showLib : Show Int` lives in `a3_given_wildcardlib` and is
-- exposed BY NAME there. This module imports it with `exposing (..)` — the
-- wildcard form — and the resolver's candidate set is built from the imports'
-- EXPLICITLY bare-exposed names (`Infer.importedInstances`, which answers `[]`
-- for a wildcard or absent exposing list). So `showLib` is NOT a candidate and
-- the constraint has no instance:
--
--     err type error at 38:1: cannot unify a with A3GivenWildcard.Show a
--
-- MOVED by P0_BARE's fail-closed value arm (MEASURED before and after): the
-- refusal used to be the missing instance, and it is now the KIND refusal of
-- the self-qualified class name — `exposing (..)` does not populate the bare
-- type tables (TODOS 2026-11-24 (9)), so `Show` is emitted as
-- `A3GivenWildcard.Show`, which no arity table keys, and the value arm no
-- longer admits a name it cannot measure. The row's property survives (refused,
-- never a silently chosen instance); the missing-instance refusal itself is
-- pinned by `a3_given_none`. Lifting the wildcard limitation moves this back.
--
-- THE SOUND DIRECTION, and that is the whole point of the row: the outcome is a
-- REFUSAL — the missing instance before the fail-closed arm, the class name's
-- kind refusal now — never a silently chosen wrong one. A regression that let
-- a wildcard import populate the candidate table — or one that dropped the
-- `no instance` refusal altogether — would pass every other A3 row, because
-- every other row names its instance explicitly (`exposing (Show(..),
-- showLib)`, the ambiguity row's shape).
--
-- THE CONTRAST IS MEASURED, not assumed: the same program with the import
-- written `exposing (Show(..), showLib)` compiles and prints `"lib"` (U2's
-- probe; the class constructor is what the wildcard form DOES bring into
-- scope, which is why the `case` below parses and typechecks far enough to
-- reach the resolution).
--
-- THIS ROW MOVES when the M3 wildcard-import limitation is lifted (TODOS
-- 2026-11-24 (9): `import X exposing (..)` does not populate the bare tables).
-- It is pinned as a limitation with teeth, not as a feature: a fix makes it
-- red, deliberately, in the same way `rank2_openbinder_neg` pins a one-way
-- door.

import A3GivenWildcardlib exposing (..)


render : (given Show a) -> a -> String
render d x =
    case d of
        Show r ->
            r.show x


main : String
main =
    render 7
