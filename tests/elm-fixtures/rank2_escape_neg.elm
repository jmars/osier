module Rank2EscapeNeg exposing (main)

-- NEGATIVE (RANK-2 U2) — THE ESCAPE CHECK.
--
-- The argument's lambda `\z -> y z` applies the ENCLOSING lambda's parameter
-- `y` (a monomorphic variable, `monoScheme (TVar u)`) to `z`, whose type is the
-- skolem. Unifying `u` with the skolem therefore stores the skolem in `u` — an
-- OUTER variable that outlives the argument check. After the skolems are
-- un-marked, `y` would be usable at a type nobody checked, so the check refuses.
--
-- The two halves of the check are both needed and both are here: `u` is a var
-- IN SCOPE (`ctx.locals`) that was still UNBOUND when the substitution was
-- snapshotted, so only the scope walk sees it; a var that was already a
-- substitution KEY is caught by the zonked-entry walk.
--
-- THE SOUND SHAPES THIS MUST NOT REFUSE (both measured, both ACCEPTED):
-- `let y = \x -> x in use (\z -> y z)` — `y` is GENERALIZED there, so each use
-- instantiates it and no skolem reaches an outer binding; and `outer g = use g`
-- (a rank-2 parameter passed along). Pinned substring:
-- `the polymorphic argument's type variable escapes its argument`.


use : (type a. a -> a) -> String
use g =
    String.fromInt (g 1) ++ "|" ++ g "x"


main : String
main =
    (\y -> use (\z -> y z)) (\x -> x)
