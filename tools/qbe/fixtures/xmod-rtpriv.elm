module XmodRtprivRun exposing (main)

-- The runtime-type PRIVACY row's driver (mid-c modules S2): the group must be
-- REFUSED (`Rtpriv` names `Rt.FrameHdr`, which runtime.mid does not export), so
-- this driver never runs.
main =
    Rtpriv.go 0
