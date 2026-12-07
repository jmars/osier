module XmodEnumRun exposing (main)

-- xmod-enum-use.mid's driver (mid-c modules S4b). The group compiles the enum's
-- exporter and its importer together and must print 453.
main =
    Use.go 0
