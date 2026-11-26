module LetgenRigidLaunder exposing (main)

-- NEGATIVE (rank-2 U0, finding F0-a / the w5 shape): a RIGID locally-abstract
-- variable laundered through a `let` alias.
--
-- `x : a` is rigid here (the signature's `type a.` is instantiated rigid while
-- the body is checked), so `y + 0` and the `y` handed to `++` must both be
-- refused: one variable cannot be a number and a String.  A let-generalization
-- that quantifies a RIGID variable (the avoid-set consulted neither the
-- unifier's rigid set nor the alias's zonked image) accepts this and the native
-- binary prints the Int where the String pointer is expected.
--
-- Control (no `let`, the same use twice): the same refusal.
--
-- Measured verdict (U0; the position moves with this comment):
-- `err type error at <pos>: cannot unify number with a`.
--
-- Pinned substring: `cannot unify number with a`.

use : type a. a -> String
use x =
    let y = x in String.fromInt (y + 0) ++ "|" ++ y


main : String
main =
    use 7
