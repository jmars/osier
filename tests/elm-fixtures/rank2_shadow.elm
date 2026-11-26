module Rank2Shadow exposing (main)

-- NEGATIVE (RANK-2 U2) — NO SHADOWING, by name.
--
-- The binder's `a` is ALSO the enclosing annotation's `a` (`... -> a -> a`).
-- The converter's name map is first-use-wins and GLOBAL (`Ctx.vars`), so it
-- cannot tell a shadowed `a` from the outer one: converting this would equate
-- the binder's variable with the argument's, and the polytype would silently be
-- something the program did not write. Refused by name instead.
--
-- Pinned substring: `a nested `type` binder may not reuse a name that is used
-- elsewhere in the same annotation (no shadowing)`.


use : (type a. a -> a) -> a -> a
use g x =
    x


main : Int
main =
    0
