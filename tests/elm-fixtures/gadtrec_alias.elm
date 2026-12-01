module GadtrecAlias exposing (main)

-- A4 PATTERN SEATS — the ALIAS spelling of the same S1 hole, and the reason the
-- refusal is stated as "the result must be the type it belongs to" rather than
-- "not a bare record".
--
-- BEFORE (MEASURED on 77e5312): `type alias R = { f : Int }` + `type T = Mk :
-- Int -> R` also COMPILED and DIED `non-exhaustive case` rc=1. `Mk` is a GADT
-- constructor of `T`, not `R`'s constructor, so the alias table (which keys `R`
-- -> [ f ]) does not know it; the arm kept the ADT tag test and no record
-- satisfied it. A blanket "declare a type alias for the result" remedy would
-- therefore leave the class open — the alias has to be the thing whose OWN
-- constructor the pattern names.
--
-- AFTER: refused at the declaration by the same named sentence
-- (`Env.firstForeignCtorResult`): the result's head `R` is not the declared
-- type `T`.
--
-- REDS: accepting this (the compile-then-die class), or a rule that only
-- rejects a literal `Record` annotation and lets the alias spelling through.


type alias R =
    { f : Int }


type T
    = Mk : Int -> R


peek : R -> Int
peek r =
    case r of
        Mk v ->
            v


main : String
main =
    String.fromInt (peek { f = 7 })
