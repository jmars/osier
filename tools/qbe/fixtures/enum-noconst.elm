module EnumNoconstRun exposing (main)

-- enum-noconst.mid's driver (mid-c modules S4b): the group must be REFUSED at
-- the constant (`enum 'RootKind' has no constant 'pt'`), so this never runs.
main =
    Nc.go 0
