module EnumconstRun exposing (main)

-- enumconst.mid's Osier driver (mid-c modules S4b): the group is this driver
-- plus `enumconst.mid`, whose module is `Ec`. The binary must print 1801.
main =
    Ec.go 0
