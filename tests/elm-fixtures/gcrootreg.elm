module Gcrootreg exposing (main)

-- THE ONE ROOT SEAT THIS ARM ACTUALLY HAS, MEASURED (GC U2).
--
-- Under `OSIER_JS_GC_STRESS=1` the collector marks from the roots that exist
-- today and poisons everything else.  Every other fixture in the jsrun set
-- reports `roots=0` (the values table is not installed yet at those collects and
-- no defun has a frame), so this fixture exists to exercise the ONE seat that
-- DOES root a heap object on this arm: the runtime's APPLY-PARTIAL registry
-- (`Rt.applyPartGo` -> `Rt.rootPushValueArray`, glob words 4/5/6).  `tag "hello"`
-- is a partial application whose captured argument is a string cell, so if the
-- registry root reaches it the string survives a churn of allocations under
-- stress; if it does not, the churn poisons it and the answer is garbage.
--
-- THE ANSWER, therefore, is a measurement rather than an assertion: the pin is
-- what the lane prints with the knob OFF, and the stress run is what makes the
-- root path observable.

tag : String -> Int -> Int
tag s n =
    ByteString.length s * 100 + n


churn : Int -> Int
churn n =
    if n <= 0 then
        0

    else
        ByteString.length (grow 6 "ab") + churn (n - 1)


grow : Int -> String -> String
grow n s =
    if n <= 0 then
        s

    else
        grow (n - 1) (s ++ s)


main =
    let
        g = tag "hello"
    in
    g (churn 20)
