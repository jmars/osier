module UserMidParamcellRun exposing (main)

-- The DRIVER for user-mid-paramcell.mid: the ASSIGNED-PARAM pin.  Every
-- load-bearing line is in the .mid; this module only calls each shape and hands
-- the answers to the runtime's printer, so the golden is one list and each slot
-- is a specific claim.
--
-- Slots (the .mid's header has the table): 50 3 12 22 11 7 7 5.  Slots 0-4 and
-- 6-7 are the ASSIGNED-param shapes — every one of them SEGFAULTED before this
-- unit (rc=139 on both arms); slot 5 is the CONTROL, an unassigned param that
-- must stay a plain register.
main =
    [ UserMidParamcell.cell 0 5
    , UserMidParamcell.cell 0 3
    , UserMidParamcell.pair 1 2 3
    , UserMidParamcell.flag 1 1
    , UserMidParamcell.flag 1 2
    , UserMidParamcell.flat 7
    , UserMidParamcell.arm 3 1
    , UserMidParamcell.arm 3 2
    ]
