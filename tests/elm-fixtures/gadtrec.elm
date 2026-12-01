module Gadtrec exposing (main)

-- A4 PATTERN SEATS — the GADT bare-RECORD result, the review's S1 falsifier.
--
-- BEFORE (MEASURED on 77e5312, native AND interp): the checker ACCEPTED this
-- declaration (`Env.ctorScheme` converts any per-ctor result annotation) and
-- `Type/Exhaustive`'s name-free `PCon`-over-a-record-column rule kept the arm
-- (`Exhaustive.elm:434`), so coverage said exhaustive — but `Mk` is not in the
-- alias table (it is not a record ALIAS's constructor), so the lowering emitted
-- the ADT tag test (`MVector` + `MTagEq "Mk"`), which no record value satisfies:
-- the program compiled and DIED `non-exhaustive case` rc=1 (and with a `_ -> 0`
-- arm the record SKIPS the `Mk` arm — the dead-arm class).
--
-- AFTER: a constructor's per-ctor result must be headed by the type it belongs
-- to (`Env.firstForeignCtorResult`, the unit door). A record — literal or
-- through an alias — carries no tag for the lowering to test, so this is
-- refused BY NAME instead of compiling into a runtime death. The record pattern
-- seat is the ALIAS's own constructor: `type alias R = { f : Int }` +
-- `case r of R v -> v` (`aliassador_*`).
--
-- REDS: accepting this program again (the soundness hole), or refusing it with
-- the runtime's `non-exhaustive case` instead of this sentence.


type T
    = Mk : Int -> { f : Int }


peek : { f : Int } -> Int
peek r =
    case r of
        Mk v ->
            v


main : String
main =
    String.fromInt (peek { f = 7 })
