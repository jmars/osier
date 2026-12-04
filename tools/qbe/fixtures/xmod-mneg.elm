module XmodMnegRun exposing (main)

-- F6neg's Osier driver (plan §4 D-F6neg): the group must be REFUSED at the
-- by-value cycle, so this driver never runs.
main =
    CycA.go 0
