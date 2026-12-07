module XmodRtextRun exposing (main)

-- xmod-rtext.mid's driver (mid-c modules S4c): the group is this driver plus
-- `xmod-rtext.mid`, whose module is `Ete`. The binary must print 909.
main =
    Ete.go 0
