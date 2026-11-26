module LetgenAliasLaunder exposing (main)

-- NEGATIVE (rank-2 U0, finding F0-b / the t6 shape): the UNSIGNATURED twin of
-- letgen_rigid_launder — a flexible variable laundered through a `let` alias.
--
-- With no signature `x` is a plain flexible variable, so there is no rigid set
-- to consult: the fix this row pins is the ALIAS-AWARE avoid-set (a
-- lambda-bound parameter's scheme is `monoScheme (TVar v)` and `v`'s
-- substitution image is `x`'s variable, which the un-zonked read cannot see).
-- `y` must stay monomorphic, so `y + 0` fixes it to a number and `y == "s"`
-- is refused.
--
-- Control (no `let`): the same refusal.
--
-- Measured verdict (U0; the position moves with this comment):
-- `err type error at <pos>: cannot unify Int with String`.
--
-- Pinned substring: `cannot unify Int with String`.

use x =
    let y = x in ( String.fromInt (y + 0), y == "s" )


main =
    use 7
