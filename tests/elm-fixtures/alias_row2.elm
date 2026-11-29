module AliasRow2 exposing (main)

-- KNOWN FALSE REJECT (A4 U0): a ROW-TAIL alias of a row-tail alias.
-- `Named r = { name : String | r }` then `Named2 r = Named r` is a sound
-- program, and the checker refuses it with `cannot unify a with {| a}` — the
-- D2 class, the IN-MODULE twin of the `aliasrow_xmodule` row (which pins the
-- same message reached through an import). NOT fixed by A4 U0's two alias
-- fixes and deliberately left standing: the row tail is expanded through
-- `Rep.zonk`'s row-splice, which cannot splice a sentinel the outer alias has
-- not substituted yet. Pinned so the day it is fixed is visible.
type alias Named r = { name : String | r }


type alias Named2 r = Named r


greet : Named2 r -> String
greet p =
    "hi " ++ p.name


main : String
main =
    greet { name = "ada", age = 36 }
