module XmodUlocalRun exposing (main)

-- F7b's Osier driver (plan §4 D-F7b): the group must be REFUSED (a local of a
-- union-carrying imported struct cannot be rooted), so this driver never runs.
main =
    L.go 0
