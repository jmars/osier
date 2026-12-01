module AliassadorAs exposing (main)

-- A4 PATTERN SEATS — THE IRREFUTABLE `as` INSIDE A FIELD BIND. `(v as x)` is an
-- irrefutable pattern: it makes the field's own value visible under a second
-- name, so it needs NO second test, and the pattern path a field bind already
-- carries (`VField path field`) is exactly the value both names must bind.
-- Before this seat the pattern compiler refused it with the "carries no tag to
-- test, so its pattern can only BIND a field, never nest a pattern in it"
-- sentence, which is the right wall for a REFUTABLE sub-pattern (`C (Just v)`,
-- the `aliassador_nest` row) and the wrong one for `as`.
--
-- Unlike `aliassador_nest` this row must PRINT, and it pins WHICH value the
-- binder gets: `x` is the FIELD (`f`), not the whole record — the type checker
-- enforces that here, so a binder wired to the record would not compile, and a
-- binder wired to nothing (the dead-arm class) would answer 0.
--
-- REDS: refusing `as` in a field (the pre-seat behaviour), binding `x` to the
-- record, or emitting no field read at all.


type alias P =
    { f : Int
    , g : Int
    }


peek : P -> Int
peek p =
    case p of
        P (v as x) w ->
            v + x + w

        _ ->
            0


main : String
main =
    String.fromInt (peek { f = 3, g = 4 })
