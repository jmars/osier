module AliasIoutHang exposing (main)

-- RED-FIRST (A4 U0, Finding B): the same sentinel collision, one level of
-- construction deeper — the outer alias applies the inner one to `List y`, so
-- the self-mapping sentinel is inside an argument. MEASURED on the pristine
-- tree: `RangeError: Maximum call stack size exceeded` (rc 1) from the
-- compiler itself, no .ssa written. With per-alias sentinel ranges the
-- expansion substitutes a real `List y` and the program runs natively.
type alias Inner x =
    { f : x }


type alias Outer y =
    Inner (List y)


first : Outer y -> List y
first o =
    o.f


main : String
main =
    String.fromInt (List.sum (first { f = [ 1, 2 ] }))
