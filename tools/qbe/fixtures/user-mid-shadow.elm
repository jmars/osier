module UserMidShadowRun exposing (main)

-- The DRIVER for user-mid-shadow.mid: the arm-boundary scope pin.  Every
-- load-bearing line is in the .mid; this module only packs each shape's
-- parameter pair into one `val` and hands the answers to the runtime's printer,
-- so the golden is one list and each slot is a specific claim.
--
-- Slots (the .mid's header has the table): 22 11 22 11 22 11 2 22 22.  The
-- PARAMETER decides in every one, which is what makes the row arm-INDEPENDENT:
-- before the fix the word arm printed 22 22 11 11 22 11 6 11 11 and the val arm
-- 22 22 22 22 22 11 6 22 22 for this same source.
main =
    [ UserMidShadow.shadowVal 3
    , UserMidShadow.shadowVal 2
    , UserMidShadow.shadowWord 3
    , UserMidShadow.shadowWord 2
    , UserMidShadow.shadowLoop 3
    , UserMidShadow.shadowLoop 2
    , UserMidShadow.shadowArm 1
    , UserMidShadow.splice 7 1
    , UserMidShadow.splice 5 1
    ]
