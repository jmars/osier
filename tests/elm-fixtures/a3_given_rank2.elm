module A3GivenRank2 exposing (main)

-- NEGATIVE (A3 U2) — A RANK-2 BINDER INSIDE THE CONSTRAINT, REFUSED BY NAME.
--
-- `(given Show (type a. a -> a))` is a constraint whose CLASS ARGUMENT is a
-- nested `type` binder. A2's position rule (`Env.mispositioned`) admits a binder
-- only in a function's ARGUMENT position, and a constraint's own annotation is a
-- class application's argument — never a domain — so the binder is refused
-- there, at its own node, BEFORE the instance table is consulted. The two
-- surface rules compose: A3's legal seat does not widen A2's.
--
-- Pinned substring: `a `type` binder is allowed only in a function's argument
-- position`.

type Show a
    = Show { show : a -> String }


given showInt : Show Int
showInt =
    Show { show = \n -> "int" }


use : (given Show (type a. a -> a)) -> Int
use d =
    0


main : Int
main =
    0
