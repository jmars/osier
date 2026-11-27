module A2bFieldArg exposing (main)

-- POSITIVE (A2b U2) — THE FIELD SEAT AT THE ARGUMENT POSITION.
--
-- The domain CONTAINS a binder (`{ g : (type a. a -> a) }` is not itself a
-- `TForall`), so the application checks the argument instead of instantiating
-- it (`applyPolyArgs`'s `containsForall` arm → `checkAgainst`), and the
-- argument IS a record literal — the FIELD seat runs on that route too. This is
-- the "clause signature / alias expansion / ctor argument" half of the seat's
-- brief: the expected record type arrives from the CALLEE's signature here.
--
-- Output: "1|x".


use : { g : (type a. a -> a) } -> String
use r =
    String.fromInt (r.g 1) ++ "|" ++ r.g "x"


main : String
main =
    use { g = \x -> x }
