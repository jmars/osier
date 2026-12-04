module XmodMismatchRun exposing (main)

-- F4's Osier driver (plan §4 D-F4): the group must be REFUSED, by name, at the
-- mid-c call — so this driver never runs. It exists because every group in
-- these rows is built from an Osier entry point.
main =
    Mismatch.go 0
