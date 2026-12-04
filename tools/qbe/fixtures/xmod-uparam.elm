module XmodUparamRun exposing (main)

-- F7a's Osier driver (plan §4 D-F7a): the group must be REFUSED (the union
-- struct cannot become a value at all — see xmod-uparam.mid), so this driver
-- never runs.
main =
    P.enter 0
