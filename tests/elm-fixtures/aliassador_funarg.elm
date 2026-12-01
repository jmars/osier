module AliassadorFunarg exposing (main)

-- A4 PATTERN SEATS — THE SOUNDNESS ROW. Before the seat this program COMPILED
-- and then DIED at runtime: `err` nothing, the binary printed
-- `non-exhaustive case` and exited rc=1 (MEASURED on the base build, both
-- arms). A `use (W v) = v` argument pattern is lowered as a case, the alias
-- arm's test was `MVector` + `MTagEq "W"` on a record value, and the tests
-- never passed — so a program whose only arm structurally matches always
-- failed the match.
--
-- After the seat the arm binds the record's `f` field with no test, and this
-- must PRINT 3 (a silent runtime death here is the failure).


type alias W =
    { f : Int }


use : W -> Int
use (W v) =
    v


main : String
main =
    String.fromInt (use { f = 3 })
