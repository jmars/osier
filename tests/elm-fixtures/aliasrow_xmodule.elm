module AliasrowXmodule exposing (main)

-- A5 P1 CROSS-MODULE ROW-ALIAS PROBE, THE KNOWN FALSE REJECT (handoff-alias-row
-- soundness, the review's nice-to-have), pinned as a compile_error2 on purpose.
-- The alias imported from AliasrowXmoduleOther has no kinds entry — the table is
-- per-file — so its row generic stays KType and the connected tail is ill-kinded:
-- a LOUD refusal (`cannot unify a with {| a}`) of a sound program, which pristine
-- osier compiled (loosely: the same hole, cross-module). A5's interface work has
-- this row to flip.

import AliasrowXmoduleOther exposing (..)


f : AliasrowXmoduleOther.State rho -> Int
f rec =
    rec.n


main : String
main =
    String.fromInt (f { n = 3 })
