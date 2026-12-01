module AliassadorWild exposing (main)

-- A4 PATTERN SEATS — THE DEAD-ARM ROW. The alias arm comes FIRST and a
-- wildcard arm follows it. Before the seat the alias arm was DEAD CODE (its
-- test never matched a record) and the program printed 99, the wildcard's
-- answer; a `case` that silently skips an arm is worse than one that refuses.
--
-- After the seat the alias arm is REACHABLE and wins: this must print 3, and
-- it prints 99 the moment the arm stops matching.


type alias W =
    { f : Int }


use : W -> Int
use w =
    case w of
        W v ->
            v

        _ ->
            99


main : String
main =
    String.fromInt (use { f = 3 })
