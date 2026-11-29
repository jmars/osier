module UserMidWordargRun exposing (main)

-- The DRIVER for user-mid-wordarg.mid: F11's pin — a raw word PRODUCER staged
-- as a value-ABI call argument on the WORD arm.  Every load-bearing line is in
-- the .mid; this module only calls each shape and hands the answers to the
-- runtime's printer, so the golden is one list and each slot is a claim.
--
-- Slots (the .mid's header has the table): 42 82 100 42 42 11.
import UserMidWordarg

main =
    [ UserMidWordarg.box 41
    , UserMidWordarg.tail 41
    , UserMidWordarg.ptr 0
    , UserMidWordarg.valArg 41
    , UserMidWordarg.wabi 41
    , UserMidWordarg.arr 0
    ]
